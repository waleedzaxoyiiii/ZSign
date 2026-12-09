import SwiftUI
import UniformTypeIdentifiers
import UIKit
import PhotosUI

private enum MainTab: Hashable { case library, browser, settings }

struct ContentView: View {
    @StateObject private var store = SignerStore()
    @State private var selectedTab: MainTab = .library
    @State private var importKind: ImportKind?
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    var body: some View {
        TabView(selection: $selectedTab) {
            ProjectsScreen(store: store, onImport: { showImporter(.ipa) })
                .tabItem { Label("Projects", systemImage: "cube.box.fill") }
                .tag(MainTab.library)
            IPAWebBrowserScreen(store: store, onImportedIPA: { selectedTab = .library })
                .tabItem { Label("Browser", systemImage: "safari") }
                .tag(MainTab.browser)
            SettingsHomeScreen(store: store, onImport: showImporter)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(MainTab.settings)
        }
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassTabBar(selection: $selectedTab)
        }
        .tint(Color(hex: accentHex))
        .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        .onOpenURL { openSharedFile($0) }
        .sheet(item: $importKind) { kind in
            SystemFileImporterView(allowedContentTypes: kind.contentTypes) { urls in
                importKind = nil
                if let url = urls.first { store.importFile(url, as: kind) }
            }
            .ignoresSafeArea()
        }
        .alert("Unable to continue", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "Please try again.")
        }
    }

    private func showImporter(_ kind: ImportKind) { importKind = kind }

    private func openSharedFile(_ url: URL) {
        guard url.isFileURL else { return }
        let kind: ImportKind
        switch url.pathExtension.lowercased() {
        case "ipa": kind = .ipa
        case "p12": kind = .p12
        case "mobileprovision": kind = .profile
        default:
            store.errorMessage = "ZSign can open IPA, P12, and mobileprovision files."
            return
        }
        selectedTab = url.pathExtension.lowercased() == "ipa" ? .library : .settings
        store.importFile(url, as: kind)
    }
}

private struct GlassTabBar: View {
    @Binding var selection: MainTab

    var body: some View {
        bar.glassEffect(.regular.interactive(), in: Capsule())
    }

    private var bar: some View {
        HStack(spacing: 7) {
            tabButton(.library, title: "Projects", symbol: "cube.box.fill")
            tabButton(.browser, title: "Browser", symbol: "safari.fill")
            tabButton(.settings, title: "Settings", symbol: "gearshape.fill")
        }
        .padding(8)
        .padding(.horizontal, 26)
        .padding(.top, 7)
        .padding(.bottom, 6)
    }

