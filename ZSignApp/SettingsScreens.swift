import SwiftUI
import WebKit

struct ProjectOrderSettingsScreen: View {
    @AppStorage("projects.sortOrder") private var sortOrder = "recent"
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    var body: some View {
        ZStack {
            SigningPalette.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Choose how imported IPA projects are arranged.")
                        .font(.system(size: 14)).foregroundStyle(SigningPalette.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Project order", selection: $sortOrder) {
                            Text("Recently Added").tag("recent")
                            Text("App Name").tag("name")
                            Text("Largest IPA").tag("largest")
                        }
                        .pickerStyle(.inline)
                        Text("This changes list order only. It does not modify the IPA or its signing settings.")
                            .font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                    }
                    .padding(16)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
                }
                .padding(18)
            }
        }
        .navigationTitle("Project Order")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color(hex: accentHex))
        .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
    }
}

struct BrowserDataSettingsScreen: View {
    @State private var confirmClear = false
    @State private var isClearing = false
    @State private var message: String?
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    var body: some View {
        ZStack {
            SigningPalette.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Website Data")
                        .font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(SigningPalette.primary)
                    Text("Remove cookies, cached files, and local website data saved by the in-app browser. This may sign you out of websites. It does not remove IPA projects or signing credentials.")
                        .font(.system(size: 13)).foregroundStyle(SigningPalette.secondary)
                    Button { confirmClear = true } label: {
                        HStack {
                            if isClearing { ProgressView().tint(SigningPalette.onAccent) }
                            Text(isClearing ? "Clearing…" : "Clear Browser Website Data")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(SigningPalette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(SigningPalette.onAccent)
                    }
                    .disabled(isClearing)
                    if let message {
                        Text(message).font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                    }
                }
                .padding(18)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
                Spacer(minLength: 0)
            }
            .padding(18)
        }
        .navigationTitle("Browser Data")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color(hex: accentHex))
        .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        .confirmationDialog("Clear all in-app browser website data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Website Data", role: .destructive, action: clearWebsiteData)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func clearWebsiteData() {
        isClearing = true
        message = nil
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {
            DispatchQueue.main.async {
                isClearing = false
                message = "In-app browser website data was cleared."
            }
        }
    }
}

struct AppearanceSettingsScreen: View {
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    private let presets = ["#F5AB38", "#4A9EFF", "#A879FF", "#35C98A", "#F06A9B", "#E85D5D"]

    var body: some View {
        ZStack {
            SigningPalette.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Appearance")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(SigningPalette.primary)
                        Picker("Theme", selection: $themeMode) {
                            Text("System").tag("system")
                            Text("Dark").tag("dark")
                            Text("Light").tag("light")
                        }
                        .pickerStyle(.segmented)
                        HStack {
                            Text("Custom accent color").foregroundStyle(SigningPalette.primary)
                            Spacer()
                            ColorPicker("Choose accent color", selection: Binding(
                                get: { Color(hex: accentHex) },
                                set: { accentHex = $0.hexString }
                            ), supportsOpacity: false)
                            .labelsHidden()
                        }
                        HStack(spacing: 14) {
                            ForEach(presets, id: \.self) { preset in
                                Button { accentHex = preset } label: {
                                    Circle().fill(Color(hex: preset)).frame(width: 30, height: 30)
                                        .overlay(Circle().stroke(accentHex == preset ? SigningPalette.primary : .clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Select accent color \(preset)")
                            }
                        }
                    }
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))

                    Text("The glass-style panels follow the selected system appearance. Accent colors affect buttons and interactive controls.")
                        .font(.system(size: 13)).foregroundStyle(SigningPalette.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(18)
            }
        }
        .navigationTitle("Theme & Colors")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color(hex: accentHex))
        .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
    }
}

struct StorageSettingsScreen: View {
    @ObservedObject var store: SignerStore
    @State private var projectBytes: Int64 = 0
    @State private var credentialBytes: Int64 = 0
    @State private var outputBytes: Int64 = 0
    @State private var confirmCleanup = false
    @State private var cleanupMessage: String?
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    private var totalBytes: Int64 { projectBytes + credentialBytes + outputBytes }

