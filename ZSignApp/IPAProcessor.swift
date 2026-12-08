import Foundation
import UIKit
import ZIPFoundation
import Zsign

struct SignedIPA: Identifiable, Sendable {
    let projectID: UUID
    let url: URL
    let bundleIdentifier: String
    let displayName: String
    let version: String
    var id: String { url.absoluteString }
}

enum IPAProcessor {
    static func inspect(ipaURL: URL, projectID: UUID, projectFolder: URL) throws -> SigningProject {
        let fileManager = FileManager.default
        let workFolder = fileManager.temporaryDirectory.appendingPathComponent("ZSign-Inspect-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workFolder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workFolder) }
        try fileManager.unzipItem(at: ipaURL, to: workFolder)
        let appBundle = try mainAppBundle(in: workFolder)
        let info = try readInfoPlist(appBundle)
        guard let bundleIdentifier = info["CFBundleIdentifier"] as? String, !bundleIdentifier.isEmpty else {
            throw SignerError.missingBundleMetadata
        }
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? appBundle.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? "Unknown"
        let build = (info["CFBundleVersion"] as? String) ?? "Unknown"
        let fileSizeBytes = Int64((try? fileManager.attributesOfItem(atPath: ipaURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
        let iconData = try extractLooseIcons(info: info, appBundle: appBundle, projectFolder: projectFolder)
        return SigningProject(
            id: projectID,
            folderPath: projectFolder.path,
            sourceIPAPath: ipaURL.path,
            originalDisplayName: name,
            displayName: name,
            originalBundleIdentifier: bundleIdentifier,
            bundleIdentifier: bundleIdentifier,
            version: version,
            buildNumber: build,
            fileSizeBytes: fileSizeBytes,
            previewIconPath: iconData.previewPath,
            replacementIconPath: nil,
            iconTargets: iconData.targets,
            hasAssetCatalogIcon: iconData.hasAssetCatalog
        )
    }

    static func sign(
        project: SigningProject,
        p12URL: URL,
        profileURL: URL,
        password: String,
        outputFolder: URL,
        onPhase: @escaping @Sendable (String) -> Void
    ) throws -> SignedIPA {
        let fileManager = FileManager.default
        let workFolder = fileManager.temporaryDirectory.appendingPathComponent("ZSign-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workFolder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workFolder) }
        onPhase("Extracting IPA…")
        try fileManager.unzipItem(at: URL(fileURLWithPath: project.sourceIPAPath), to: workFolder)
        let appBundle = try mainAppBundle(in: workFolder)
        try validateEditableMetadata(project)
        onPhase("Checking certificate and provisioning profile…")
        // Some valid PKCS#12 variants cannot be inspected by iOS Security. Do not treat
        // that inspection failure as proof that the password is wrong: let ZSign try it.
        let inspectedCertificate: InspectedCertificate?
        do {
            inspectedCertificate = try CertificateInspector.inspect(p12URL: p12URL, password: password)
        } catch {
            inspectedCertificate = nil
            SigningDiagnostics.record(stage: "certificate-preflight", error: error)
        }
        if let inspectedCertificate {
            if let start = inspectedCertificate.details.validFrom, start > Date() {
                throw SignerError.signingCertificateNotYetValid
            }
            if let expiry = inspectedCertificate.details.expiresAt, expiry <= Date() {
                throw SignerError.signingCertificateExpired
            }
        }
        // Profile decoding is advisory. If a supported CMS/plist representation is not
        // readable here, let ZSign's own CMS parser decide rather than rejecting early.
        let profile: ProvisioningProfileDetails?
        do {
            profile = try ProvisioningProfileInspector.inspect(url: profileURL)
        } catch {
            profile = nil
            SigningDiagnostics.record(stage: "profile-preflight", error: error)
        }

        let signingBundleIdentifier: String
        if let profile {
            signingBundleIdentifier = try profile.compatibleBundleIdentifier(for: project.bundleIdentifier)
            if signingBundleIdentifier != project.bundleIdentifier {
                SigningDiagnostics.record(
                    stage: "bundle-id-remap",
                    details: "Selected ID \(project.bundleIdentifier) is not authorized; using the profile-authorized ID \(signingBundleIdentifier)."
                )
            }
        } else {
            // Let ZSign attempt its own CMS/profile parsing if the advisory parser cannot read it.
            signingBundleIdentifier = project.bundleIdentifier
        }
        let nestedComponents = try nestedSigningComponents(in: appBundle)
        let predictedComponentIDs = nestedComponents.map { component -> String in
            guard signingBundleIdentifier != project.originalBundleIdentifier,
                  !project.originalBundleIdentifier.isEmpty else { return component.bundleIdentifier }
            // Match ZSign's nested Bundle ID replacement using the profile-authorized root ID.
            return component.bundleIdentifier.replacingOccurrences(of: project.originalBundleIdentifier, with: signingBundleIdentifier)
        }
        let componentSummary = nestedComponents.enumerated().map { index, component in
            "\(component.relativePath):\(predictedComponentIDs[index])"
        }.joined(separator: ", ")
        SigningDiagnostics.record(
            stage: "bundle-inventory",
            details: "Root original=\(project.originalBundleIdentifier); selected=\(project.bundleIdentifier); nested=[\(componentSummary)]"
        )

        if let profile {
            try ProvisioningProfileInspector.validate(
                profile: profile,
                certificate: inspectedCertificate?.certificateData,
                bundleIdentifier: signingBundleIdentifier,
                bundleIdentifierSource: signingBundleIdentifier == project.bundleIdentifier
                    ? (project.bundleIdentifier == project.originalBundleIdentifier
                        ? "IPA Info.plist CFBundleIdentifier"
                        : "user-edited project Bundle ID")
                    : "profile-authorized App ID selected during signing"
            )
            for componentID in predictedComponentIDs where !profile.authorizes(componentID) {
                try ProvisioningProfileInspector.validate(
                    profile: profile,
                    certificate: nil,
                    bundleIdentifier: componentID,
                    bundleIdentifierSource: "embedded extension or nested app"
                )
            }
        }

        // This Swift wrapper accepts one profile and one entitlement file for the full
        // bundle. Never emit an IPA that signs a distinct extension ID with the root app's
        // application-identifier. The underlying ZSign multi-asset API is not exposed here.
        let requiresDistinctNestedEntitlements = zip(nestedComponents, predictedComponentIDs).contains {
            $0.1 != signingBundleIdentifier
        }
        if requiresDistinctNestedEntitlements {
            throw SignerError.nestedComponentSigningUnsupported(predictedComponentIDs)
        }

        let entitlementsURL = workFolder.appendingPathComponent("SigningEntitlements.plist")
        let entitlementsPath: String
        if let profile {
            try profile.signingEntitlements(for: signingBundleIdentifier).write(to: entitlementsURL, options: .atomic)
            entitlementsPath = entitlementsURL.path
        } else {
            entitlementsPath = ""
        }
        try applyReplacementIcon(project, to: appBundle)
        let originalInfo = try readInfoPlist(appBundle)
        guard let executableName = originalInfo["CFBundleExecutable"] as? String, !executableName.isEmpty else {
            throw SignerError.missingExecutable
        }
        onPhase("Signing the app and nested bundles…")
        var callbackSucceeded = false
        let success = Zsign.sign(
            appPath: appBundle.path,
            provisionPath: profileURL.path,
            p12Path: p12URL.path,
            p12Password: password,
            entitlementsPath: entitlementsPath,
            customIdentifier: signingBundleIdentifier == project.originalBundleIdentifier ? "" : signingBundleIdentifier,
            customName: project.displayName == project.originalDisplayName ? "" : project.displayName,
            adhoc: false,
            // In the pinned single-asset API, this excludes/removes the profile during
            // CodeResources generation. Restore the selected profile after signing below.
            removeProvision: true,
            completion: { callbackSucceeded = $0 }
        )
        guard success, callbackSucceeded else { throw SignerError.signingFailed }
        // The pinned single-asset API removes embedded.mobileprovision but does not run
        // the multi-asset API's post-CodeResources profile rewrite. Restore the exact
        // selected profile only after the engine reports a successful signature.
        try restoreSelectedProvisioningProfile(profileURL: profileURL, in: appBundle)
        onPhase("Verifying signature and edited app metadata…")
        guard Zsign.checkSigned(appExecutable: appBundle.appendingPathComponent(executableName).path) else {
            throw SignerError.signatureVerificationFailed
        }
        let embeddedProfileURL = appBundle.appendingPathComponent("embedded.mobileprovision")
        guard fileManager.fileExists(atPath: embeddedProfileURL.path) else {
            throw SignerError.profileMissingFromSignedApp
        }
        let selectedProfileData = try Data(contentsOf: profileURL)
        let embeddedProfileData = try Data(contentsOf: embeddedProfileURL)
        guard embeddedProfileData == selectedProfileData else {
            throw SignerError.embeddedProfileDoesNotMatchSelected
        }
        let signedInfo = try readInfoPlist(appBundle)
        guard signedInfo["CFBundleIdentifier"] as? String == signingBundleIdentifier else {
            throw SignerError.editedBundleIdentifierNotApplied
        }
        let signedName = (signedInfo["CFBundleDisplayName"] as? String) ?? (signedInfo["CFBundleName"] as? String) ?? project.displayName
        guard signedName == project.displayName else { throw SignerError.editedNameNotApplied }
        onPhase("Creating signed IPA…")
        try fileManager.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let outputURL = outputFolder.appendingPathComponent("\(safeFilename(project.displayName))-signed.ipa")
        if fileManager.fileExists(atPath: outputURL.path) { try fileManager.removeItem(at: outputURL) }
        try fileManager.zipItem(at: workFolder, to: outputURL, shouldKeepParent: false, compressionMethod: .deflate)
        let size = (try? fileManager.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0 else { throw SignerError.cannotCreateOutput }
        onPhase("Signing succeeded. Installation is a separate iOS step…")
        return SignedIPA(projectID: project.id, url: outputURL, bundleIdentifier: signingBundleIdentifier, displayName: project.displayName, version: project.version)
    }

    static func safeFilename(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r")
        let pieces = value.components(separatedBy: invalid)
        let cleaned = pieces.filter { !$0.isEmpty }.joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Signed-App" : cleaned
    }

    static func restoreSelectedProvisioningProfile(profileURL: URL, in appBundle: URL) throws {
        let selectedProfileData = try Data(contentsOf: profileURL)
        let embeddedProfileURL = appBundle.appendingPathComponent("embedded.mobileprovision", isDirectory: false)
        do {
            try selectedProfileData.write(to: embeddedProfileURL, options: .atomic)
        } catch {
            throw SignerError.provisioningProfileEmbeddingFailed
        }
        guard try Data(contentsOf: embeddedProfileURL) == selectedProfileData else {
            throw SignerError.embeddedProfileDoesNotMatchSelected
        }
    }

    private static func validateEditableMetadata(_ project: SigningProject) throws {
        guard !project.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SignerError.invalidAppName }
        let parts = project.bundleIdentifier.split(separator: ".")
        let isValid = parts.count >= 2 && parts.allSatisfy { part in
            guard let first = part.first, first.isLetter || first == "_" else { return false }
            return part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        }
        guard isValid else { throw SignerError.invalidBundleIdentifier }
    }

    private static func mainAppBundle(in folder: URL) throws -> URL {
        let payload = folder.appendingPathComponent("Payload", isDirectory: true)
        guard let appBundle = try FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: [.isDirectoryKey])
            .first(where: { $0.pathExtension.lowercased() == "app" }) else { throw SignerError.invalidIPA }
        return appBundle
    }

    private static func readInfoPlist(_ appBundle: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: appBundle.appendingPathComponent("Info.plist"))
        guard let values = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw SignerError.invalidIPA
        }
        return values
    }

    private static func nestedSigningComponents(in appBundle: URL) throws -> [(relativePath: String, bundleIdentifier: String)] {
        guard let enumerator = FileManager.default.enumerator(
            at: appBundle,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var components: [(relativePath: String, bundleIdentifier: String)] = []
        for case let url as URL in enumerator {
            let suffix = url.pathExtension.lowercased()
            guard suffix == "appex" || suffix == "app",
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let infoURL = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: infoURL),
                  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { continue }
            components.append((String(url.path.dropFirst(appBundle.path.count + 1)), bundleID))
        }
        return components
    }

    private static func extractLooseIcons(
        info: [String: Any], appBundle: URL, projectFolder: URL
    ) throws -> (previewPath: String?, targets: [ProjectIconTarget], hasAssetCatalog: Bool) {
        var iconNames: [String] = []
        if let icons = info["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] { iconNames.append(contentsOf: files) }
        if iconNames.isEmpty, let files = info["CFBundleIconFiles"] as? [String] { iconNames = files }
        if iconNames.isEmpty, let icon = info["CFBundleIconFile"] as? String { iconNames = [icon] }
        let prefixes = iconNames.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }.filter { !$0.isEmpty }
        var matches: [(URL, Int, Int, Int64)] = []
        if !prefixes.isEmpty, let enumerator = FileManager.default.enumerator(at: appBundle, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                guard ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()),
                      prefixes.contains(where: { url.deletingPathExtension().lastPathComponent.hasPrefix($0) }),
                      let image = UIImage(contentsOfFile: url.path) else { continue }
                let width = max(1, Int(image.size.width * image.scale))
                let height = max(1, Int(image.size.height * image.scale))
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                matches.append((url, width, height, size))
            }
        }
        let targets = matches.map {
            ProjectIconTarget(relativePath: String($0.0.path.dropFirst(appBundle.path.count + 1)), pixelWidth: $0.1, pixelHeight: $0.2)
        }
        var previewPath: String?
        if let url = matches.max(by: { $0.3 < $1.3 })?.0,
           let image = UIImage(contentsOfFile: url.path), let png = image.pngData() {
            try FileManager.default.createDirectory(at: projectFolder, withIntermediateDirectories: true)
            let preview = projectFolder.appendingPathComponent("AppIconPreview.png")
            try png.write(to: preview, options: .atomic)
            previewPath = preview.path
        }
        let hasAssetCatalog = FileManager.default.fileExists(atPath: appBundle.appendingPathComponent("Assets.car").path)
        return (previewPath, targets, hasAssetCatalog)
    }

    private static func applyReplacementIcon(_ project: SigningProject, to appBundle: URL) throws {
        guard let path = project.replacementIconPath else { return }
        guard project.canReplaceIcon, let image = UIImage(contentsOfFile: path) else { throw SignerError.iconReplacementUnsupported }
        for target in project.iconTargets {
            let size = CGSize(width: target.pixelWidth, height: target.pixelHeight)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let data = resized.pngData() else { throw SignerError.iconReplacementUnsupported }
            try data.write(to: appBundle.appendingPathComponent(target.relativePath), options: .atomic)
        }
    }
}