    private func tabButton(_ tab: MainTab, title: String, symbol: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { selection = tab }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                Text(title).font(.system(size: 10, weight: selection == tab ? .semibold : .medium))
            }
            .foregroundStyle(selection == tab ? SigningPalette.accent : SigningPalette.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if selection == tab {
                    Capsule().fill(SigningPalette.accent.opacity(0.13)).padding(.horizontal, 3)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private extension ImportKind {
    var contentTypes: [UTType] {
        switch self {
        case .ipa: [UTType(filenameExtension: "ipa", conformingTo: .data) ?? .data]
        case .p12: [UTType(filenameExtension: "p12", conformingTo: .data) ?? .data]
        case .profile: [UTType(filenameExtension: "mobileprovision", conformingTo: .data) ?? .data]
        }
    }
}

private struct SystemFileImporterView: UIViewControllerRepresentable {
    let allowedContentTypes: [UTType]
    let onCompletion: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCompletion: onCompletion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: allowedContentTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onCompletion: ([URL]) -> Void
        init(onCompletion: @escaping ([URL]) -> Void) { self.onCompletion = onCompletion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onCompletion(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onCompletion([]) }
    }
}

enum SigningPalette {
    private static var mode: String { UserDefaults.standard.string(forKey: "appearance.theme") ?? "dark" }
    static var background: Color { mode == "dark" ? Color(red: 0.035, green: 0.045, blue: 0.06) : Color(uiColor: .systemGroupedBackground) }
    static var panel: Color { mode == "dark" ? Color(red: 0.09, green: 0.105, blue: 0.12) : Color(uiColor: .secondarySystemGroupedBackground) }
    static var field: Color { mode == "dark" ? Color.white.opacity(0.06) : Color(uiColor: .tertiarySystemGroupedBackground) }
    static var primary: Color { mode == "dark" ? .white : .primary }
    static var accent: Color { Color(hex: UserDefaults.standard.string(forKey: "appearance.accentHex") ?? "#F5AB38") }
    static var secondary: Color { mode == "dark" ? Color.white.opacity(0.6) : .secondary }
    static var border: Color { mode == "dark" ? Color.white.opacity(0.07) : Color.black.opacity(0.1) }
    static var onAccent: Color {
        let color = UIColor(accent)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (0.299 * red + 0.587 * green + 0.114 * blue) > 0.55 ? .black : .white
    }
    static func colorScheme(for mode: String) -> ColorScheme? {
        switch mode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

private struct LibraryScreen: View {
    @ObservedObject var store: SignerStore
    let onImport: () -> Void
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    var body: some View {
        NavigationStack {
            ZStack {
                SigningPalette.background.ignoresSafeArea()
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("SIGN ON THIS IPHONE")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .tracking(1.8)
                                .foregroundStyle(SigningPalette.accent)
                            Text("Your apps, your signing identity.")
                                .font(.system(size: 25, weight: .bold, design: .rounded))
                                .foregroundStyle(SigningPalette.primary)
                            Text("Import an IPA, review its real metadata, then edit and sign it locally.")
                                .font(.system(size: 14))
                                .foregroundStyle(SigningPalette.secondary)
                            Button(action: onImport) {
                                Label(store.isImporting ? "Reading IPA…" : "Choose IPA from Files", systemImage: "plus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(SigningPalette.accent, in: RoundedRectangle(cornerRadius: 14))
                                    .foregroundStyle(SigningPalette.onAccent)
                            }
                            .disabled(store.isImporting || store.isSigning)
                            if store.isImporting { ProgressView().tint(SigningPalette.accent) }
                        }
                        .padding(.vertical, 9)
                        .listRowBackground(SigningPalette.panel)
                    }
                    Section("IPA LIBRARY") {
                        if store.projects.isEmpty {
                            Text("Your imported apps will appear here.")
                                .font(.system(size: 14))
                                .foregroundStyle(SigningPalette.secondary)
                                .listRowBackground(SigningPalette.panel)
                        } else {
                            ForEach(store.projects) { project in
                                NavigationLink(value: project.id) {
                                    ProjectRow(project: project)
                                }
                                .listRowBackground(SigningPalette.panel)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { store.deleteProject(project.id) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            if store.isSigning || store.isInstalling { ProgressView().tint(SigningPalette.accent) }
                            Text(store.statusText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(SigningPalette.secondary)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(SigningPalette.background)
                    }
                }
                .scrollContentBackground(.hidden)
                .listStyle(.insetGrouped)
            }
            .navigationTitle("IPA Library")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                ProjectEditorScreen(store: store, projectID: id)
            }
            .tint(Color(hex: accentHex))
            .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        }
    }
}

private struct ProjectRow: View {
    let project: SigningProject
    var body: some View {
        HStack(spacing: 13) {
            AppIconView(path: project.replacementIconPath ?? project.previewIconPath, size: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.displayName).font(.system(size: 16, weight: .semibold)).foregroundStyle(SigningPalette.primary).lineLimit(1)
                Text(project.bundleIdentifier).font(.system(size: 11, design: .monospaced)).foregroundStyle(SigningPalette.secondary).lineLimit(1)
                Text("Version \(project.version) · \(ByteCountFormatter.string(fromByteCount: project.fileSizeBytes, countStyle: .file))")
                    .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
    }
}

struct ProjectEditorScreen: View {
    @ObservedObject var store: SignerStore
    let projectID: UUID
    @State private var draft: SigningProject
    @State private var selectedIconItem: PhotosPickerItem?
    @State private var editingName = false
    @State private var editingBundleIdentifier = false
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    init(store: SignerStore, projectID: UUID) {
        self.store = store
        self.projectID = projectID
        _draft = State(initialValue: store.project(for: projectID) ?? SigningProject(
            id: projectID, folderPath: "", sourceIPAPath: "", originalDisplayName: "App", displayName: "App",
            originalBundleIdentifier: "com.example.app", bundleIdentifier: "com.example.app", version: "Unknown",
            buildNumber: "Unknown", fileSizeBytes: 0, previewIconPath: nil, replacementIconPath: nil,
            iconTargets: [], hasAssetCatalogIcon: false
        ))
    }

    var body: some View {
        ZStack {
            SigningPalette.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    appInformation
                    signingSection
                }
                .padding(18)
            }
        }
        .navigationTitle("Edit & Sign")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: draft) { updated in store.updateProject(updated) }
        .onChange(of: selectedIconItem) { item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) {
                        store.saveReplacementIcon(data, for: projectID)
                    } else {
                        SigningDiagnostics.record(stage: "photo-import", details: "Photo picker returned no image data")
                        store.errorMessage = "The selected photo could not be loaded. Choose another image."
                    }
                } catch {
                    store.reportError(error, stage: "photo-import")
                }
                selectedIconItem = nil
            }
        }
        .onChange(of: store.project(for: projectID)?.replacementIconPath) { _ in
            if let latest = store.project(for: projectID) { draft = latest }
        }
        .onChange(of: store.project(for: projectID)?.bundleIdentifier) { identifier in
            if let identifier, draft.bundleIdentifier != identifier { draft.bundleIdentifier = identifier }
        }
        .overlay(alignment: .bottom) { signingOverlay }
        .tint(Color(hex: accentHex))
        .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
    }

    private var appInformation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("APP INFORMATION").font(.system(size: 11, weight: .bold, design: .rounded)).tracking(1.5).foregroundStyle(SigningPalette.secondary)
            HStack(spacing: 15) {
                AppIconView(path: draft.replacementIconPath ?? draft.previewIconPath, size: 76)
                    .overlay(alignment: .bottomTrailing) {
                        if draft.canReplaceIcon {
                            PhotosPicker(selection: $selectedIconItem, matching: .images, photoLibrary: .shared()) {
                                Image(systemName: "pencil").font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(SigningPalette.onAccent).frame(width: 28, height: 28)
                                    .background(SigningPalette.accent, in: Circle())
                                    .overlay(Circle().stroke(SigningPalette.panel, lineWidth: 2))
                            }
                            .accessibilityLabel("Choose app icon from Photos")
                        }
                    }
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 8) {
                        Group {
                            if editingName {
                                TextField("App Name", text: binding(\.displayName))
                                    .textInputAutocapitalization(.words).textFieldStyle(SigningFieldStyle())
                            } else {
                                Text(draft.displayName).font(.system(size: 18, weight: .bold)).lineLimit(2)
                            }
                        }
                        .foregroundStyle(SigningPalette.primary)
                        Button { editingName.toggle() } label: {
                            Image(systemName: editingName ? "checkmark" : "pencil").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(SigningPalette.accent).accessibilityLabel(editingName ? "Done editing app name" : "Edit app name")
                    }
                    Text("Version \(draft.version) · Build \(draft.buildNumber)")
                        .font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: draft.fileSizeBytes, countStyle: .file))
                        .font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                }
                Spacer(minLength: 0)
            }
            Divider().overlay(SigningPalette.border)
            HStack(spacing: 10) {
                fieldLabel("Bundle Identifier")
                Spacer(minLength: 4)
                Button { editingBundleIdentifier.toggle() } label: {
                    Image(systemName: editingBundleIdentifier ? "checkmark" : "pencil")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(SigningPalette.accent)
                .accessibilityLabel(editingBundleIdentifier ? "Done editing Bundle Identifier" : "Edit Bundle Identifier")
            }
            if editingBundleIdentifier {
                TextField("Bundle Identifier", text: binding(\.bundleIdentifier))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(SigningFieldStyle())
            } else {
                Text(draft.bundleIdentifier).font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(SigningPalette.primary).textSelection(.enabled)
            }
            Divider().overlay(SigningPalette.border)
            metadataRow("Version Number", value: draft.version)
            metadataRow("Build Number", value: draft.buildNumber)
            Button("Restore original metadata") {
                store.restoreOriginalMetadata(for: projectID)
                if let updated = store.project(for: projectID) { draft = updated }
            }
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(SigningPalette.accent)
        }
        .padding(17)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
    }

    private var signingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SIGNING & INSTALLATION").font(.system(size: 11, weight: .bold, design: .rounded)).tracking(1.5).foregroundStyle(SigningPalette.secondary)
            credentialStatusRow("P12 certificate", isReady: store.p12URL != nil && store.hasSavedPassword)
            credentialStatusRow("Provisioning profile", isReady: store.profileURL != nil)
            Button { store.sign(project: draft) } label: {
                HStack(spacing: 10) {
                    if store.isSigning || store.isInstalling { ProgressView().tint(SigningPalette.onAccent) }
                    else { Image(systemName: "signature") }
                    Text(store.isSigning ? "Signing…" : store.isInstalling ? "Handing off to iOS…" : "Sign & Install")
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    if !store.isSigning && !store.isInstalling { Image(systemName: "arrow.right") }
                }
                .foregroundStyle(SigningPalette.onAccent).padding(16).background(SigningPalette.accent, in: RoundedRectangle(cornerRadius: 15))
            }
            .disabled(store.isSigning || store.isInstalling)
            if let output = store.lastOutput, output.projectID == projectID {
                Button {
                    Task { await store.installOutput(output) }
                } label: {
                    Label("Retry iOS install handoff", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).padding(12)
                        .background(SigningPalette.field, in: RoundedRectangle(cornerRadius: 13))
                }
                .foregroundStyle(SigningPalette.accent).disabled(store.isSigning || store.isInstalling)
            }
            Text(store.statusText).font(.system(size: 12, weight: .medium)).foregroundStyle(SigningPalette.secondary)
        }
        .padding(17)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
    }

    @ViewBuilder private var signingOverlay: some View {
        if store.isSigning || store.isInstalling {
            VStack(spacing: 8) {
                ProgressView().tint(SigningPalette.accent)
                Text(store.statusText).font(.system(size: 12, weight: .medium)).foregroundStyle(SigningPalette.primary).multilineTextAlignment(.center)
            }
            .padding(15).frame(maxWidth: .infinity).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
    }

    private func binding(_ keyPath: WritableKeyPath<SigningProject, String>) -> Binding<String> {
        Binding(get: { draft[keyPath: keyPath] }, set: { value in
            draft[keyPath: keyPath] = value
            store.updateProject(draft)
        })
    }

    private func fieldLabel(_ value: String) -> some View {
        Text(value.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(SigningPalette.secondary)
    }

    private func metadataRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
            Spacer()
            Text(value).font(.system(size: 11, design: .monospaced)).foregroundStyle(SigningPalette.primary.opacity(0.85)).multilineTextAlignment(.trailing)
        }
    }

    private func credentialStatusRow(_ title: String, isReady: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(isReady ? .green : SigningPalette.accent)
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(SigningPalette.primary)
            Spacer()
            Text(isReady ? "Ready" : "Open Certificates")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(SigningPalette.secondary)
        }
    }
}