    var body: some View {
        ZStack {
            SigningPalette.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("ZSign Usage").font(.system(size: 18, weight: .bold, design: .rounded))
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(SigningPalette.primary)
                        Text("Storage used by imported IPA projects, signing credentials, and generated signed IPA files.")
                            .font(.system(size: 13)).foregroundStyle(SigningPalette.secondary)
                        ProgressView(value: Double(outputBytes), total: Double(max(totalBytes, 1)))
                            .tint(SigningPalette.accent)
                        Text("Generated outputs can be cleaned without deleting source projects or credentials.")
                            .font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                    }
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 16) {
                        Text("Location Breakdown").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(SigningPalette.primary)
                        usageRow("IPA Projects", bytes: projectBytes, color: .purple)
                        usageRow("Signing Credentials", bytes: credentialBytes, color: .green)
                        usageRow("Signed IPA Outputs", bytes: outputBytes, color: SigningPalette.accent)
                    }
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 13) {
                        Text("Cleanup Items").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(SigningPalette.primary)
                        Text("Only generated signed IPA copies are removable here. Original IPA projects and P12/profile files stay untouched.")
                            .font(.system(size: 13)).foregroundStyle(SigningPalette.secondary)
                        HStack(spacing: 12) {
                            Image(systemName: "archivebox.fill").foregroundStyle(SigningPalette.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Generated signed IPAs").font(.system(size: 15, weight: .semibold)).foregroundStyle(SigningPalette.primary)
                                Text("Safe to regenerate by signing again").font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                            }
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: outputBytes, countStyle: .file))
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(SigningPalette.secondary)
                        }
                        .padding(.vertical, 5)
                        Button { confirmCleanup = true } label: {
                            Text("Clean Signed IPA Outputs")
                                .font(.system(size: 15, weight: .bold))
                                .frame(maxWidth: .infinity).padding(.vertical, 14)
                                .background(SigningPalette.accent, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .foregroundStyle(SigningPalette.onAccent)
                        }
                        .disabled(outputBytes == 0 || !store.canCleanGeneratedSignedIPAs)
                        if let cleanupMessage {
                            Text(cleanupMessage).font(.system(size: 12)).foregroundStyle(SigningPalette.secondary)
                        }
                    }
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
                }
                .padding(18)
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color(hex: accentHex))
        .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        .onAppear(perform: refreshUsage)
        .onChange(of: store.projects) { _ in refreshUsage() }
        .onChange(of: store.lastOutput?.url) { _ in refreshUsage() }
        .confirmationDialog("Delete generated signed IPA files?", isPresented: $confirmCleanup, titleVisibility: .visible) {
            Button("Clean Signed IPA Outputs", role: .destructive) {
                let removed = store.deleteGeneratedSignedIPAs()
                cleanupMessage = "Freed \(ByteCountFormatter.string(fromByteCount: removed, countStyle: .file)). Source projects and credentials were kept."
                refreshUsage()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func usageRow(_ title: String, bytes: Int64, color: Color) -> some View {
        VStack(spacing: 7) {
            HStack {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(SigningPalette.primary)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(SigningPalette.secondary)
            }
            ProgressView(value: Double(bytes), total: Double(max(totalBytes, 1))).tint(color)
        }
    }

    private func refreshUsage() {
        var credentials: Int64 = 0
        if let url = store.p12URL { credentials += directorySize(url) }
        if let url = store.profileURL { credentials += directorySize(url) }
        credentialBytes = credentials
        outputBytes = store.projects.reduce(0) { sum, project in
            sum + directorySize(URL(fileURLWithPath: project.folderPath).appendingPathComponent("Signed", isDirectory: true))
        }
        let allProjectBytes = store.projects.reduce(0) { $0 + directorySize(URL(fileURLWithPath: $1.folderPath)) }
        projectBytes = max(0, allProjectBytes - outputBytes)
    }

    private func directorySize(_ url: URL) -> Int64 {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            total += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
