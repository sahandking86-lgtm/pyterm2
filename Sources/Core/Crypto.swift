import Foundation
import CryptoKit
import CommonCrypto

struct VaultConfig: Codable {
    var salt1: Data
    var salt2: Data
    var check1: Data
    var check2: Data
    /// v2 vaults: random master key wrapped by the passphrase+calculation key (lets you change them later).
    /// nil = original format, where the derived key IS the master key.
    var wrapped: Data? = nil
}

enum Paths {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent(".sys", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()
    static var config: URL { root.appendingPathComponent("c.dat") }
    static var index: URL { root.appendingPathComponent("i.dat") }
    static var indexBackup: URL { root.appendingPathComponent("i.bak") }
    static var configBackup: URL { root.appendingPathComponent("c.bak") }
    static func blob(_ name: String) -> URL { root.appendingPathComponent(name) }
}

enum KDF {
    static let rounds: UInt32 = 600_000

    static func pbkdf2(_ password: String, salt: Data) -> Data {
        let pw = password.precomposedStringWithCanonicalMapping
        let len = 32
        var derived = [UInt8](repeating: 0, count: len)
        let saltBytes = [UInt8](salt)
        _ = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.utf8.count,
            saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            rounds, &derived, len)
        return Data(derived)
    }

    static func randomSalt() -> Data {
        Data((0..<16).map { _ in UInt8.random(in: 0...255) })
    }

    /// Vault key needs BOTH the passphrase and the secret calculation.
    static func vaultKey(passphrase: String, expression: String, salt: Data) -> SymmetricKey {
        SymmetricKey(data: pbkdf2(passphrase + "\u{1F}" + expression, salt: salt))
    }
}

/// Chunked AES-256-GCM. Every 1 MB chunk is sealed on its own (nonce+ciphertext+tag),
/// so 5 GB videos stream with tiny memory and support random access.
enum Chunked {
    static let size = 1 << 20
    static let overhead = 28

    static func aad(_ id: UUID, _ index: UInt64) -> Data {
        var d = Data(id.uuidString.utf8)
        var be = index.bigEndian
        withUnsafeBytes(of: &be) { d.append(contentsOf: $0) }
        return d
    }

    static func plainSize(encrypted enc: Int64) -> Int64 {
        let full = Int64(size + overhead)
        let n = enc / full
        let rem = enc % full
        return n * Int64(size) + (rem > 0 ? max(0, rem - Int64(overhead)) : 0)
    }

    static func encrypt(from src: URL, to dst: URL, id: UUID, key: SymmetricKey,
                        progress: ((Int64) -> Void)? = nil) throws -> Int64 {
        let input = try FileHandle(forReadingFrom: src)
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let output = try FileHandle(forWritingTo: dst)
        defer { try? input.close(); try? output.close() }
        var index: UInt64 = 0
        var total: Int64 = 0
        var finished = false
        while !finished {
            try autoreleasepool {
                let chunk = try input.read(upToCount: size) ?? Data()
                if chunk.isEmpty { finished = true; return }
                let box = try AES.GCM.seal(chunk, using: key, authenticating: aad(id, index))
                try output.write(contentsOf: box.combined!)
                index += 1
                total += Int64(chunk.count)
                if index % 8 == 0 { progress?(total) }
            }
        }
        progress?(total)
        return total
    }

    static func encrypt(data: Data, to dst: URL, id: UUID, key: SymmetricKey) throws {
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let output = try FileHandle(forWritingTo: dst)
        defer { try? output.close() }
        var index: UInt64 = 0
        var offset = 0
        while offset < data.count {
            let end = min(offset + size, data.count)
            let box = try AES.GCM.seal(data[offset..<end], using: key, authenticating: aad(id, index))
            try output.write(contentsOf: box.combined!)
            offset = end
            index += 1
        }
    }
}

/// Random-access decrypting reader. Use from ONE thread/queue at a time.
final class BlobReader {
    let id: UUID
    let key: SymmetricKey
    let plainSize: Int64
    private let handle: FileHandle

    init(url: URL, id: UUID, key: SymmetricKey, plainSize: Int64? = nil) throws {
        self.id = id
        self.key = key
        if let plainSize {
            self.plainSize = plainSize
        } else {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let enc = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            self.plainSize = Chunked.plainSize(encrypted: enc)
        }
        self.handle = try FileHandle(forReadingFrom: url)
    }

    deinit { try? handle.close() }

    func read(offset: Int64, length: Int) throws -> Data {
        guard offset < plainSize, length > 0 else { return Data() }
        let end = min(plainSize, offset + Int64(length))
        let cs = Int64(Chunked.size)
        let ov = Int64(Chunked.overhead)
        var out = Data()
        var idx = offset / cs
        let last = (end - 1) / cs
        while idx <= last {
            let chunkStart = idx * cs
            let plainLen = min(cs, plainSize - chunkStart)
            try handle.seek(toOffset: UInt64(idx * (cs + ov)))
            let want = Int(plainLen + ov)
            guard let enc = try handle.read(upToCount: want), enc.count == want else {
                throw CryptoKitError.incorrectParameterSize
            }
            let box = try AES.GCM.SealedBox(combined: enc)
            let plain = try AES.GCM.open(box, using: key, authenticating: Chunked.aad(id, UInt64(idx)))
            let from = Int(max(offset, chunkStart) - chunkStart)
            let to = Int(min(end, chunkStart + plainLen) - chunkStart)
            out.append(plain[from..<to])
            idx += 1
        }
        return out
    }
}
