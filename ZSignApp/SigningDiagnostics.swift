import Foundation

/// Persists technical signing diagnostics locally without exposing them in the main UI.
enum SigningDiagnostics {
    private static let lock = NSLock()

    static var logURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZSign/Logs/SigningDiagnostics.log", isDirectory: false)
    }

    static var existingLogURL: URL? {
        FileManager.default.fileExists(atPath: logURL.path) ? logURL : nil
    }

    static func record(stage: String, details: String) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let url = logURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                _ = FileManager.default.createFile(atPath: url.path, contents: nil)
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            }
            let timestamp = ISO8601DateFormatter().string(from: Date())
            let line = "[\(timestamp)] [\(stage)] \(details.replacingOccurrences(of: "\n", with: " | "))\n"
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            NSLog("ZSign diagnostics could not be written: %@", error.localizedDescription)
        }
    }

    static func record(stage: String, error: Error) {
        let technical = "\(String(reflecting: error)) — \(error.localizedDescription)"
        record(stage: stage, details: technical)
    }

    static func userMessage(for error: Error) -> String {
        guard let signerError = error as? SignerError else {
            return "The operation couldn't be completed. See Certificates → Diagnostics for details."
        }
        switch signerError {
        case .bundleIDNotAuthorized:
            return "This profile doesn't support the selected Bundle ID. Your choice was kept."
        case .nestedComponentSigningUnsupported:
            return "This app includes extensions that need separate signing data. No Bundle ID was changed."
        case .invalidProvisioningProfile:
            return "The profile details couldn't be read. Signing will check the profile directly."
        case .provisioningProfileExpired:
            return "The selected profile has expired."
        case .certificateNotInProfile:
            return "This certificate isn't allowed by the selected profile."
        case .profileMissingAppIdentifier:
            return "The selected profile can't authorize this app."
        case .cannotStartLocalServer:
            return "The signed app is ready, but the iOS install handoff couldn't start."
        default:
            let message = signerError.errorDescription ?? "The operation couldn't be completed."
            return message.count <= 110 ? message : "The operation couldn't be completed. See Certificates → Diagnostics for details."
        }
    }
}
