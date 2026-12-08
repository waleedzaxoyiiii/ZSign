import Foundation
import XCTest
@testable import ZSignApp

final class ProvisioningProfileInspectorTests: XCTestCase {
    func testSelectedProvisioningProfileIsRestoredByteForByte() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ProfileRestore-\(UUID().uuidString)", isDirectory: true)
        let appBundle = root.appendingPathComponent("Payload/Test.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let profileURL = root.appendingPathComponent("Selected.mobileprovision")
        let selectedData = Data("selected profile bytes".utf8)
        try selectedData.write(to: profileURL)
        let embeddedURL = appBundle.appendingPathComponent("embedded.mobileprovision")
        try Data("stale profile bytes".utf8).write(to: embeddedURL)

        try IPAProcessor.restoreSelectedProvisioningProfile(profileURL: profileURL, in: appBundle)

        XCTAssertEqual(try Data(contentsOf: embeddedURL), selectedData)
    }

    func testExplicitAppIdentifierAuthorizesOnlyExactBundleID() throws {
        let profile = try makeProfile(applicationIdentifier: "LEGACY12345.com.example.app")

        XCTAssertTrue(profile.authorizes("com.example.app"))
        XCTAssertFalse(profile.authorizes("com.example.app.copy"))
    }

    func testWildcardAppIdentifierMatchesBundleIDPrefixOnly() throws {
        let profile = try makeProfile(applicationIdentifier: "TEAM123456.com.example.*")

        XCTAssertTrue(profile.authorizes("com.example.copy1"))
        XCTAssertTrue(profile.authorizes("com.example.copy2"))
        XCTAssertFalse(profile.authorizes("com.other.copy"))
    }

    func testCompatibleIdentifierPreservesRequestedIDWhenExplicitProfileAllowsIt() throws {
        let profile = try makeProfile(applicationIdentifier: "TEAM123456.com.example.app")

        XCTAssertEqual(try profile.compatibleBundleIdentifier(for: "com.example.app"), "com.example.app")
    }

    func testCompatibleIdentifierUsesTheExplicitProfileAppIDWhenRequestedIDIsDifferent() throws {
        let profile = try makeProfile(applicationIdentifier: "Y47C459SU2.app.cassava426.copper3226")

        XCTAssertEqual(
            try profile.compatibleBundleIdentifier(for: "org.vendor.downloadedapp"),
            "app.cassava426.copper3226"
        )
    }

    func testCompatibleIdentifierRemainsWithinWildcardProfilePrefix() throws {
        let profile = try makeProfile(applicationIdentifier: "TEAM123456.com.example.*")
        let identifier = try profile.compatibleBundleIdentifier(for: "org.vendor.downloadedapp")

        XCTAssertEqual(identifier, "com.example.org-vendor-downloadedapp")
        XCTAssertTrue(profile.authorizes(identifier))
    }

    func testWildcardInMiddleOfIdentifierDoesNotAuthorize() throws {
        let profile = try makeProfile(applicationIdentifier: "TEAM123456.com.example.*.tail")

        XCTAssertFalse(profile.authorizes("com.example.app.tail"))
    }

    func testMissingExpirationIsUnknownRatherThanExpired() throws {
        let profile = try makeProfile(applicationIdentifier: "LEGACY12345.com.example.app", expiresAt: nil)

        XCTAssertFalse(profile.isExpired)
        XCTAssertNoThrow(try ProvisioningProfileInspector.validate(
            profile: profile,
            certificate: nil,
            bundleIdentifier: "com.example.app"
        ))
    }

    func testMissingCertificateListIsNotTreatedAsConfirmedMismatch() throws {
        let profile = try makeProfile(applicationIdentifier: "LEGACY12345.com.example.app")

        XCTAssertNoThrow(try ProvisioningProfileInspector.validate(
            profile: profile,
            certificate: Data([1, 2, 3]),
            bundleIdentifier: "com.example.app"
        ))
    }

    func testBundleIDMismatchHasShortUserFacingMessage() {
        let error = SignerError.bundleIDNotAuthorized(
            actual: "org.other.app",
            profileApplicationIdentifier: "TEAM123456.com.example.*",
            prefix: "TEAM123456",
            allowed: "com.example.*",
            profileName: "Private profile",
            profileUUID: "UUID",
            applicationIdentifierPrefixes: ["TEAM123456"],
            teamIdentifiers: ["TEAM123456"],
            bundleIdentifierSource: "user-edited project Bundle ID"
        )

        let message = SigningDiagnostics.userMessage(for: error)
        XCTAssertEqual(message, "This profile doesn't support the selected Bundle ID. Your choice was kept.")
        XCTAssertFalse(message.contains("TEAM123456"))
    }

