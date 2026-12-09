import SwiftUI
import UIKit

struct ProjectsScreen: View {
    @ObservedObject var store: SignerStore
    let onImport: () -> Void
    @State private var searchText = ""
    @AppStorage("projects.sortOrder") private var sortOrder = "recent"
    @AppStorage("appearance.theme") private var themeMode = "dark"
    @AppStorage("appearance.accentHex") private var accentHex = "#F5AB38"

    private var visibleProjects: [SigningProject] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered: [SigningProject]
        switch sortOrder {
        case "name":
            ordered = store.projects.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case "largest":
            ordered = store.projects.sorted { $0.fileSizeBytes > $1.fileSizeBytes }
        default:
            ordered = store.projects
        }
        guard !query.isEmpty else { return ordered }
        return ordered.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SigningPalette.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        HStack {
                            Text("Projects")
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .foregroundStyle(SigningPalette.primary)
                            Spacer()
                            Button(action: onImport) {
                                Image(systemName: "plus")
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(SigningPalette.accent)
                                    .frame(width: 48, height: 48)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().stroke(SigningPalette.border, lineWidth: 1))
                            }
                            .accessibilityLabel("Add IPA project")
                            .disabled(store.isImporting || store.isSigning)
                        }

                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(SigningPalette.secondary)
                            TextField("Search Projects", text: $searchText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .foregroundStyle(SigningPalette.primary)
                        }
                        .padding(.horizontal, 15)
                        .frame(height: 48)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(SigningPalette.border, lineWidth: 1))

                        if store.isImporting {
                            HStack(spacing: 10) {
                                ProgressView().tint(SigningPalette.accent)
                                Text(store.statusText).font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(SigningPalette.secondary)
                                Spacer()
                            }
                            .padding(14)
                            .glassPanel(cornerRadius: 18)
                        }

                        if visibleProjects.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: searchText.isEmpty ? "square.stack.3d.up" : "magnifyingglass")
                                    .font(.system(size: 30)).foregroundStyle(SigningPalette.accent)
                                Text(searchText.isEmpty ? "No Projects Yet" : "No Matches")
                                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(SigningPalette.primary)
                                Text(searchText.isEmpty ? "Add an IPA to view its real app details and sign it on this iPhone." : "Try another app name or Bundle ID.")
                                    .font(.system(size: 13)).foregroundStyle(SigningPalette.secondary)
                                    .multilineTextAlignment(.center)
                                if searchText.isEmpty {
                                    Button(action: onImport) {
                                        Label("Choose IPA", systemImage: "plus")
                                            .font(.system(size: 14, weight: .semibold))
                                            .padding(.horizontal, 18).padding(.vertical, 11)
                                            .background(SigningPalette.accent, in: Capsule())
                                            .foregroundStyle(SigningPalette.onAccent)
                                    }
                                    .disabled(store.isImporting || store.isSigning)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .glassPanel(cornerRadius: 23)
                        } else {
                            LazyVStack(spacing: 13) {
                                ForEach(visibleProjects) { project in
                                    NavigationLink(value: project.id) {
                                        ProjectCard(project: project)
                                    }
                                    .buttonStyle(.plain)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) { store.deleteProject(project.id) } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            store.deleteProject(project.id)
                                        } label: {
                                            Label("Delete Project", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }

                        if !store.statusText.isEmpty && !store.isImporting {
                            Text(store.statusText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(SigningPalette.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 22)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                ProjectEditorScreen(store: store, projectID: id)
            }
            .tint(Color(hex: accentHex))
            .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        }
    }
}

private struct ProjectCard: View {
    let project: SigningProject

    var body: some View {
        HStack(spacing: 15) {
            Group {
                if let path = project.replacementIconPath ?? project.previewIconPath,
                   let image = UIImage(contentsOfFile: path) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 28)).foregroundStyle(SigningPalette.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(SigningPalette.field)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                Text(project.displayName)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(SigningPalette.primary)
                    .lineLimit(1)
                Text(project.bundleIdentifier)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(SigningPalette.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    InfoPill(text: "v\(project.version)", tint: .blue)
                    InfoPill(text: ByteCountFormatter.string(fromByteCount: project.fileSizeBytes, countStyle: .file), tint: SigningPalette.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(SigningPalette.secondary)
        }
        .padding(16)
        .glassPanel(cornerRadius: 23)
        .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
    }
}

private struct InfoPill: View {
    let text: String
    let tint: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(tint.opacity(0.12), in: Capsule())
            .lineLimit(1)
    }
}

private extension View {
    func glassPanel(cornerRadius: CGFloat) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(SigningPalette.border, lineWidth: 1))
    }
}
