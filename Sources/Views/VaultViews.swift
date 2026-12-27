import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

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

extension Node {
    var symbol: String {
        guard let t = UTType(filenameExtension: ext) else { return "doc.fill" }
        if t.conforms(to: .pdf) { return "doc.richtext.fill" }
        if t.conforms(to: .audio) { return "waveform" }
        if t.conforms(to: .archive) { return "doc.zipper" }
        if t.conforms(to: .spreadsheet) { return "tablecells.fill" }
        if t.conforms(to: .text) { return "doc.text.fill" }
        return "doc.fill"
    }
}

enum PickMode { case files, folder, backupDest, restoreSrc }

struct VaultRoot: View {
    var body: some View {
        NavigationStack {
            FolderView(folder: nil)
                .navigationDestination(for: UUID.self) { id in
                    FolderView(folder: id)
                }
        }
    }
}

// MARK: - Small building blocks

struct HeroCard: View {
    @EnvironmentObject var store: VaultStore
    @AppStorage("lastBackup") private var lastBackup: Double = 0

    private var summary: String {
        let files = store.nodes.filter { !$0.isFolder }
        let bytes = files.reduce(Int64(0)) { $0 + $1.size }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return "\(files.count) files · \(size)"
    }

    private var hasFiles: Bool { store.nodes.contains { !$0.isFolder } }

    private var backupText: String {
        if lastBackup == 0 { return "No backup yet - tap ⋯ to make one" }
        let d = Date(timeIntervalSince1970: lastBackup)
        return "Last backup " + d.formatted(.relative(presentation: .named))
    }

    private var backupOld: Bool {
        lastBackup == 0 || Date().timeIntervalSince1970 - lastBackup > 30 * 86400
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.gradient).frame(width: 54, height: 54)
                Image(systemName: "lock.open.fill")
                    .font(.title3)
                    .foregroundStyle(.black.opacity(0.75))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Vault unlocked").font(.headline)
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
                if hasFiles {
                    Text(backupText)
                        .font(.caption)
                        .foregroundStyle(backupOld ? Color.orange : Color.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "checkmark.shield.fill")
                .font(.title2)
                .foregroundStyle(Theme.accent.opacity(0.8))
        }
        .padding(16)
        .card(radius: 24)
    }
}

/// Shown when you press and hold a folder.
struct FolderInfoPreview: View {
    @EnvironmentObject var store: VaultStore
    let node: Node

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
    }

    var body: some View {
        let s = store.stats(of: node.id)
        let size = ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file)
        let added = node.created.formatted(date: .abbreviated, time: .omitted)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.tile(for: node.id))
                        .frame(width: 46, height: 46)
                    Image(systemName: "folder.fill").foregroundStyle(.white)
                }
                Text(node.name).font(.headline).lineLimit(2)
            }
            Divider()
            line("Files", "\(s.files)")
            line("Subfolders", "\(s.folders)")
            line("Total size", size)
            line("Added", added)
        }
        .padding(20)
        .frame(width: 300)
        .background(Color(red: 0.08, green: 0.09, blue: 0.14))
        .environment(\.colorScheme, .dark)
    }
}

struct FolderTile: View {
    @EnvironmentObject var store: VaultStore
    let node: Node

    private var countText: String {
        let n = store.nodes.filter { $0.parent == node.id }.count
        return n == 1 ? "1 item" : "\(n) items"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.tile(for: node.id))
                    .frame(width: 46, height: 46)
                Image(systemName: "folder.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(countText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card(radius: 20)
    }
}

struct RowLabel: View {
    let node: Node

    private var subtitle: String {
        let size = ByteCountFormatter.string(fromByteCount: node.size, countStyle: .file)
        switch node.kind {
        case .image: return "Photo · \(size)"
        case .video: return "Video · \(size)"
        default:
            let e = node.ext.isEmpty ? "File" : node.ext.uppercased()
            return "\(e) · \(size)"
        }
    }

