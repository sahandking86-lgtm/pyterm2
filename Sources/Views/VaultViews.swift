import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum Theme {
    static let bg = Color(red: 0.05, green: 0.06, blue: 0.08)
    static let row = Color(white: 0.11)
    static let accent = Color(red: 0.30, green: 0.85, blue: 0.70)
}

// Copies a picked photo/video (APFS clone, fast) so it can be encrypted from disk.
struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedFile(url: try PickedFile.copy($0)) }
        FileRepresentation(importedContentType: .image) { PickedFile(url: try PickedFile.copy($0)) }
        FileRepresentation(importedContentType: .data) { PickedFile(url: try PickedFile.copy($0)) }
    }

    static func copy(_ r: ReceivedTransferredFile) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(r.file.lastPathComponent)
        try FileManager.default.copyItem(at: r.file, to: dest)
        return dest
    }
}

enum Share {
    static func present(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var vc = scene.keyWindow?.rootViewController else { return }
        while let p = vc.presentedViewController { vc = p }
        let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        a.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        if let pop = a.popoverPresentationController {      // required on iPad or it crashes
            pop.sourceView = vc.view
            pop.sourceRect = CGRect(x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        vc.present(a, animated: true)
    }
}

struct VaultRoot: View {
    var body: some View {
        NavigationStack {
            FolderView(folder: nil)
                .navigationDestination(for: UUID.self) { FolderView(folder: $0) }
        }
    }
}

struct RowLabel: View {
    @EnvironmentObject var store: VaultStore
    let node: Node

    var body: some View {
        HStack(spacing: 12) {
            if node.isMedia {
                ThumbCell(node: node)
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Image(systemName: node.isFolder ? "folder.fill" : "doc.fill")
                    .font(.title3)
                    .foregroundStyle(node.isFolder ? Theme.accent : .gray)
                    .frame(width: 46, height: 46)
                    .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 9))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        if node.isFolder {
            let n = store.nodes.filter { $0.parent == node.id }.count
            return n == 1 ? "1 item" : "\(n) items"
        }
        return ByteCountFormatter.string(fromByteCount: node.size, countStyle: .file)
    }
}

struct FolderView: View {
    @EnvironmentObject var store: VaultStore
    @EnvironmentObject var session: Session
    let folder: UUID?

    @State private var photoMode = false
    @State private var text = ""
    @State private var showNew = false
    @State private var renaming: Node?
    @State private var toDelete: Node?
    @State private var moving: Node?
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var opened: Opened?
    @State private var errorText: String?

    var body: some View {
        let items = store.children(of: folder)
        let media = items.filter(\.isMedia)
        ZStack {
            Theme.bg.ignoresSafeArea()
            if photoMode && !media.isEmpty {
                ScrollView {
                    GalleryView(items: media) { opened = Opened(id: $0) }
                        .padding(.horizontal, 2)
                }
            } else if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray").font(.system(size: 44))
                    Text("Empty")
                }
                .foregroundStyle(.secondary)
            } else {
                List {
                    ForEach(items) { n in row(n, media) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            if let b = store.busy {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView(value: store.progress)
                        Text(b).font(.footnote)
                    }
                    .padding(20)
                    .frame(width: 260)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .navigationTitle(store.name(of: folder))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if folder == nil {
                    Button { session.lock() } label: { Image(systemName: "lock.fill") }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !media.isEmpty {
                    Button(photoMode ? "Files" : "Photo mode") {
                        withAnimation { photoMode.toggle() }
                    }
                }
                Menu {
                    Button("New Folder", systemImage: "folder.badge.plus") { text = ""; showNew = true }
                    Button("Import from Photos", systemImage: "photo") { showPhotos = true }
                    Button("Import from Files", systemImage: "doc") { showFiles = true }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $picked,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            if !items.isEmpty { importPicked(items) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { importFiles(urls) }
        }
        .fullScreenCover(item: $opened) { o in
            MediaPager(items: store.children(of: folder).filter(\.isMedia), index: o.id)
                .environmentObject(store)
        }
        .sheet(item: $moving) { n in
            MoveSheet(node: n).environmentObject(store)
        }
        .alert("New folder", isPresented: $showNew) {
            TextField("Name", text: $text)
            Button("Create") {
                let t = text.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { store.addFolder(t, in: folder) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil },
                                              set: { if !$0 { renaming = nil } }),
               presenting: renaming) { n in
            TextField("Name", text: $text)
            Button("Save") { store.rename(n.id, to: text) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this item?",
                            isPresented: Binding(get: { toDelete != nil },
                                                 set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: toDelete) { n in
            Button("Delete \"\(n.name)\"", role: .destructive) { store.delete(n.id) }
        }
        .alert("Error", isPresented: Binding(get: { errorText != nil },
                                             set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    @ViewBuilder
    private func row(_ n: Node, _ media: [Node]) -> some View {
        Group {
            if n.isFolder {
                NavigationLink(value: n.id) { RowLabel(node: n) }
            } else if n.isMedia {
                Button {
                    opened = Opened(id: media.firstIndex(where: { $0.id == n.id }) ?? 0)
                } label: { RowLabel(node: n) }
                .buttonStyle(.plain)
            } else {
                RowLabel(node: n)
            }
        }
        .listRowBackground(Theme.row)
        .contextMenu {
            Button("Rename", systemImage: "pencil") { text = n.name; renaming = n }
            Button("Move", systemImage: "folder") { moving = n }
            if !n.isFolder {
                Button("Export", systemImage: "square.and.arrow.up") { export(n) }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { toDelete = n }
        }
        .swipeActions {
            Button(role: .destructive) { toDelete = n } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: actions
    private func importPicked(_ items: [PhotosPickerItem]) {
        let parent = folder
        Task { @MainActor in
            for (i, item) in items.enumerated() {
                store.busy = "Encrypting \(i + 1) of \(items.count)…"
                store.progress = 0
                do {
                    if let f = try await item.loadTransferable(type: PickedFile.self) {
                        defer { try? FileManager.default.removeItem(at: f.url.deletingLastPathComponent()) }
                        try await store.importFile(at: f.url, name: f.url.lastPathComponent, parent: parent)
                    }
                } catch { errorText = error.localizedDescription }
            }
            store.busy = nil
            picked = []
        }
    }

    private func importFiles(_ urls: [URL]) {
        let parent = folder
        Task { @MainActor in
            for (i, url) in urls.enumerated() {
                store.busy = "Encrypting \(i + 1) of \(urls.count)…"
                store.progress = 0
                let scoped = url.startAccessingSecurityScopedResource()
                do {
                    try await store.importFile(at: url, name: url.lastPathComponent, parent: parent)
                } catch { errorText = error.localizedDescription }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            store.busy = nil
        }
    }

    private func export(_ n: Node) {
        Task { @MainActor in
            store.busy = "Decrypting…"
            store.progress = 0
            do {
                let url = try await store.export(n)
                store.busy = nil
                Share.present(url)
            } catch {
                store.busy = nil
                errorText = error.localizedDescription
            }
        }
    }
}

struct MoveSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let node: Node

    var body: some View {
        NavigationStack {
            List {
                Button("Vault (top level)") { go(nil) }
                ForEach(store.nodes.filter { $0.isFolder && $0.id != node.id
                    && !store.isDescendant($0.id, of: node.id) }) { f in
                    Button(store.path(of: f.id)) { go(f.id) }
                }
            }
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
        }
    }

    private func go(_ id: UUID?) {
        store.move(node.id, to: id)
        dismiss()
    }
}
