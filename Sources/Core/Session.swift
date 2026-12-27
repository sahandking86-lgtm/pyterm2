import SwiftUI
import Combine
import CryptoKit

enum Stage { case setupKey, setupCalc, terminal, calculator, vault }

@MainActor
final class Session: ObservableObject {
    @Published var stage: Stage
    @Published var openError: String?
    let store = VaultStore()
    let net = NetGuard()
    private var config: VaultConfig?
    private var pass = ""
    private var tempPass = ""
    private var lockWhenIdle = false
    private var idleWatcher: AnyCancellable?

    init() {
        let cfg = Session.loadConfig()
        config = cfg
        stage = cfg == nil ? .setupKey : .terminal
        // if the app was sent to the background during a long import, lock as soon as it finishes
        idleWatcher = store.$busy.sink { [weak self] busy in
            guard busy == nil else { return }
            DispatchQueue.main.async { self?.lockIfDeferred() }
        }
    }

    func lockOrDefer() {
        if store.busy != nil { lockWhenIdle = true } else { lock() }
    }

    func cancelDeferredLock() { lockWhenIdle = false }

    private func lockIfDeferred() {
        if lockWhenIdle { lockWhenIdle = false; lock() }
    }

    /// Loads the config; if the main file is damaged, falls back to its safety copy.
    static func loadConfig() -> VaultConfig? {
        for url in [Paths.config, Paths.configBackup] {
            if let d = try? Data(contentsOf: url),
               let c = try? JSONDecoder().decode(VaultConfig.self, from: d) { return c }
        }
        return nil
    }

    static func writeConfig(_ cfg: VaultConfig) throws {
        let data = try JSONEncoder().encode(cfg)
        try data.write(to: Paths.config, options: [.atomic, .completeFileProtectionUnlessOpen])
        try? FileManager.default.removeItem(at: Paths.configBackup)
        try? FileManager.default.copyItem(at: Paths.config, to: Paths.configBackup)
    }

    /// passphrase + calculation -> master key. Handles both vault formats.
    nonisolated static func deriveMaster(cfg: VaultConfig, pass: String, expr: String) -> SymmetricKey? {
        let kek = KDF.vaultKey(passphrase: pass, expression: expr, salt: cfg.salt2)
        let master: SymmetricKey
        if let w = cfg.wrapped {                                   // v2: random master key, wrapped
            guard let wb = try? AES.GCM.SealedBox(combined: w),
                  let raw = try? AES.GCM.open(wb, using: kek) else { return nil }
            master = SymmetricKey(data: raw)
        } else {                                                    // v1: the derived key is the master key
            master = kek
        }
        guard let cb = try? AES.GCM.SealedBox(combined: cfg.check2),
              (try? AES.GCM.open(cb, using: master)) != nil else { return nil }
        return master
    }

    func lock() {
        store.lock()
        pass = ""
        tempPass = ""
        stage = config == nil ? .setupKey : .terminal
    }

    // MARK: backup / restore (encrypted copy of the vault)
    func backupVault(to dest: URL) async throws {
        try await Task.detached { try VaultBackup.backup(to: dest) }.value
    }

    func restoreVault(from src: URL) async throws {
        store.lock()
        try await Task.detached { try VaultBackup.restore(from: src) }.value
        config = Session.loadConfig()
        pass = ""
        tempPass = ""
        stage = config == nil ? .setupKey : .terminal
    }

    // MARK: first run
    func setPass(_ p: String) {
        tempPass = p
        stage = .setupCalc
    }

    func finishSetup(expression: String) async {
        let p = tempPass
        let s1 = KDF.randomSalt()
        let s2 = KDF.randomSalt()
        let cfg = await Task.detached { () -> VaultConfig in
            let master = SymmetricKey(size: .bits256)               // random key that encrypts all data
            let masterData = master.withUnsafeBytes { Data($0) }
            let c1 = KDF.pbkdf2(p, salt: s1)
            let kek = KDF.vaultKey(passphrase: p, expression: expression, salt: s2)
            let wrapped = try! AES.GCM.seal(masterData, using: kek).combined!
            let c2 = try! AES.GCM.seal(Data("vault-ok".utf8), using: master).combined!
            return VaultConfig(salt1: s1, salt2: s2, check1: c1, check2: c2, wrapped: wrapped)
        }.value
        try? Session.writeConfig(cfg)
        config = cfg
        tempPass = ""
        stage = .terminal
    }

    // MARK: layer 1 – terminal passphrase
    func verifyPass(_ input: String) async -> Bool {
        guard let cfg = config else { return false }
        let ok = await Task.detached { () -> Bool in
            KDF.pbkdf2(input, salt: cfg.salt1) == cfg.check1
        }.value
        if ok {
            pass = input
            stage = .calculator
        }
        return ok
    }

    // MARK: layer 2 – calculator code (+ network rule)
    func tryUnlock(expression: String) async {
        guard stage == .calculator, let cfg = config, !net.blocked else { return }
        let p = pass
        let key = await Task.detached { () -> SymmetricKey? in
            Session.deriveMaster(cfg: cfg, pass: p, expr: expression)
        }.value
        guard let key else { return }
        guard !net.blocked else { return }
        do {
            try store.open(key: key)
            stage = .vault
        } catch {
            store.lock()
            openError = "The vault index couldn't be read (it and its backup copy are both damaged). Your encrypted files are still on disk - do not delete the app."
        }
    }

    // MARK: change passphrase + secret calculation (data is NOT re-encrypted)
    func changeCredentials(newPass: String, newExpr: String) async throws {
        guard let master = store.key, let old = config else {
            throw VaultBackup.Failure(message: "The vault is locked.")
        }
        let s1 = KDF.randomSalt()
        let s2 = KDF.randomSalt()
        let new = try await Task.detached { () throws -> VaultConfig in
            let masterData = master.withUnsafeBytes { Data($0) }
            let kek = KDF.vaultKey(passphrase: newPass, expression: newExpr, salt: s2)
            let wrapped = try AES.GCM.seal(masterData, using: kek).combined!
            let cfg = VaultConfig(salt1: s1, salt2: s2, check1: KDF.pbkdf2(newPass, salt: s1),
                                  check2: old.check2, wrapped: wrapped)
            // prove the new codes really open the vault BEFORE committing anything
            guard Session.deriveMaster(cfg: cfg, pass: newPass, expr: newExpr) != nil else {
                throw VaultBackup.Failure(message: "Verification failed - nothing was changed.")
            }
            return cfg
        }.value
        try Session.writeConfig(new)
        config = new
    }
}