    @ViewBuilder
    private var leading: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if node.isMedia {
            ThumbCell(node: node)
                .frame(width: 56, height: 56)
                .clipShape(shape)
        } else {
            Image(systemName: node.symbol)
                .font(.title3)
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 56, height: 56)
                .background(Color.white.opacity(0.08), in: shape)
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            leading
            VStack(alignment: .leading, spacing: 3) {
                Text(node.name).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

struct ModePill: View {
    @Binding var photoMode: Bool

    var body: some View {
        HStack(spacing: 4) {
            segment("Files", "folder.fill", !photoMode, false)
            segment("Photo mode", "photo.on.rectangle.angled", photoMode, true)
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
    }

    private func segment(_ title: String, _ icon: String, _ on: Bool, _ target: Bool) -> some View {
        Button {
            withAnimation(.snappy) { photoMode = target }
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .foregroundStyle(on ? Color.black.opacity(0.85) : Color.white.opacity(0.75))
                .background(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Folder screen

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
    @State private var opened: Opened?
    @State private var errorText: String?
    @State private var notice: String?
    @State private var preview: PreviewItem?
    @State private var restoreCandidate: URL?
    @State private var health: HealthReport?
    @State private var showChange = false
    @State private var lockAfterNotice = false

    private let folderCols = [GridItem(.adaptive(minimum: 170), spacing: 12)]
    private let fileCols = [GridItem(.adaptive(minimum: 340), spacing: 10)]

    private var items: [Node] { store.children(of: folder) }
    private var media: [Node] { items.filter { $0.isMedia } }
    private var folders: [Node] { items.filter { $0.isFolder } }
    private var files: [Node] { items.filter { !$0.isFolder } }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
    private var deleteBinding: Binding<Bool> {
        Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })
    }
    private var noticeBinding: Binding<Bool> {
        Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })
    }
    private var healthBinding: Binding<Bool> {
        Binding(get: { health != nil }, set: { if !$0 { health = nil } })
    }
    private var restoreBinding: Binding<Bool> {
        Binding(get: { restoreCandidate != nil }, set: { if !$0 { restoreCandidate = nil } })
    }
    private var errorBinding: Binding<Bool> {
        Binding(get: { errorText != nil || store.problem != nil },
                set: { if !$0 { errorText = nil; store.problem = nil } })
    }

    // MARK: sections
    private func sectionTitle(_ t: String) -> some View {
        Text(t)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.leading, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.card).frame(width: 96, height: 96)
                Image(systemName: "lock.shield")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.gradient)
            }
            Text("Nothing here yet").font(.headline)
            Text("Tap + to add a folder or import photos, videos and files.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    @ViewBuilder
    private var foldersSection: some View {
        if !folders.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("Folders")
                LazyVGrid(columns: folderCols, spacing: 12) {
                    ForEach(folders) { n in
                        folderCell(n)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var filesSection: some View {
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("Files")
                LazyVGrid(columns: fileCols, spacing: 10) {
                    ForEach(files) { n in
                        fileRow(n)
                    }
                }
            }
        }
    }

    private func folderCell(_ n: Node) -> some View {
        ZStack(alignment: .topTrailing) {
            NavigationLink(value: n.id) { FolderTile(node: n) }
                .buttonStyle(.plain)
            nodeMenu(n)
        }
        .contextMenu {
            nodeActions(n)
        } preview: {
            FolderInfoPreview(node: n).environmentObject(store)
        }
    }

    private func infoLine(_ n: Node) -> String {
        if n.isFolder {
            let st = store.stats(of: n.id)
            let size = ByteCountFormatter.string(fromByteCount: st.bytes, countStyle: .file)
            return "\(st.files) files · \(size)"
        }
        let size = ByteCountFormatter.string(fromByteCount: n.size, countStyle: .file)
        return size + " · " + n.created.formatted(date: .abbreviated, time: .omitted)
    }

    private func fileRow(_ n: Node) -> some View {
        HStack(spacing: 0) {
            Button {
                openFile(n)
            } label: {
                RowLabel(node: n)
            }
            .buttonStyle(.plain)
            nodeMenu(n)
        }
        .padding(.trailing, 4)
        .card(radius: 18)
        .contextMenu { nodeActions(n) }
    }

    @ViewBuilder
    private func nodeActions(_ n: Node) -> some View {
        Button(infoLine(n), systemImage: "info.circle") {}
            .disabled(true)
        Button("Rename", systemImage: "pencil") { text = n.name; renaming = n }
        Button("Move", systemImage: "folder") { moving = n }
        if !n.isFolder {
            Button("Export", systemImage: "square.and.arrow.up") { export(n) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { toDelete = n }
    }

    private func nodeMenu(_ n: Node) -> some View {
        Menu {
            nodeActions(n)
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 42, height: 42)
                .contentShape(Rectangle())
        }
    }

    // MARK: main content
    private var scrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if folder == nil { HeroCard() }
                if !media.isEmpty {
                    ModePill(photoMode: $photoMode).frame(maxWidth: .infinity)
                }
                if items.isEmpty {
                    emptyState
                } else if photoMode && !media.isEmpty {
                    GalleryView(items: media) { idx in opened = Opened(id: idx) }
                } else {
                    foldersSection
                    filesSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
    }

    @ViewBuilder
    private var busyOverlay: some View {
        if let b = store.busy {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView(value: store.progress).tint(Theme.accent)
                    Text(b).font(.subheadline.weight(.medium))
                    Text("\(Int(store.progress * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(22)
                .frame(width: 280)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    private var fab: some View {
        Menu {
            Button("New Folder", systemImage: "folder.badge.plus") { text = ""; showNew = true }
            Button("Import from Photos", systemImage: "photo") { openPhotos() }
            Button("Import Files", systemImage: "doc") { openPicker(.files) }
            Button("Import Folder", systemImage: "folder.badge.gearshape") { openPicker(.folder) }
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.bold))
                .foregroundStyle(.black.opacity(0.8))
                .frame(width: 62, height: 62)
                .background(Theme.gradient, in: Circle())
                .shadow(color: Theme.accent.opacity(0.45), radius: 14, y: 6)
        }
        .padding(22)
    }

    private var content: some View {
        ZStack {
            AppBackground()
            scrollContent
            busyOverlay
        }
        .overlay(alignment: .bottomTrailing) { fab }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if folder == nil {
                Button { session.lock() } label: {
                    Image(systemName: "lock.fill")
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if folder == nil { vaultMenu }
        }
    }

    private var vaultMenu: some View {
        Menu {
            Button("Back up encrypted vault…", systemImage: "externaldrive.badge.plus") {
                openPicker(.backupDest)
            }
            Button("Restore from backup…", systemImage: "arrow.counterclockwise") {
                openPicker(.restoreSrc)
            }
            Button("Check vault health", systemImage: "checkmark.shield") {
                health = store.healthCheck()
            }
            Button("Change passphrase & code…", systemImage: "key") {
                later { showChange = true }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    // MARK: modifier stages (kept small so the compiler can type-check them)
    private var stage1: some View {
        content
            .navigationTitle(store.name(of: folder))
            .navigationBarTitleDisplayMode(.large)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { toolbarItems }
    }

    private var stage2: some View {
        stage1
    }

    private var stage3: some View {
        stage2
            .fullScreenCover(item: $opened) { o in
                MediaPager(items: media, index: o.id).environmentObject(store)
            }
            .sheet(item: $moving) { n in
                MoveSheet(node: n).environmentObject(store)
            }
            .fullScreenCover(item: $preview) { p in
                FilePreview(item: p)
            }
    }

    private var stage4: some View {
        stage3
            .alert("New folder", isPresented: $showNew) {
                TextField("Name", text: $text)
                Button("Create") {
                    let t = text.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { store.addFolder(t, in: folder) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename", isPresented: renameBinding, presenting: renaming) { n in
                TextField("Name", text: $text)
                Button("Save") { store.rename(n.id, to: text) }
                Button("Cancel", role: .cancel) {}
            }
    }

    private var stage5: some View {
        stage4
            .confirmationDialog("Replace this vault with the backup?", isPresented: restoreBinding,
                                titleVisibility: .visible, presenting: restoreCandidate) { url in
                Button("Restore backup (replaces current vault)", role: .destructive) { runRestore(url) }
            }
            .alert("Done", isPresented: noticeBinding) {
                Button("OK", role: .cancel) {
                    if lockAfterNotice { lockAfterNotice = false; session.lock() }
                }
            } message: {
                Text(notice ?? "")
            }
    }

    private var stage6: some View {
        stage5
            .sheet(isPresented: $showChange) {
                ChangeCodesSheet(onDone: { codesChanged() }).environmentObject(session)
            }
            .alert("Vault check", isPresented: healthBinding, presenting: health) { r in
                if !r.missing.isEmpty {
                    Button("Remove \(r.missing.count) broken entries", role: .destructive) {
                        store.removeEntries(r.missing)
                    }
                }
                Button("OK", role: .cancel) {}
            } message: { r in
                Text(healthSummary(r))
            }
    }

    var body: some View {
        stage6
            .confirmationDialog("Delete this item?", isPresented: deleteBinding,
                                titleVisibility: .visible, presenting: toDelete) { n in
                Button("Delete \"\(n.name)\"", role: .destructive) { store.delete(n.id) }
            }
            .alert("Error", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? store.problem ?? "")
            }
    }

    // MARK: actions
    private func healthSummary(_ r: HealthReport) -> String {
        var parts = ["Checked \(r.files) files."]
        if r.missing.isEmpty && r.damaged.isEmpty { parts.append("Everything looks healthy.") }
        if !r.missing.isEmpty { parts.append("\(r.missing.count) entries have no data left and can't be recovered.") }
        if !r.damaged.isEmpty {
            let names = r.damaged.prefix(3).map { $0.name }.joined(separator: ", ")
            parts.append("\(r.damaged.count) files have an unexpected size (\(names)). Restore them from a backup if they won't open.")
        }
        return parts.joined(separator: " ")
    }

    private func codesChanged() {
        later {
            notice = "Passphrase and secret calculation changed. The vault will lock now - unlock with the new ones. Older backups still open with the OLD ones."
            lockAfterNotice = true
        }
    }

    private func openFile(_ n: Node) {
        if n.isMedia {
            opened = Opened(id: media.firstIndex(where: { $0.id == n.id }) ?? 0)
            return
        }
        Task { @MainActor in
            store.busy = "Decrypting…"
            store.progress = 0
            do {
                let url = try await store.export(n)
                store.busy = nil
                preview = PreviewItem(url: url)
            } catch {
                store.busy = nil
                errorText = error.localizedDescription
            }
        }
    }

    /// Small delay so the menu has fully closed before a system picker appears
    /// (presenting while a menu is still closing is what made "Open" do nothing on iPad).
    private func later(_ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func openPicker(_ mode: PickMode) {
        let types: [UTType] = (mode == .files) ? [UTType.item] : [UTType.folder]
        let multiple = (mode == .files || mode == .folder)
        later {
            DocPicker.shared.present(types: types, multiple: multiple) { urls in
                handlePicked(mode, urls)
            }
        }
    }

    private func openPhotos() {
        later {
            PhotoPicker.shared.present { results in
                importPicked(results)
            }
        }
    }

    private func handlePicked(_ mode: PickMode, _ urls: [URL]) {
        guard let first = urls.first else { return }
        switch mode {
        case .files: importFiles(urls)
        case .folder: importFolders(urls)
        case .backupDest: runBackup(first)
        case .restoreSrc:
            _ = first.startAccessingSecurityScopedResource()
            restoreCandidate = first
        }
    }

    private func importFolders(_ urls: [URL]) {
        let parent = folder
        Task { @MainActor in
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                store.busy = "Encrypting folder…"
                store.progress = 0
                do {
                    try await store.importFolder(at: url, parent: parent)
                } catch { errorText = error.localizedDescription }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            store.busy = nil
        }
    }

    private func runBackup(_ url: URL) {
        Task { @MainActor in
            let scoped = url.startAccessingSecurityScopedResource()
            store.busy = "Backing up encrypted vault…"
            store.progress = 0
            do {
                try await session.backupVault(to: url)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastBackup")
                notice = "Encrypted backup saved. Keep it somewhere safe - it opens only with your old passphrase and calculation."
            } catch { errorText = error.localizedDescription }
            store.busy = nil
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
    }

    private func runRestore(_ url: URL) {
        Task { @MainActor in
            store.busy = "Restoring…"
            store.progress = 0
            do {
                try await session.restoreVault(from: url)
            } catch { errorText = error.localizedDescription }
            store.busy = nil
            url.stopAccessingSecurityScopedResource()
        }
    }

    private func importPicked(_ results: [PHPickerResult]) {
        let parent = folder
        Task { @MainActor in
            for (i, r) in results.enumerated() {
                store.busy = "Encrypting \(i + 1) of \(results.count)…"
                store.progress = 0
                do {
                    let url = try await PhotoPicker.load(r)
                    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                    try await store.importFile(at: url, name: url.lastPathComponent, parent: parent)
                } catch { errorText = error.localizedDescription }
            }
            store.busy = nil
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

    private var targets: [Node] {
        store.nodes.filter { f in
            f.isFolder && f.id != node.id && !store.isDescendant(f.id, of: node.id)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Button("Vault (top level)") { go(nil) }
                    .listRowBackground(Theme.card)
                ForEach(targets) { f in
                    Button(store.path(of: f.id)) { go(f.id) }
                        .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func go(_ id: UUID?) {
        store.move(node.id, to: id)
        dismiss()
    }
}
