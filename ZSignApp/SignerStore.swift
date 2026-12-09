import Foundation
import Combine
import Security
import SwiftUI
import UIKit

@MainActor
final class SignerStore: ObservableObject {
    @Published private(set) var projects: [SigningProject] = []
    @Published var p12URL: URL?
    @Published var profileURL: URL?
    @Published var p12Password = ""
    @Published private(set) var hasSavedPassword = false
    @Published private(set) var certificateDetails: SigningCertificateDetails?
    @Published private(set) var certificateDER: Data?
    @Published private(set) var profileDetails: ProvisioningProfileDetails?
    @Published private(set) var certificateError: String?
    @Published private(set) var profileError: String?
    @Published var isImporting = false
    @Published var isSigning = false
    @Published var isInstalling = false
    @Published var statusText = "Choose an IPA or add your signing identity."
    @Published var errorMessage: String?
    @Published var lastOutput: SignedIPA?

    var diagnosticLogURL: URL? { SigningDiagnostics.existingLogURL }
    var canCleanGeneratedSignedIPAs: Bool { !isSigning && !isInstalling && installServer == nil }

    func reportError(_ error: Error, stage: String) {
        SigningDiagnostics.record(stage: stage, error: error)
        errorMessage = SigningDiagnostics.userMessage(for: error)
    }

    var isCertificateInProfile: Bool {
        guard let certificateDER, let profileDetails else { return false }
        return profileDetails.developerCertificates.contains(certificateDER)
    }

