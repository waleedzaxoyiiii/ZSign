import SwiftUI
import WebKit

struct IPAWebBrowserScreen: View {
    @ObservedObject var store: SignerStore
    let onImportedIPA: () -> Void
    @StateObject private var browser = IPAWebBrowserController()
    @State private var address = ""
    @State private var isDownloading = false
    @State private var downloadProgress: Double?
    @State private var downloadedBytes: Int64 = 0
    @State private var expectedDownloadBytes: Int64?
    @State private var downloadTask: Task<Void, Never>?
    @State private var message: String?
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    var body: some View {
        NavigationStack {
            ZStack {
                SigningPalette.background.ignoresSafeArea()
                VStack(spacing: 12) {
                    HStack(spacing: 9) {
                        Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(SigningPalette.secondary)
                        TextField("Website or direct IPA link", text: $address)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.plain)
                            .foregroundStyle(SigningPalette.primary)
                            .submitLabel(.go)
                            .onSubmit { openAddress() }
                        Button("Go", action: openAddress)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(SigningPalette.accent)
                    }
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))

                    HStack(spacing: 10) {
                        Button { browser.webView.goBack() } label: { Image(systemName: "chevron.left") }
                            .disabled(!browser.webView.canGoBack)
                        Button { browser.webView.goForward() } label: { Image(systemName: "chevron.right") }
                            .disabled(!browser.webView.canGoForward)
                        Button { browser.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                        Spacer()
                        Button {
                            guard let url = URL(string: address) else { return }
                            startDownload(from: url)
                        } label: {
                            Label("Download IPA", systemImage: "arrow.down.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .disabled(isDownloading || address.isEmpty)
                        .foregroundStyle(SigningPalette.accent)
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(SigningPalette.primary)
                    .padding(.horizontal, 5)

                    if isDownloading {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("Downloading IPA", systemImage: "arrow.down.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(SigningPalette.primary)
                                Spacer()
                                if let downloadProgress {
                                    Text("\(Int((downloadProgress * 100).rounded()))%")
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(SigningPalette.accent)
                                } else {
                                    Text("Preparing…")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(SigningPalette.secondary)
                                }
                            }
                            if let downloadProgress {
                                ProgressView(value: downloadProgress).tint(SigningPalette.accent)
                            } else {
                                ProgressView().tint(SigningPalette.accent)
                            }
                            HStack {
                                Text(ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file))
                                Spacer()
                                Text(expectedDownloadBytes.map {
                                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                                } ?? "Total size unavailable")
                            }
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(SigningPalette.secondary)
                        }
                        .padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
                        .accessibilityElement(children: .combine)
                    }

                    if let message {
                        Text(message).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(SigningPalette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    WebViewContainer(webView: browser.webView)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
                        .background(SigningPalette.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .padding(14)
            }
            .navigationTitle("IPA Browser")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Color(hex: accentHex))
            .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
            .onAppear {
                browser.onIPAURL = { url in startDownload(from: url) }
            }
            .onDisappear {
                downloadTask?.cancel()
                downloadTask = nil
            }
            .onChange(of: browser.currentAddress) { newValue in
                if !newValue.isEmpty { address = newValue }
            }
        }
    }

    private func openAddress() {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if URL(string: text)?.scheme == nil { text = "https://" + text }
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host != nil else {
            message = "Enter a valid HTTPS website or IPA link."
            return
        }
        address = url.absoluteString
        message = nil
        browser.load(url)
    }

    private func startDownload(from url: URL) {
        guard !isDownloading && downloadTask == nil else { return }
        downloadTask = Task { await downloadIPA(from: url) }
    }

    @MainActor
    private func downloadIPA(from url: URL) async {
        guard url.scheme?.lowercased() == "https" else {
            message = "IPA downloads require a secure HTTPS link."
            return
        }
        guard !isDownloading && !store.isImporting else {
            downloadTask = nil
            if store.isImporting { message = "Wait for the current file import to finish before downloading another IPA." }
            return
        }
        isDownloading = true
        downloadProgress = nil
        downloadedBytes = 0
        expectedDownloadBytes = nil
        message = "Downloading IPA…"
        defer {
            isDownloading = false
            downloadProgress = nil
            downloadTask = nil
        }
        do {
            let progressDelegate = BrowserDownloadProgressDelegate { written, expected in
                Task { @MainActor in
                    self.downloadedBytes = written
                    self.expectedDownloadBytes = expected
                    self.downloadProgress = expected.map { min(1, Double(written) / Double($0)) }
                }
            }
            let (temporaryURL, response) = try await URLSession.shared.download(from: url, delegate: progressDelegate)
            guard response.url?.scheme?.lowercased() == "https",
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                try? FileManager.default.removeItem(at: temporaryURL)
                throw BrowserDownloadError.badResponse
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: temporaryURL)
                message = "Download canceled."
                return
            }
            let suggested = response.suggestedFilename ?? url.lastPathComponent
            guard suggested.lowercased().hasSuffix(".ipa") || url.pathExtension.lowercased() == "ipa" else {
                try? FileManager.default.removeItem(at: temporaryURL)
                throw BrowserDownloadError.notIPA
            }
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("ZSign-Browser-\(UUID().uuidString).ipa")
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            if store.importDownloadedIPA(destination) {
                message = "Downloaded IPA added to Projects. Reading its app information…"
                onImportedIPA()
            } else {
                message = "Another file is being imported. The downloaded temporary file was removed."
            }
        } catch {
            message = Task.isCancelled ? "Download canceled." : error.localizedDescription
        }
    }
}

private final class BrowserDownloadProgressDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Int64, Int64?) -> Void

    init(onProgress: @escaping (Int64, Int64?) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let expectedBytes = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        DispatchQueue.main.async { self.onProgress(totalBytesWritten, expectedBytes) }
    }
}

private struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
private final class IPAWebBrowserController: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    var onIPAURL: ((URL) -> Void)?
    @Published private(set) var pageTitle = ""
    @Published private(set) var currentAddress = ""

    override init() {
        let contentController = WKUserContentController()
        let script = #"document.addEventListener('click',function(e){var a=e.target.closest('a');if(!a)return;var u=a.href;if(/\.ipa(?:$|[?#])/i.test(u)){e.preventDefault();window.webkit.messageHandlers.ipaLink.postMessage(u);}},true);"#
        contentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        contentController.add(self, name: "ipaLink")
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "ipaLink", let text = message.body as? String, let url = URL(string: text) else { return }
        onIPAURL?(url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageTitle = webView.title ?? ""
        currentAddress = webView.url?.absoluteString ?? ""
    }
}

private enum BrowserDownloadError: LocalizedError {
    case badResponse
    case notIPA
    var errorDescription: String? {
        switch self {
        case .badResponse: "The website did not return a successful download."
        case .notIPA: "The link does not appear to point to an IPA file."
        }
    }
}
