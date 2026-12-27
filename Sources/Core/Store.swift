import SwiftUI
import CryptoKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum Kind: String, Codable { case folder, image, video, other }

struct Node: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var parent: UUID?
    var kind: Kind
    var size: Int64 = 0
    var ext: String = ""
    var created: Date = Date()
    var thumb: UUID? = nil
    var isFolder: Bool { kind == .folder }
    var isMedia: Bool { kind == .image || kind == .video }

    enum CodingKeys: String, CodingKey { case id, name, parent, kind, size, ext, created, thumb }

    init(id: UUID, name: String, parent: UUID?, kind: Kind,
         size: Int64 = 0, ext: String = "", created: Date = Date(), thumb: UUID? = nil) {
        self.id = id; self.name = name; self.parent = parent; self.kind = kind
        self.size = size; self.ext = ext; self.created = created; self.thumb = thumb
    }

    // Tolerant decoding: a future version that adds or changes fields can never make an old index unreadable.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        parent = try c.decodeIfPresent(UUID.self, forKey: .parent)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .other
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        ext = try c.decodeIfPresent(String.self, forKey: .ext) ?? ""
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        thumb = try c.decodeIfPresent(UUID.self, forKey: .thumb)
    }
}

struct IndexFile: Codable {
    var version: Int
    var nodes: [Node]
}

struct FolderStats {
    var files = 0
    var folders = 0
    var bytes: Int64 = 0
}

struct HealthReport {
    var files = 0
    var missing: [Node] = []
    var damaged: [Node] = []
}

