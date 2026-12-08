import Foundation

/// Generates the system-install handoff used by iOS. Only app metadata and a
/// temporary loopback URL are sent to the HTTPS manifest service; IPA bytes
/// remain in the app container and are served directly by LocalInstallServer.
enum OTAInstallManifest {
    private static let endpoint = URL(string: "https://api.palera.in/genPlist")!

    static func manifestURL(for signedIPA: SignedIPA, packageURL: URL) throws -> URL {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw SignerError.manifestUnavailable
        }
        components.queryItems = [
            URLQueryItem(name: "bundleid", value: signedIPA.bundleIdentifier),
            URLQueryItem(name: "name", value: signedIPA.displayName),
            URLQueryItem(name: "version", value: signedIPA.version),
            URLQueryItem(name: "fetchurl", value: packageURL.absoluteString)
        ]
        guard let url = components.url else { throw SignerError.manifestUnavailable }
        return url
    }

    static func verifyManifestAvailable(at manifestURL: URL, expectedPackageURL: URL) async throws {
        var request = URLRequest(url: manifestURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        // The generator's CDN rejects requests without a browser-style UA.
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode),
                  let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let items = root["items"] as? [[String: Any]],
                  let firstItem = items.first,
                  let assets = firstItem["assets"] as? [[String: Any]],
                  let package = assets.first,
                  let target = package["url"] as? String,
                  target == expectedPackageURL.absoluteString,
                  target.hasPrefix("http://127.0.0.1:") else {
                throw SignerError.invalidManifest
            }
        } catch let error as SignerError {
            throw error
        } catch {
            throw SignerError.manifestUnavailable
        }
    }

    static func itmsServicesURL(manifestURL: URL) -> URL {
        var components = URLComponents(string: "itms-services://")!
        components.queryItems = [
            URLQueryItem(name: "action", value: "download-manifest"),
            URLQueryItem(name: "url", value: manifestURL.absoluteString)
        ]
        return components.url!
    }
}
