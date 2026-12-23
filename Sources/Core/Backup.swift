import Foundation

/// The vault on disk is already ciphertext, so a backup is just a copy of it.
enum VaultBackup {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func visibleNames(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }
    }

    static func backup(to dest: URL) throws {
        let fm = FileManager.default
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        let target = dest.appendingPathComponent("PyTermVault-" + f.string(from: Date()), isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for name in try visibleNames(in: Paths.root) {
            try fm.copyItem(at: Paths.blob(name), to: target.appendingPathComponent(name))
        }
    }

    static func restore(from src: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.appendingPathComponent("c.dat").path) else {
            throw Failure(message: "That folder is not a PyTerm vault backup (c.dat is missing).")
        }
        let names = try visibleNames(in: src)
        var total: Int64 = 0
        for n in names {
            let a = try fm.attributesOfItem(atPath: src.appendingPathComponent(n).path)
            total += (a[.size] as? NSNumber)?.int64Value ?? 0
        }
        // the copy is staged next to the live vault, so both exist briefly
        try VaultStore.requireFreeSpace(total + 256 * 1024 * 1024, at: Paths.root)
        let staging = Paths.root.deletingLastPathComponent()
            .appendingPathComponent(".restore-tmp", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        // 1) copy first - if this fails the current vault is untouched
        for name in names {
            try fm.copyItem(at: src.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        }
        // 2) swap
        for name in try visibleNames(in: Paths.root) {
            try fm.removeItem(at: Paths.blob(name))
        }
        for name in names {
            try fm.moveItem(at: staging.appendingPathComponent(name), to: Paths.blob(name))
        }
        try? fm.removeItem(at: staging)
    }
}