    func testWildcardSigningEntitlementsBecomeConcreteAndKeepAppIDPrefix() throws {
        let profile = try makeProfile(
            applicationIdentifier: "LEGACY12345.com.example.*",
            keychainGroups: ["LEGACY12345.*", "LEGACY12345.shared.*"]
        )
        let selectedIdentifier = "com.example.copy2"
        let data = try profile.signingEntitlements(for: selectedIdentifier)
        let entitlements = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])

        XCTAssertEqual(entitlements["application-identifier"] as? String, "LEGACY12345.com.example.copy2")
        XCTAssertEqual(entitlements["keychain-access-groups"] as? [String], ["LEGACY12345.com.example.copy2"])
        XCTAssertEqual(selectedIdentifier, "com.example.copy2")
    }

    func testExplicitSigningEntitlementIsPreservedAsConcreteIdentifier() throws {
        let profile = try makeProfile(applicationIdentifier: "LEGACY12345.com.example.app")
        let data = try profile.signingEntitlements(for: "com.example.app")
        let entitlements = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])

        XCTAssertEqual(entitlements["application-identifier"] as? String, "LEGACY12345.com.example.app")
    }

    func testUnauthorizedChoiceCannotProduceSigningEntitlements() throws {
        let profile = try makeProfile(applicationIdentifier: "TEAM123456.com.example.app")

        XCTAssertThrowsError(try profile.signingEntitlements(for: "com.example.other"))
    }

    func testMissingApplicationIdentifierCannotAuthorizeBundleID() throws {
        let profile = try makeProfile(applicationIdentifier: nil)

        XCTAssertFalse(profile.authorizes("com.example.app"))
        XCTAssertThrowsError(try ProvisioningProfileInspector.validate(profile: profile, certificate: nil, bundleIdentifier: "com.example.app"))
    }

    func testUnauthorizedBundleIDErrorIdentifiesSelectedProfileAndSeparatesPrefixFromTeamID() throws {
        let profile = try makeProfile(applicationIdentifier: "LEGACY12345.com.example.app")

        XCTAssertThrowsError(try ProvisioningProfileInspector.validate(profile: profile, certificate: nil, bundleIdentifier: "org.example.copy")) { error in
            guard case SignerError.bundleIDNotAuthorized(let actual, let appID, let prefix, let allowed, let name, let uuid, let prefixes, let teams, let source) = error else {
                return XCTFail("Expected a Bundle ID authorization diagnostic; got \(error)")
            }
            XCTAssertEqual(actual, "org.example.copy")
            XCTAssertEqual(appID, "LEGACY12345.com.example.app")
            XCTAssertEqual(prefix, "LEGACY12345")
            XCTAssertEqual(allowed, "com.example.app")
            XCTAssertEqual(name, "Test Profile")
            XCTAssertEqual(uuid, "PROFILE-UUID")
            XCTAssertEqual(prefixes, ["LEGACY12345"])
            XCTAssertEqual(teams, ["TEAM123456"])
            XCTAssertEqual(source, "Selected Bundle ID")
        }
    }

    func testInspectorExtractsTheProfileEntitlementDictionary() throws {
        let profilePlist: [String: Any] = [
            "Name": "Test Profile",
            "UUID": "PROFILE-UUID",
            "ApplicationIdentifierPrefix": ["LEGACY12345"],
            "TeamIdentifier": ["TEAM123456"],
            "ExpirationDate": Date(timeIntervalSinceNow: 3600),
            "Entitlements": ["application-identifier": "LEGACY12345.com.example.*"]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: profilePlist, format: .xml, options: 0)
        let profileURL = FileManager.default.temporaryDirectory.appendingPathComponent("Test-\(UUID().uuidString).mobileprovision")
        defer { try? FileManager.default.removeItem(at: profileURL) }
        try (Data("CMS envelope".utf8) + plistData).write(to: profileURL)

        let inspected = try ProvisioningProfileInspector.inspect(url: profileURL)

        XCTAssertEqual(inspected.appIdentifierPattern, "LEGACY12345.com.example.*")
        XCTAssertEqual(inspected.authorizedBundleIdentifier, "com.example.*")
        XCTAssertEqual(inspected.uuid, "PROFILE-UUID")
        XCTAssertEqual(inspected.applicationIdentifierPrefixes, ["LEGACY12345"])
        XCTAssertEqual(inspected.teamIdentifiers, ["TEAM123456"])
        XCTAssertTrue(inspected.authorizes("com.example.copy"))
    }

    func testMalformedEntitlementPlistCannotProduceSigningEntitlements() throws {
        var profile = try makeProfile(applicationIdentifier: "TEAM123456.com.example.*")
        profile = ProvisioningProfileDetails(
            name: profile.name,
            uuid: profile.uuid,
            applicationIdentifierPrefixes: profile.applicationIdentifierPrefixes,
            teamIdentifiers: profile.teamIdentifiers,
            expiresAt: profile.expiresAt,
            appIdentifierPattern: profile.appIdentifierPattern,
            includesAllDevices: profile.includesAllDevices,
            registeredDeviceCount: profile.registeredDeviceCount,
            developerCertificates: profile.developerCertificates,
            entitlementsData: Data("not a plist".utf8)
        )

        XCTAssertThrowsError(try profile.signingEntitlements(for: "com.example.copy"))
    }

    private func makeProfile(
        applicationIdentifier: String?,
        keychainGroups: [String] = [],
        expiresAt: Date? = Date(timeIntervalSinceNow: 3600)
    ) throws -> ProvisioningProfileDetails {
        var entitlements: [String: Any] = [:]
        if let applicationIdentifier { entitlements["application-identifier"] = applicationIdentifier }
        if !keychainGroups.isEmpty { entitlements["keychain-access-groups"] = keychainGroups }
        let data = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
        return ProvisioningProfileDetails(
            name: "Test Profile",
            uuid: "PROFILE-UUID",
            applicationIdentifierPrefixes: ["LEGACY12345"],
            teamIdentifiers: ["TEAM123456"],
            expiresAt: expiresAt,
            appIdentifierPattern: applicationIdentifier,
            includesAllDevices: false,
            registeredDeviceCount: 0,
            developerCertificates: [],
            entitlementsData: data
        )
    }
}