    private let defaults = UserDefaults.standard
    private let fileManager = FileManager.default
    private let credentialsFolder: URL
    private let projectsFolder: URL
    private var installServer: LocalInstallServer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZSign", isDirectory: true)
        credentialsFolder = root.appendingPathComponent("Credentials", isDirectory: true)
        projectsFolder = root.appendingPathComponent("Projects", isDirectory: true)
        try? fileManager.createDirectory(at: credentialsFolder, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: projectsFolder, withIntermediateDirectories: true)
        protectFromBackupAndLock(credentialsFolder)
        projects = loadProjects()
        p12URL = restoredCredential(key: "p12Path", ext: "p12")
        profileURL = restoredCredential(key: "profilePath", ext: "mobileprovision")
        if let password = PasswordKeychain.read() {
            p12Password = password
            hasSavedPassword = true
        }
        refreshIdentityDetails()
    }

    func importFile(_ source: URL, as kind: ImportKind) {
        guard !isImporting else { return }
        if kind != .ipa && (isSigning || isInstalling) {
            errorMessage = "Wait for signing and iOS installation handoff to finish before replacing signing credentials."
            return
        }
        switch kind {
        case .ipa: importIPA(source)
        case .p12, .profile: importCredential(source, kind: kind)
        }
    }

    @discardableResult
    func importDownloadedIPA(_ source: URL) -> Bool {
        guard !isImporting else {
            try? fileManager.removeItem(at: source)
            return false
        }
        importIPA(source, removeSourceAfterImport: true)
        return true
    }

    private func importIPA(_ source: URL, removeSourceAfterImport: Bool = false) {
        isImporting = true
        errorMessage = nil
        statusText = "Reading app information from the IPA…"
        let id = UUID()
        let folder = projectsFolder.appendingPathComponent(id.uuidString, isDirectory: true)
        Task {
            do {
                let project = try await Task.detached(priority: .userInitiated) {
                    let accessed = source.startAccessingSecurityScopedResource()
                    defer { if accessed { source.stopAccessingSecurityScopedResource() } }
                    guard source.pathExtension.lowercased() == "ipa" else { throw SignerError.wrongFileType("ipa") }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let imported = folder.appendingPathComponent("Original.ipa")
                    try coordinatedCopy(from: source, to: imported)
                    return try IPAProcessor.inspect(ipaURL: imported, projectID: id, projectFolder: folder)
                }.value
                projects.insert(project, at: 0)
                persistProjects()
                statusText = "\(project.displayName) added to your library."
            } catch {
                reportError(error, stage: "ipa-import")
                statusText = "Could not import the IPA."
            }
            if removeSourceAfterImport { try? fileManager.removeItem(at: source) }
            isImporting = false
        }
    }

    private func importCredential(_ source: URL, kind: ImportKind) {
        isImporting = true
        errorMessage = nil
        statusText = "Importing \(kind.title)…"
        let folder = credentialsFolder
        Task {
            do {
                let destination = try await Task.detached(priority: .utility) {
                    let accessed = source.startAccessingSecurityScopedResource()
                    defer { if accessed { source.stopAccessingSecurityScopedResource() } }
                    guard source.pathExtension.lowercased() == kind.fileExtension else {
                        throw SignerError.wrongFileType(kind.fileExtension)
                    }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let temporary = folder.appendingPathComponent("Import-\(UUID().uuidString).\(kind.fileExtension)")
                    try coordinatedCopy(from: source, to: temporary)
                    let destination = folder.appendingPathComponent("SigningIdentity.\(kind.fileExtension)")
                    if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
                    try FileManager.default.moveItem(at: temporary, to: destination)
                    try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
                    return destination
                }.value
                switch kind {
                case .p12:
                    p12URL = destination
                    defaults.set(destination.path, forKey: "p12Path")
                    defaults.removeObject(forKey: "credentials.p12DisplayName")
                    PasswordKeychain.delete()
                    p12Password = ""
                    hasSavedPassword = false
                    statusText = "P12 imported. Enter its password once, then save it."
                    refreshCertificateDetails()
                case .profile:
                    profileURL = destination
                    defaults.set(destination.path, forKey: "profilePath")
                    defaults.removeObject(forKey: "credentials.profileDisplayName")
                    statusText = "Provisioning profile imported."
                    refreshIdentityDetails()
                case .ipa: break
                }
            } catch {
                reportError(error, stage: "credential-import")
                statusText = "Import failed."
            }
            isImporting = false
        }
    }

    func updatePasswordDraft(_ password: String) {
        p12Password = password
    }

    func savePassword() {
        guard p12URL != nil else {
            errorMessage = "Import a P12 certificate before saving its password."
            return
        }
        guard PasswordKeychain.write(p12Password) else {
            errorMessage = "iOS Keychain could not save this P12 password. The password was not marked as saved."
            return
        }
        hasSavedPassword = true
        refreshCertificateDetails()
        statusText = "P12 password saved in this iPhone’s Keychain."
    }

    func changeSavedPassword() {
        PasswordKeychain.delete()
        p12Password = ""
        hasSavedPassword = false
        certificateDetails = nil
        statusText = "Enter and save the password for the current P12."
    }

    func deleteP12() {
        guard !isImporting && !isSigning && !isInstalling else {
            errorMessage = "Wait for the current import, signing, or installation handoff to finish before deleting this certificate."
            return
        }
        if let p12URL { try? fileManager.removeItem(at: p12URL) }
        p12URL = nil
        defaults.removeObject(forKey: "p12Path")
        defaults.removeObject(forKey: "credentials.p12DisplayName")
        PasswordKeychain.delete()
        p12Password = ""
        hasSavedPassword = false
        certificateDetails = nil
        certificateDER = nil
        certificateError = nil
        refreshProfileDetails()
        statusText = "P12 and its Keychain password were deleted. Other app data was kept."
    }

    func deleteProfile() {
        guard !isImporting && !isSigning && !isInstalling else {
            errorMessage = "Wait for the current import, signing, or installation handoff to finish before deleting this profile."
            return
        }
        if let profileURL { try? fileManager.removeItem(at: profileURL) }
        profileURL = nil
        defaults.removeObject(forKey: "profilePath")
        defaults.removeObject(forKey: "credentials.profileDisplayName")
        profileDetails = nil
        profileError = nil
        statusText = "Provisioning profile deleted. Certificate and other app data were kept."
    }

    func updateProject(_ updated: SigningProject) {
        guard let index = projects.firstIndex(where: { $0.id == updated.id }) else { return }
        projects[index] = updated
        persistProjects()
    }

    func project(for id: UUID) -> SigningProject? { projects.first { $0.id == id } }

    func deleteProject(_ id: UUID) {
        guard !isSigning && !isInstalling else {
            errorMessage = "Wait for signing and iOS installation handoff to finish before deleting a project."
            return
        }
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let project = projects.remove(at: index)
        try? fileManager.removeItem(atPath: project.folderPath)
        persistProjects()
        statusText = "IPA removed from the library."
    }

    @discardableResult
    func deleteGeneratedSignedIPAs() -> Int64 {
        guard canCleanGeneratedSignedIPAs else { return 0 }
        var deletedBytes: Int64 = 0
        for project in projects {
            let outputFolder = URL(fileURLWithPath: project.folderPath).appendingPathComponent("Signed", isDirectory: true)
            let files = (try? fileManager.contentsOfDirectory(at: outputFolder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for file in files where file.pathExtension.lowercased() == "ipa" {
                let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                do {
                    try fileManager.removeItem(at: file)
                    deletedBytes += size
                    if lastOutput?.url == file { lastOutput = nil }
                } catch { SigningDiagnostics.record(stage: "storage-cleanup", error: error) }
            }
        }
        statusText = "Generated signed IPA files were cleared. Original IPA projects and credentials were kept."
        return deletedBytes
    }

    func restoreOriginalMetadata(for id: UUID) {
        guard var project = project(for: id) else { return }
        project.displayName = project.originalDisplayName
        project.bundleIdentifier = project.originalBundleIdentifier
        project.replacementIconPath = nil
        updateProject(project)
    }

    func saveReplacementIcon(_ imageData: Data, for projectID: UUID) {
        guard let sourceProject = project(for: projectID), sourceProject.canReplaceIcon else {
            errorMessage = "This app's icon is inside a compiled Assets.car catalog. The current signing engine cannot replace that icon safely."
            return
        }
        guard let image = UIImage(data: imageData), let pngData = image.pngData() else {
            errorMessage = "The selected photo could not be decoded as an app icon. Choose another image."
            return
        }
        let destination = URL(fileURLWithPath: sourceProject.folderPath).appendingPathComponent("ReplacementIcon.png")
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    try pngData.write(to: destination, options: .atomic)
                }.value
                guard var current = project(for: projectID) else { return }
                current.replacementIconPath = destination.path
                updateProject(current)
            } catch { reportError(error, stage: "icon-replacement") }
        }
    }

    func refreshIdentityDetails() {
        refreshCertificateDetails()
        refreshProfileDetails()
    }

    private func refreshCertificateDetails() {
        guard let p12URL else {
            certificateDetails = nil
            certificateError = nil
            return
        }
        let url = p12URL
        let password = p12Password
        Task {
            do {
                let inspected = try await Task.detached(priority: .utility) {
                    try CertificateInspector.inspect(p12URL: url, password: password)
                }.value
                certificateDetails = inspected.details
                certificateDER = inspected.certificateData
                certificateError = nil
            } catch {
                certificateDetails = nil
                certificateDER = nil
                SigningDiagnostics.record(stage: "certificate-inspection", error: error)
                certificateError = "Certificate details unavailable. ZSign will check it when signing."
            }
        }
    }

    private func refreshProfileDetails() {
        guard let profileURL else {
            profileDetails = nil
            profileError = nil
            return
        }
        let url = profileURL
        Task {
            do {
                profileDetails = try await Task.detached(priority: .utility) {
                    try ProvisioningProfileInspector.inspect(url: url)
                }.value
                profileError = nil
            } catch {
                profileDetails = nil
                SigningDiagnostics.record(stage: "profile-inspection", error: error)
                profileError = "Profile details unavailable. ZSign will check it when signing."
            }
        }
    }

    func sign(project: SigningProject) {
        guard !isSigning && !isInstalling else { return }
        guard let p12URL, let profileURL else {
            errorMessage = "Add a P12 certificate and provisioning profile in Settings first."
            return
        }
        guard hasSavedPassword else {
            errorMessage = "Save the current P12 password in Settings before signing. If the P12 has no password, save an empty password."
            return
        }
        isSigning = true
        errorMessage = nil
        statusText = "Preparing signing…"
        let password = p12Password
        let outputFolder = URL(fileURLWithPath: project.folderPath).appendingPathComponent("Signed", isDirectory: true)
        let onPhase: @Sendable (String) -> Void = { [weak self] phase in
            Task { @MainActor in self?.statusText = phase }
        }
        Task {
            do {
                let signed = try await Task.detached(priority: .userInitiated) {
                    try IPAProcessor.sign(
                        project: project,
                        p12URL: p12URL,
                        profileURL: profileURL,
                        password: password,
                        outputFolder: outputFolder,
                        onPhase: onPhase
                    )
                }.value
                if var latest = self.project(for: project.id), latest.bundleIdentifier != signed.bundleIdentifier {
                    latest.bundleIdentifier = signed.bundleIdentifier
                    updateProject(latest)
                }
                lastOutput = signed
                isSigning = false
                statusText = "Signing succeeded. Handing installation to iOS…"
                await installOutput(signed)
            } catch {
                reportError(error, stage: "signing")
                statusText = "Signing failed; installation was not started."
                isSigning = false
            }
        }
    }

    func installOutput(_ signed: SignedIPA) async {
        guard !isInstalling else { return }
        isInstalling = true
        errorMessage = nil
        statusText = "Preparing the iOS installation handoff…"
        do {
            installServer?.stop()
            let server = LocalInstallServer()
            let packageURL = try server.start(ipaURL: signed.url)
            server.onPackageDelivered = { [weak self] in
                Task { @MainActor in
                    self?.statusText = "IPA bytes were delivered to iOS. iOS does not report final installation success to this app; check the Home Screen or the iOS error alert."
                    self?.installServer?.stop()
                    self?.installServer = nil
                    self?.endBackgroundTask()
                }
            }
            installServer = server
            let manifestURL = try OTAInstallManifest.manifestURL(for: signed, packageURL: packageURL)
            try await OTAInstallManifest.verifyManifestAvailable(at: manifestURL, expectedPackageURL: packageURL)
            beginBackgroundDeliveryTask()
            await withCheckedContinuation { continuation in
                UIApplication.shared.open(OTAInstallManifest.itmsServicesURL(manifestURL: manifestURL), options: [:]) { opened in
                    if opened {
                        self.statusText = "iOS installation handoff opened. Confirm Install in the system prompt; success is not confirmed yet."
                    } else {
                        SigningDiagnostics.record(stage: "installation-handoff", details: "UIApplication.open completion returned false for the itms-services URL")
                        self.errorMessage = "iOS did not open the installation handoff. The signed IPA is ready, but installation did not start."
                        self.statusText = "Signing succeeded; installation handoff failed."
                        self.installServer?.stop()
                        self.installServer = nil
                        self.endBackgroundTask()
                    }
                    continuation.resume()
                }
            }
        } catch {
            installServer?.stop()
            installServer = nil
            reportError(error, stage: "installation-handoff")
            statusText = "Signing succeeded; installation setup failed."
        }
        isInstalling = false
    }

    private func beginBackgroundDeliveryTask() {
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ZSign IPA delivery") { [weak self] in
            Task { @MainActor in
                self?.installServer?.stop()
                self?.installServer = nil
                self?.statusText = "iOS paused the temporary delivery server. Retry the install handoff."
                self?.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func loadProjects() -> [SigningProject] {
        guard let data = defaults.data(forKey: "projects.v1"),
              let saved = try? JSONDecoder().decode([SigningProject].self, from: data) else { return [] }
        return saved.filter { fileManager.fileExists(atPath: $0.sourceIPAPath) }
    }

    private func persistProjects() {
        if let data = try? JSONEncoder().encode(projects) { defaults.set(data, forKey: "projects.v1") }
    }

    private func restoredCredential(key: String, ext: String) -> URL? {
        if let path = defaults.string(forKey: key), fileManager.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        let files = (try? fileManager.contentsOfDirectory(at: credentialsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard let newest = files.filter({ $0.pathExtension.lowercased() == ext }).max(by: {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }) else { return nil }
        defaults.set(newest.path, forKey: key)
        return newest
    }

    private func protectFromBackupAndLock(_ url: URL) {
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try? mutableURL.setResourceValues(values)
    }
}

private func coordinatedCopy(from source: URL, to destination: URL) throws {
    let coordinator = NSFileCoordinator(filePresenter: nil)
    var coordinationError: NSError?
    var copyError: Error?
    coordinator.coordinate(readingItemAt: source, options: [], error: &coordinationError) { readableURL in
        do { try FileManager.default.copyItem(at: readableURL, to: destination) }
        catch { copyError = error }
    }
    if let coordinationError { throw coordinationError }
    if let copyError { throw copyError }
}

enum ImportKind: String, Identifiable, Sendable {
    case ipa, p12, profile
    var id: String { rawValue }
    var title: String {
        switch self { case .ipa: "IPA"; case .p12: "P12"; case .profile: "Provisioning Profile" }
    }
    var fileExtension: String {
        switch self { case .ipa: "ipa"; case .p12: "p12"; case .profile: "mobileprovision" }
    }
}

private enum PasswordKeychain {
    private static let service = "com.zsign.app.signing-identity"
    private static let account = "p12-password"

    static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let marker = data.first else { return nil }
        if marker == 1 { return String(data: data.dropFirst(), encoding: .utf8) }
        if marker == 0 && data.count == 1 { return "" }
        // Earlier app builds stored the password as plain UTF-8 under this same Keychain key.
        return String(data: data, encoding: .utf8)
    }

    static func write(_ password: String) -> Bool {
        let value = Data([password.isEmpty ? 0 : 1]) + Data(password.utf8)
        let identity: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: service, kSecAttrAccount as String: account]
        let attributes: [String: Any] = [kSecValueData as String: value,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updateStatus = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var insertion = identity
        attributes.forEach { insertion[$0.key] = $0.value }
        return SecItemAdd(insertion as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

enum SignerError: LocalizedError {
    case wrongFileType(String), invalidIPA, signingFailed, cannotCreateOutput, missingBundleMetadata
    case manifestUnavailable, invalidManifest, invalidProvisioningProfile
    case signingCertificateNotYetValid, signingCertificateExpired, provisioningProfileExpired, certificateNotInProfile
    case profileMissingAppIdentifier
    case bundleIDNotAuthorized(actual: String, profileApplicationIdentifier: String, prefix: String, allowed: String, profileName: String, profileUUID: String, applicationIdentifierPrefixes: [String], teamIdentifiers: [String], bundleIdentifierSource: String)
    case invalidAppName, invalidBundleIdentifier
    case unsupportedImage, iconReplacementUnsupported, cannotStartLocalServer(String)

    var errorDescription: String? {
        switch self {
        case .wrongFileType(let ext): "Choose a .\(ext) file."
        case .invalidIPA: "This IPA does not contain a supported app in Payload."
        case .signingFailed: "Zsign could not sign this app. Check the P12 password and that the profile supports this app."
        case .cannotCreateOutput: "The signed IPA could not be created."
        case .missingBundleMetadata: "The IPA has no readable bundle identifier."
        case .manifestUnavailable: "The installation manifest service could not be reached. Check the internet connection."
        case .invalidManifest: "The manifest service returned an invalid installation manifest."
        case .invalidProvisioningProfile: "The provisioning profile is invalid or cannot be decoded."
        case .signingCertificateNotYetValid: "The signing certificate is not valid yet."
        case .signingCertificateExpired: "The signing certificate has expired."
        case .provisioningProfileExpired: "The provisioning profile has expired."
        case .certificateNotInProfile: "The selected P12 certificate is not included in this provisioning profile."
        case .profileMissingAppIdentifier: "The provisioning profile has no application-identifier entitlement."
        case .bundleIDNotAuthorized(let actual, let profileApplicationIdentifier, let prefix, let allowed, let profileName, let profileUUID, let applicationIdentifierPrefixes, let teamIdentifiers, let bundleIdentifierSource):
            "The Bundle ID \(actual) from \(bundleIdentifierSource) is not authorized by the selected profile \(profileName) (UUID: \(profileUUID)). Its application-identifier is \(profileApplicationIdentifier); the extracted App ID prefix is \(prefix), ApplicationIdentifierPrefix is [\(applicationIdentifierPrefixes.joined(separator: ", "))], and TeamIdentifier is [\(teamIdentifiers.joined(separator: ", "))]. Its authorized Bundle ID pattern is \(allowed). App ID prefix and Team ID are shown separately and are not assumed to be equal. Your selected ID was not changed."
        case .invalidAppName: "Enter a non-empty app name."
        case .invalidBundleIdentifier: "Enter a valid reverse-DNS Bundle ID, for example com.example.app."
        case .unsupportedImage: "Choose a PNG or JPEG icon image."
        case .iconReplacementUnsupported: "This IPA's icon format cannot be safely replaced by the current signing engine."
        case .cannotStartLocalServer(let reason): "The temporary iPhone install server could not start: \(reason)"
        }
    }
}
