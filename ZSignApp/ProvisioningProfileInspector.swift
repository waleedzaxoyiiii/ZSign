import Foundation

struct ProvisioningProfileDetails: Equatable, Sendable {
    let name: String
    let uuid: String?
    let applicationIdentifierPrefixes: [String]
    let teamIdentifiers: [String]
    let expiresAt: Date?
    let appIdentifierPattern: String?
    let includesAllDevices: Bool
    let registeredDeviceCount: Int
    let developerCertificates: [Data]
    let entitlementsData: Data

    // Missing metadata is unknown, not proof that the profile has expired.
    var isExpired: Bool { expiresAt.map { $0 <= Date() } ?? false }
    var appIdentifierPrefix: String? {
        guard let appIdentifierPattern,
              let separator = appIdentifierPattern.firstIndex(of: ".") else { return nil }
        return String(appIdentifierPattern[..<separator])
    }
    var applicationIdentifierPrefixDescription: String {
        applicationIdentifierPrefixes.isEmpty ? (appIdentifierPrefix ?? "Unavailable") : applicationIdentifierPrefixes.joined(separator: ", ")
    }
    var teamIdentifierDescription: String {
        teamIdentifiers.isEmpty ? "Unavailable" : teamIdentifiers.joined(separator: ", ")
    }
    var authorizedBundleIdentifier: String? {
        guard let appIdentifierPattern,
              let separator = appIdentifierPattern.firstIndex(of: ".") else { return nil }
        return String(appIdentifierPattern[appIdentifierPattern.index(after: separator)...])
    }
    func authorizes(_ bundleIdentifier: String) -> Bool {
        guard let pattern = authorizedBundleIdentifier else { return false }
        guard pattern.hasSuffix("*") else { return bundleIdentifier == pattern }
        let prefix = String(pattern.dropLast())
        guard !prefix.contains("*") else { return false }
        return bundleIdentifier.hasPrefix(prefix)
    }

    func compatibleBundleIdentifier(for requested: String) throws -> String {
        guard let pattern = authorizedBundleIdentifier else { throw SignerError.profileMissingAppIdentifier }
        if authorizes(requested) { return requested }
        if pattern.contains("*") && !pattern.hasSuffix("*") {
            throw SignerError.profileMissingAppIdentifier
        }
        guard pattern.hasSuffix("*") else { return pattern }

        let allowedPrefix = String(pattern.dropLast())
        let sanitized = requested.unicodeScalars.map { scalar -> Character in
            let character = Character(scalar)
            return (character.isLetter || character.isNumber || character == "_" || character == "-") ? character : "-"
        }
        var suffix = String(sanitized).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if suffix.isEmpty { suffix = "app" }
        if let first = suffix.first, first.isNumber { suffix = "app-" + suffix }
        let candidate = allowedPrefix + suffix
        guard authorizes(candidate) else { throw SignerError.profileMissingAppIdentifier }
        return candidate
    }

    func signingEntitlements(for bundleIdentifier: String) throws -> Data {
        guard authorizes(bundleIdentifier),
              let prefix = appIdentifierPrefix,
              var entitlements = try PropertyListSerialization.propertyList(from: entitlementsData, options: [], format: nil) as? [String: Any] else {
            throw SignerError.profileMissingAppIdentifier
        }

        let concreteApplicationIdentifier = "\(prefix).\(bundleIdentifier)"
        entitlements["application-identifier"] = concreteApplicationIdentifier

        // Provisioning profiles contain authorization patterns, not wildcard claims for the app signature.
        // Expand only a keychain group that covers this app's application identifier; don't claim unrelated groups.
        if let groups = entitlements["keychain-access-groups"] as? [String] {
            var concreteGroups: [String] = []
            for group in groups {
                guard let wildcard = group.firstIndex(of: "*") else {
                    concreteGroups.append(group)
                    continue
                }
                guard group.index(after: wildcard) == group.endIndex else { continue }
                let allowedPrefix = String(group[..<wildcard])
                if concreteApplicationIdentifier.hasPrefix(allowedPrefix), !concreteGroups.contains(concreteApplicationIdentifier) {
                    concreteGroups.append(concreteApplicationIdentifier)
                }
            }
            entitlements["keychain-access-groups"] = concreteGroups
        }

        return try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
    }
    var deviceScopeDescription: String {
        if includesAllDevices { return "All devices (enterprise profile)" }
        if registeredDeviceCount > 0 { return "Ad Hoc: \(registeredDeviceCount) registered device(s)" }
        return "Development or restricted profile"
    }
}

enum ProvisioningProfileInspector {
    static func inspect(url: URL) throws -> ProvisioningProfileDetails {
        let data = try Data(contentsOf: url)
        guard let container = String(data: data, encoding: .isoLatin1),
              let start = container.range(of: "<plist"),
              let end = container.range(of: "</plist>", range: start.lowerBound..<container.endIndex) else {
            throw SignerError.invalidProvisioningProfile
        }
        let plistText = String(container[start.lowerBound..<end.upperBound])
        guard let plistData = plistText.data(using: .utf8),
              let plist = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            throw SignerError.invalidProvisioningProfile
        }
        let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        let certificates = (plist["DeveloperCertificates"] as? [Data]) ?? []
        guard let entitlementsData = try? PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0) else {
            throw SignerError.invalidProvisioningProfile
        }
        return ProvisioningProfileDetails(
            name: plist["Name"] as? String ?? "Provisioning Profile",
            uuid: plist["UUID"] as? String,
            applicationIdentifierPrefixes: plist["ApplicationIdentifierPrefix"] as? [String] ?? [],
            teamIdentifiers: plist["TeamIdentifier"] as? [String] ?? [],
            expiresAt: plist["ExpirationDate"] as? Date,
            appIdentifierPattern: entitlements["application-identifier"] as? String,
            includesAllDevices: plist["ProvisionsAllDevices"] as? Bool == true,
            registeredDeviceCount: (plist["ProvisionedDevices"] as? [String])?.count ?? 0,
            developerCertificates: certificates,
            entitlementsData: entitlementsData
        )
    }

    static func validate(profile: ProvisioningProfileDetails, certificate: Data?, bundleIdentifier: String, bundleIdentifierSource: String = "Selected Bundle ID") throws {
        if let expiry = profile.expiresAt, expiry <= Date() {
            throw SignerError.provisioningProfileExpired
        }
        if let certificate, !profile.developerCertificates.isEmpty {
            guard profile.developerCertificates.contains(certificate) else { throw SignerError.certificateNotInProfile }
        }
        guard let pattern = profile.authorizedBundleIdentifier else { throw SignerError.profileMissingAppIdentifier }
        guard profile.authorizes(bundleIdentifier) else {
            throw SignerError.bundleIDNotAuthorized(
                actual: bundleIdentifier,
                profileApplicationIdentifier: profile.appIdentifierPattern ?? "Unavailable",
                prefix: profile.appIdentifierPrefix ?? "Unavailable",
                allowed: pattern,
                profileName: profile.name,
                profileUUID: profile.uuid ?? "Unavailable",
                applicationIdentifierPrefixes: profile.applicationIdentifierPrefixes,
                teamIdentifiers: profile.teamIdentifiers,
                bundleIdentifierSource: bundleIdentifierSource
            )
        }
    }
}
