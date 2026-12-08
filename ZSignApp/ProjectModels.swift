import Foundation

struct SigningProject: Codable, Identifiable, Equatable {
    var id: UUID
    var folderPath: String
    var sourceIPAPath: String
    var originalDisplayName: String
    var displayName: String
    var originalBundleIdentifier: String
    var bundleIdentifier: String
    var version: String
    var buildNumber: String
    var fileSizeBytes: Int64
    var previewIconPath: String?
    var replacementIconPath: String?
    var iconTargets: [ProjectIconTarget]
    var hasAssetCatalogIcon: Bool

    var canReplaceIcon: Bool { !iconTargets.isEmpty }
}

struct ProjectIconTarget: Codable, Equatable {
    var relativePath: String
    var pixelWidth: Int
    var pixelHeight: Int
}

struct SigningCertificateDetails: Equatable {
    var subject: String
    var validFrom: Date?
    var expiresAt: Date?
}