private struct SettingsHomeScreen: View {
    @ObservedObject var store: SignerStore
    let onImport: (ImportKind) -> Void
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    var body: some View {
        NavigationStack {
            ZStack {
                SigningPalette.background.ignoresSafeArea()
                List {
                    Section("PREFERENCES") {
                        NavigationLink {
                            AppearanceSettingsScreen()
                        } label: {
                            Label("Theme & Colors", systemImage: "paintpalette.fill")
                                .foregroundStyle(SigningPalette.primary)
                        }
                        .listRowBackground(SigningPalette.panel)
                        NavigationLink {
                            StorageSettingsScreen(store: store)
                        } label: {
                            Label("Storage & Cleanup", systemImage: "externaldrive.fill")
                                .foregroundStyle(SigningPalette.primary)
                        }
                        .listRowBackground(SigningPalette.panel)
                        NavigationLink {
                            CertificatesSettingsScreen(store: store, onImport: onImport)
                        } label: {
                            Label("Certificates", systemImage: "key.fill")
                                .foregroundStyle(SigningPalette.primary)
                        }
                        .listRowBackground(SigningPalette.panel)
                    }
                    Section("APP OPTIONS") {
                        NavigationLink {
                            ProjectOrderSettingsScreen()
                        } label: {
                            Label("Project Order", systemImage: "arrow.up.arrow.down")
                                .foregroundStyle(SigningPalette.primary)
                        }
                        .listRowBackground(SigningPalette.panel)
                        NavigationLink {
                            BrowserDataSettingsScreen()
                        } label: {
                            Label("Browser Data", systemImage: "hand.raised.fill")
                                .foregroundStyle(SigningPalette.primary)
                        }
                        .listRowBackground(SigningPalette.panel)
                    }
                }
                .scrollContentBackground(.hidden)
                .listStyle(.insetGrouped)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Color(hex: accentHex))
            .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        }
    }
}

