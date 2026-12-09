import SwiftUI
import UIKit

struct ProjectsScreen: View {
    @ObservedObject var store: SignerStore
    let onImport: () -> Void
    let onOpenBrowser: () -> Void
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
                List {
                    if store.isImporting {
                        Section {
                            HStack(spacing: 11) {
                                ProgressView().tint(SigningPalette.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Importing IPA")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(SigningPalette.primary)
                                    Text(store.statusText)
                                        .font(.system(size: 12))
                                        .foregroundStyle(SigningPalette.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .listRowBackground(SigningPalette.panel)
                        }
                    }

                    Section {
                        if visibleProjects.isEmpty {
                            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                ContentUnavailableView {
                                    Label("No Apps", systemImage: "square.grid.2x2")
                                } description: {
                                    Text("Import an IPA or browse for one to start your library.")
                                } actions: {
                                    Menu {
                                        Button(action: onImport) {
                                            Label("Import from Files", systemImage: "folder")
                                        }
                                        Button(action: onOpenBrowser) {
                                            Label("Browse for IPA", systemImage: "globe.desk")
                                        }
                                    } label: {
                                        Label("Add IPA", systemImage: "plus")
                                    }
                                    .disabled(store.isImporting || store.isSigning)
                                }
                                .frame(minHeight: 260)
                                .listRowBackground(SigningPalette.background)
                                .listRowSeparator(.hidden)
                            } else {
                                ContentUnavailableView.search(text: searchText)
                                    .frame(minHeight: 220)
                                    .listRowBackground(SigningPalette.background)
                                    .listRowSeparator(.hidden)
                            }
                        } else {
                            ForEach(visibleProjects) { project in
                                NavigationLink(value: project.id) {
                                    ProjectLibraryRow(project: project)
                                }
                                .listRowBackground(SigningPalette.panel)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        store.deleteProject(project.id)
                                    } label: {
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
                    } header: {
                        HStack {
                            Text("Imported Apps")
                            Spacer()
                            Text("\(visibleProjects.count)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(SigningPalette.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(SigningPalette.field, in: Capsule())
                                .accessibilityLabel("\(visibleProjects.count) apps")
                        }
                    }

                    if !store.statusText.isEmpty && !store.isImporting {
                        Section {
                            Text(store.statusText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(SigningPalette.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .listRowBackground(SigningPalette.background)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Search Library")
            .navigationDestination(for: UUID.self) { id in
                ProjectEditorScreen(store: store, projectID: id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(action: onImport) {
                            Label("Import from Files", systemImage: "folder")
                        }
                        Button(action: onOpenBrowser) {
                            Label("Browse for IPA", systemImage: "globe.desk")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add IPA")
                    .disabled(store.isImporting || store.isSigning)
                }
            }
            .tint(Color(hex: accentHex))
            .preferredColorScheme(SigningPalette.colorScheme(for: themeMode))
        }
    }
}

private struct ProjectLibraryRow: View {
    let project: SigningProject

    var body: some View {
        HStack(spacing: 13) {
            Group {
                if let path = project.replacementIconPath ?? project.previewIconPath,
                   let image = UIImage(contentsOfFile: path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(SigningPalette.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(SigningPalette.field)
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(project.displayName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SigningPalette.primary)
                    .lineLimit(1)
                Text(project.bundleIdentifier)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SigningPalette.secondary)
                    .lineLimit(1)
                HStack(spacing: 7) {
                    Text("v\(project.version)")
                    Text("·")
                    Text(ByteCountFormatter.string(fromByteCount: project.fileSizeBytes, countStyle: .file))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SigningPalette.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}