@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var nodes: [Node] = [] {
        didSet { indexDirty = true }
    }
    @Published var busy: String? {
        didSet { UIApplication.shared.isIdleTimerDisabled = (busy != nil) }   // no screen auto-lock mid-import
    }
    @Published var progress: Double = 0
    private(set) var key: SymmetricKey?
    private let thumbCache = NSCache<NSString, UIImage>()
    @Published var problem: String?
    private var byParent: [UUID?: [Node]] = [:]
    private var indexDirty = true
    private var suspendCount = 0
    private var dirty = false

    init() {
        thumbCache.countLimit = 800
    }

    // MARK: open / lock
    func open(key: SymmetricKey) throws {
        self.key = key
        let fm = FileManager.default
        var recovered = false
        if fm.fileExists(atPath: Paths.index.path) || fm.fileExists(atPath: Paths.indexBackup.path) {
            do {
                nodes = try Self.readIndex(Paths.index, key)
            } catch {
                nodes = try Self.readIndex(Paths.indexBackup, key)     // throws if the backup is bad too
                recovered = true
            }
        } else {
            nodes = []
        }
        if recovered {
            problem = "The vault index was damaged and was restored from its backup copy. The newest changes may be missing - run \"Check vault health\"."
            save(force: true)
        } else {
            sweepOrphans()
        }
    }

    nonisolated static func readIndex(_ url: URL, _ key: SymmetricKey) throws -> [Node] {
        let blob = try Data(contentsOf: url)
        let box = try AES.GCM.SealedBox(combined: blob)
        let json = try AES.GCM.open(box, using: key)
        if let f = try? JSONDecoder().decode(IndexFile.self, from: json) { return f.nodes }
        return try JSONDecoder().decode([Node].self, from: json)         // original (v1) index format
    }

    func lock() {
        if key != nil && dirty { save(force: true) }                     // flush batched changes
        key = nil
        nodes = []
        busy = nil
        problem = nil
        thumbCache.removeAllObjects()
    }

    @discardableResult
    private func save(force: Bool = false) -> Bool {
        guard let key else { return false }
        if suspendCount > 0 && !force { dirty = true; return true }
        do {
            let json = try JSONEncoder().encode(IndexFile(version: 1, nodes: nodes))
            let sealed = try AES.GCM.seal(json, using: key).combined!
            let fm = FileManager.default
            if fm.fileExists(atPath: Paths.index.path) {                  // keep the previous index as a safety copy
                try? fm.removeItem(at: Paths.indexBackup)
                try? fm.copyItem(at: Paths.index, to: Paths.indexBackup)
            }
            try sealed.write(to: Paths.index, options: [.atomic, .completeFileProtectionUnlessOpen])
            dirty = false
            return true
        } catch {
            dirty = true
            problem = "Couldn't save the vault index - is the disk full? Free some space and try again."
            return false
        }
    }

    private func resumeSaves() {
        suspendCount = max(0, suspendCount - 1)
        if suspendCount == 0 && dirty { save() }
    }

    private func sweepOrphans() {
        var keep: Set<String> = ["c.dat", "c.bak", "i.dat", "i.bak"]
        for n in nodes {
            keep.insert(n.id.uuidString)
            if let t = n.thumb { keep.insert(t.uuidString) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Paths.root.path)) ?? []
        for f in files where !keep.contains(f) && !f.hasPrefix(".") {
            try? FileManager.default.removeItem(at: Paths.blob(f))
        }
    }

    // MARK: queries
    func children(of parent: UUID?) -> [Node] {
        if indexDirty { rebuildIndex() }
        return byParent[parent] ?? []
    }

    private func rebuildIndex() {
        var d: [UUID?: [Node]] = [:]
        for n in nodes { d[n.parent, default: []].append(n) }
        byParent = d.mapValues { list in list.sorted(by: Self.order) }
        indexDirty = false
    }

    private nonisolated static func order(_ a: Node, _ b: Node) -> Bool {
        let ka = (a.isFolder ? 0 : 1, a.name.lowercased())
        let kb = (b.isFolder ? 0 : 1, b.name.lowercased())
        return ka < kb
    }

    /// File count, subfolder count and total size of everything inside a folder.
    func stats(of id: UUID) -> FolderStats {
        var s = FolderStats()
        var stack: [UUID] = [id]
        while let cur = stack.popLast() {
            for n in children(of: cur) {
                if n.isFolder {
                    s.folders += 1
                    stack.append(n.id)
                } else {
                    s.files += 1
                    s.bytes += n.size
                }
            }
        }
        return s
    }

    /// Cheap integrity check (no decryption): every file must still exist with a consistent size.
    func healthCheck() -> HealthReport {
        var r = HealthReport()
        let fm = FileManager.default
        for n in nodes where !n.isFolder {
            r.files += 1
            guard let attrs = try? fm.attributesOfItem(atPath: Paths.blob(n.id.uuidString).path) else {
                r.missing.append(n)
                continue
            }
            let enc = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if Chunked.plainSize(encrypted: enc) != n.size { r.damaged.append(n) }
        }
        return r
    }

    func removeEntries(_ list: [Node]) {
        let ids = Set(list.map { $0.id })
        for n in list {
            try? FileManager.default.removeItem(at: Paths.blob(n.id.uuidString))
            if let t = n.thumb { try? FileManager.default.removeItem(at: Paths.blob(t.uuidString)) }
        }
        nodes.removeAll { ids.contains($0.id) }
        save()
    }

    func name(of id: UUID?) -> String {
        guard let id else { return "Vault" }
        return nodes.first { $0.id == id }?.name ?? "Vault"
    }

    func path(of id: UUID?) -> String {
        var parts: [String] = []
        var cur = id
        while let c = cur, let n = nodes.first(where: { $0.id == c }) {
            parts.insert(n.name, at: 0)
            cur = n.parent
        }
        return (["Vault"] + parts).joined(separator: " / ")
    }

    func isDescendant(_ id: UUID, of ancestor: UUID) -> Bool {
        var cur = nodes.first { $0.id == id }?.parent
        while let c = cur {
            if c == ancestor { return true }
            cur = nodes.first { $0.id == c }?.parent
        }
        return false
    }

    // MARK: edits
    func addFolder(_ name: String, in parent: UUID?) {
        nodes.append(Node(id: UUID(), name: name, parent: parent, kind: .folder))
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let t = name.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[i].name = t
        save()
    }

    func move(_ id: UUID, to parent: UUID?) {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[i].parent = parent
        save()
    }

    func delete(_ id: UUID) {
        var ids: Set<UUID> = [id]
        var changed = true
        while changed {
            changed = false
            for n in nodes where !ids.contains(n.id) {
                if let p = n.parent, ids.contains(p) { ids.insert(n.id); changed = true }
            }
        }
        for n in nodes where ids.contains(n.id) {
            try? FileManager.default.removeItem(at: Paths.blob(n.id.uuidString))
            if let t = n.thumb { try? FileManager.default.removeItem(at: Paths.blob(t.uuidString)) }
        }
        nodes.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: import (streams, never loads the whole file)
    func importFile(at src: URL, name: String, parent: UUID?) async throws {
        guard let key else { return }
        let ext = (name as NSString).pathExtension.lowercased()
        let kind = Self.kind(forExt: ext)
        let id = UUID()
        let dst = Paths.blob(id.uuidString)
        let total = Double((try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 1)
        try Self.requireFreeSpace(Int64(total) + 256 * 1024 * 1024, at: Paths.root)
        // ask iOS for extra time if the user switches app mid-import
        let bg = UIApplication.shared.beginBackgroundTask(withName: "vault-import", expirationHandler: nil)
        defer { UIApplication.shared.endBackgroundTask(bg) }
        progress = 0

        let size: Int64
        do {
            size = try await Task.detached { () throws -> Int64 in
                try Chunked.encrypt(from: src, to: dst, id: id, key: key) { [weak self] done in
                    Task { @MainActor in self?.progress = min(1, Double(done) / max(total, 1)) }
                }
            }.value
        } catch {
            try? FileManager.default.removeItem(at: dst)
            throw error
        }

        var thumbID: UUID?
        if kind != .other, let data = await Self.makeThumb(url: src, kind: kind) {
            let t = UUID()
            if (try? Chunked.encrypt(data: data, to: Paths.blob(t.uuidString), id: t, key: key)) != nil {
                thumbID = t
            }
        }

        guard self.key != nil else {            // vault was locked meanwhile
            try? FileManager.default.removeItem(at: dst)
            if let t = thumbID { try? FileManager.default.removeItem(at: Paths.blob(t.uuidString)) }
            return
        }
        nodes.append(Node(id: id, name: name, parent: parent, kind: kind,
                          size: size, ext: ext, created: Date(), thumb: thumbID))
        if !save() {
            nodes.removeAll { $0.id == id }
            try? FileManager.default.removeItem(at: dst)
            if let t = thumbID { try? FileManager.default.removeItem(at: Paths.blob(t.uuidString)) }
            problem = nil
            throw VaultBackup.Failure(message: "Couldn't save the vault index - is the disk full?")
        }
    }

    nonisolated static func requireFreeSpace(_ needed: Int64, at url: URL) throws {
        let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? nil
        if let free, free < needed {
            let f = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            let n = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
            throw VaultBackup.Failure(message: "Not enough free space: \(n) needed, only \(f) available.")
        }
    }

    /// Imports a whole folder (recursively), keeping its structure.
    func importFolder(at url: URL, parent: UUID?) async throws {
        guard key != nil else { return }
        suspendCount += 1
        defer { resumeSaves() }
        let folderID = UUID()
        nodes.append(Node(id: folderID, name: url.lastPathComponent, parent: parent, kind: .folder))
        let kids = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        var sinceFlush = 0
        for k in kids {
            let isDir = (try? k.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try await importFolder(at: k, parent: folderID)
            } else {
                busy = "Encrypting \(k.lastPathComponent)…"
                try await importFile(at: k, name: k.lastPathComponent, parent: folderID)
                sinceFlush += 1
                if sinceFlush >= 25 { sinceFlush = 0; save(force: true) }
            }
        }
    }

    nonisolated static func kind(forExt ext: String) -> Kind {
        guard let t = UTType(filenameExtension: ext) else { return .other }
        if t.conforms(to: .image) { return .image }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return .video }
        return .other
    }

    nonisolated static func makeThumb(url: URL, kind: Kind) async -> Data? {
        if kind == .image {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg).jpegData(compressionQuality: 0.7)
        } else {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            guard let cg = (try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)))?.image
            else { return nil }
            return UIImage(cgImage: cg).jpegData(compressionQuality: 0.7)
        }
    }

    // MARK: reading
    func thumbnail(for node: Node) async -> UIImage? {
        guard let key, let t = node.thumb else { return nil }
        let ck = t.uuidString as NSString
        if let c = thumbCache.object(forKey: ck) { return c }
        let data = await Task.detached { () -> Data? in
            guard let r = try? BlobReader(url: Paths.blob(t.uuidString), id: t, key: key) else { return nil }
            return try? r.read(offset: 0, length: Int(r.plainSize))
        }.value
        guard let data, let img = UIImage(data: data) else { return nil }
        thumbCache.setObject(img, forKey: ck)
        return img
    }

    func fullImage(_ node: Node) async -> UIImage? {
        guard let key else { return nil }
        return await Task.detached { () -> UIImage? in
            guard let r = try? BlobReader(url: Paths.blob(node.id.uuidString), id: node.id,
                                          key: key, plainSize: node.size),
                  let d = try? r.read(offset: 0, length: Int(node.size)) else { return nil }
            return UIImage(data: d)
        }.value
    }

    func videoSource(_ node: Node) -> VideoSource? {
        guard let key else { return nil }
        return VideoSource(node: node, key: key)
    }

    /// Decrypts to a temp file for the share sheet (Save to Photos / Files).
    func export(_ node: Node) async throws -> URL {
        guard let key else { throw CocoaError(.fileReadNoPermission) }
        try Self.requireFreeSpace(node.size + 256 * 1024 * 1024, at: FileManager.default.temporaryDirectory)
        let totalBytes = Double(max(node.size, 1))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("x-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(node.name)
        try await Task.detached { [weak self] () throws -> Void in
            let r = try BlobReader(url: Paths.blob(node.id.uuidString), id: node.id,
                                   key: key, plainSize: node.size)
            FileManager.default.createFile(atPath: dest.path, contents: nil)
            let h = try FileHandle(forWritingTo: dest)
            defer { try? h.close() }
            var off: Int64 = 0
            while off < node.size {
                try autoreleasepool {
                    let d = try r.read(offset: off, length: Chunked.size * 4)
                    try h.write(contentsOf: d)
                    off += Int64(d.count)
                }
                let done = off
                Task { @MainActor in self?.progress = min(1, Double(done) / totalBytes) }
            }
        }.value
        return dest
    }
}