private struct CertificatesSettingsScreen: View {
    @ObservedObject var store: SignerStore
    let onImport: (ImportKind) -> Void
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"
    @AppStorage("credentials.p12DisplayName") private var p12DisplayName = ""
    @AppStorage("credentials.profileDisplayName") private var profileDisplayName = ""

    var body: some View {
        ZStack {
                SigningPalette.background.ignoresSafeArea()
                List {
                    Section("SIGN CERTIFICATES") {
                        if let p12URL = store.p12URL {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField(p12DisplayName.isEmpty ? (store.certificateDetails?.subject ?? "P12 Certificate") : "Certificate display name", text: $p12DisplayName)
                                    .font(.system(size: 15, weight: .semibold)).textFieldStyle(SigningFieldStyle())
                                    .accessibilityLabel("Certificate display name")
                                if let details = store.certificateDetails {
                                    Text(certificateState(details)).font(.system(size: 12, weight: .medium)).foregroundStyle(certificateColor(details))
                                    if let date = details.expiresAt { Text("Expires \(date.formatted(date: .abbreviated, time: .omitted))").font(.system(size: 11)).foregroundStyle(SigningPalette.secondary) }
                                    DisclosureGroup("Full certificate details") {
                                        VStack(alignment: .leading, spacing: 7) {
                                            Text(details.subject).textSelection(.enabled)
                                            if let start = details.validFrom { Text("Valid from \(start.formatted(date: .abbreviated, time: .omitted))") }
                                            if let expiry = details.expiresAt { Text("Expires \(expiry.formatted(date: .abbreviated, time: .omitted))") }
                                            Text(store.isCertificateInProfile ? "Certificate appears in the selected profile." : "Profile match is displayed for information only.")
                                        }
                                        .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary).padding(.vertical, 5)
                                    }
                                    .font(.system(size: 12, weight: .medium)).tint(SigningPalette.accent)
                                } else if let message = store.certificateError {
                                    Text(store.hasSavedPassword ? message : "Enter the password below to inspect this P12.")
                                        .font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                                } else { ProgressView().tint(SigningPalette.accent) }
                                Button("Replace P12") { onImport(.p12) }
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(SigningPalette.accent)
                            }
                            .padding(.vertical, 4)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { store.deleteP12() } label: { Label("Delete", systemImage: "trash") }
                            }
                            .listRowBackground(SigningPalette.panel)
                        } else {
                            Button { onImport(.p12) } label: { Label("Import P12", systemImage: "plus.circle.fill") }
                                .foregroundStyle(SigningPalette.accent).listRowBackground(SigningPalette.panel)
                        }

                        if store.p12URL != nil && !store.hasSavedPassword {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("P12 PASSWORD").font(.system(size: 10, weight: .bold)).tracking(1.3).foregroundStyle(SigningPalette.secondary)
                                SecureField("Enter password (or leave empty if none)", text: Binding(
                                    get: { store.p12Password }, set: { store.updatePasswordDraft($0) }
                                ))
                                .textContentType(.password).textFieldStyle(SigningFieldStyle())
                                .submitLabel(.done).onSubmit { store.savePassword() }
                                Button("Save password in Keychain") { store.savePassword() }
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(SigningPalette.accent)
                                Text("This field disappears after saving. Deleting the P12 also deletes its saved password.")
                                    .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary)
                            }
                            .padding(.vertical, 5)
                            .listRowBackground(SigningPalette.panel)
                        } else if store.p12URL != nil {
                            HStack {
                                Label("Password saved in Keychain", systemImage: "lock.fill").font(.system(size: 12)).foregroundStyle(.green)
                                Spacer()
                                Button("Change") { store.changeSavedPassword() }.font(.system(size: 12, weight: .semibold)).foregroundStyle(SigningPalette.accent)
                            }.listRowBackground(SigningPalette.panel)
                        }
                        if let profileDetails = store.profileDetails {
                            HStack(spacing: 8) {
                                Image(systemName: store.certificateDER == nil ? "questionmark.circle" : (store.isCertificateInProfile ? "checkmark.shield.fill" : "exclamationmark.circle"))
                                    .foregroundStyle(store.certificateDER == nil ? .orange : (store.isCertificateInProfile ? .green : .red))
                                Text(store.p12URL == nil
                                     ? "Profile parsed; add a P12 to check certificate match."
                                     : (store.certificateDER == nil
                                        ? "Certificate match cannot be inspected by iOS; ZSign will still try signing."
                                        : (profileDetails.developerCertificates.isEmpty
                                           ? "Profile certificate list unavailable; ZSign will check it during signing."
                                           : "Certificate is included in profile: \(store.isCertificateInProfile ? "Yes" : "No")")))
                                    .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary)
                            }.listRowBackground(SigningPalette.panel)
                        }
                    }
                    Section("PROVISIONING PROFILE") {
                        if let profileURL = store.profileURL {
                            VStack(alignment: .leading, spacing: 7) {
                                TextField(profileDisplayName.isEmpty ? (store.profileDetails?.name ?? "Provisioning Profile") : "Profile display name", text: $profileDisplayName)
                                    .font(.system(size: 15, weight: .semibold)).textFieldStyle(SigningFieldStyle())
                                    .accessibilityLabel("Provisioning profile display name")
                                if let details = store.profileDetails {
                                    Text(profileState(details)).font(.system(size: 12, weight: .medium)).foregroundStyle(details.isExpired ? .red : (details.expiresAt == nil ? .orange : .green))
                                    if let expiry = details.expiresAt { Text("Expires \(expiry.formatted(date: .abbreviated, time: .omitted))").font(.system(size: 11)).foregroundStyle(SigningPalette.secondary) }
                                    DisclosureGroup("Full profile details") {
                                        VStack(alignment: .leading, spacing: 7) {
                                            Text("Profile name: \(details.name)")
                                            Text("UUID: \(details.uuid ?? "Unavailable")").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                            Text("Authorized App ID: \(details.authorizedBundleIdentifier ?? "Unavailable")").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                            Text("App ID Prefix: \(details.applicationIdentifierPrefixDescription)").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                            Text("Team ID: \(details.teamIdentifierDescription)").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                            Text(details.deviceScopeDescription)
                                            if !details.includesAllDevices { Text("iOS does not let this app confirm whether this device UDID is registered in the profile.") }
                                            Text("These details are informational. The selected profile is passed directly to Zsign during signing.")
                                        }
                                        .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary).padding(.vertical, 5)
                                    }
                                    .font(.system(size: 12, weight: .medium)).tint(SigningPalette.accent)
                                } else if let message = store.profileError {
                                    Text(message).font(.system(size: 12)).foregroundStyle(.orange)
                                } else { ProgressView().tint(SigningPalette.accent) }
                                Button("Replace Profile") { onImport(.profile) }
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(SigningPalette.accent)
                            }
                            .padding(.vertical, 4)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { store.deleteProfile() } label: { Label("Delete", systemImage: "trash") }
                            }
                            .listRowBackground(SigningPalette.panel)
                        } else {
                            Button { onImport(.profile) } label: { Label("Import Provisioning Profile", systemImage: "plus.circle.fill") }
                                .foregroundStyle(SigningPalette.accent).listRowBackground(SigningPalette.panel)
                        }
                    }
                    Section("DIAGNOSTICS") {
                        Text("Technical signing details are saved privately on this iPhone. Share the log only if you want help troubleshooting.")
                            .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary)
                            .listRowBackground(SigningPalette.background)
                        if let logURL = store.diagnosticLogURL {
                            ShareLink(item: logURL) {
                                Label("Share diagnostic log", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(SigningPalette.accent)
                            .listRowBackground(SigningPalette.panel)
                        } else {
                            Text("No diagnostic errors have been recorded.")
                                .font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                                .listRowBackground(SigningPalette.panel)
                        }
                    }
                    Section {
                        Text("P12/profile files stay in this app's protected private storage. Only the P12 password is stored in iOS Keychain. Deleting one credential does not delete IPA projects or app settings.")
                            .font(.system(size: 11)).foregroundStyle(SigningPalette.secondary).listRowBackground(SigningPalette.background)
                    }
                }
                .scrollContentBackground(.hidden)
                .listStyle(.insetGrouped)
            }
            .navigationTitle("Certificates")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Color(hex: accentHex))
            .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
    }

    private func certificateState(_ certificate: SigningCertificateDetails) -> String {
        if let start = certificate.validFrom, start > Date() { return "Not valid yet" }
        if let expiry = certificate.expiresAt, expiry <= Date() { return "Expired" }
        return "Certificate dates are valid"
    }

    private func certificateColor(_ certificate: SigningCertificateDetails) -> Color {
        certificateState(certificate) == "Certificate dates are valid" ? .green : .red
    }

    private func profileState(_ profile: ProvisioningProfileDetails) -> String {
        if profile.isExpired { return "Expired" }
        return profile.expiresAt == nil ? "Expiry date unavailable" : "Profile expiry date is valid"
    }
}

private struct AppIconView: View {
    let path: String?
    let size: CGFloat
    var body: some View {
        Group {
            if let path, let image = UIImage(contentsOfFile: path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "app.fill").font(.system(size: size * 0.4)).foregroundStyle(SigningPalette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(SigningPalette.field)
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
    }
}

private struct SigningFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.padding(13).background(SigningPalette.field, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(SigningPalette.border, lineWidth: 1))
            .foregroundStyle(SigningPalette.primary)
    }
}


extension Color {
    init(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var number: UInt64 = 0
        Scanner(string: value).scanHexInt64(&number)
        let red, green, blue: Double
        if value.count == 6 {
            red = Double((number >> 16) & 0xFF) / 255
            green = Double((number >> 8) & 0xFF) / 255
            blue = Double(number & 0xFF) / 255
        } else {
            red = 0.96; green = 0.67; blue = 0.22
        }
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    var hexString: String {
        let color = UIColor(self)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
    }
}
