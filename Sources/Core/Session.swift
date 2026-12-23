import SwiftUI
import Combine
import CryptoKit

enum Stage { case setupKey, setupCalc, terminal, calculator, vault }

@MainActor
final class Session: ObservableObject {
    @Published var stage: Stage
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

    static func loadConfig() -> VaultConfig? {
        guard let d = try? Data(contentsOf: Paths.config) else { return nil }
        return try? JSONDecoder().decode(VaultConfig.self, from: d)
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
            let c1 = KDF.pbkdf2(p, salt: s1)
            let key = KDF.vaultKey(passphrase: p, expression: expression, salt: s2)
            let c2 = try! AES.GCM.seal(Data("vault-ok".utf8), using: key).combined!
            return VaultConfig(salt1: s1, salt2: s2, check1: c1, check2: c2)
        }.value
        if let data = try? JSONEncoder().encode(cfg) {
            try? data.write(to: Paths.config, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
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
            let k = KDF.vaultKey(passphrase: p, expression: expression, salt: cfg.salt2)
            guard let box = try? AES.GCM.SealedBox(combined: cfg.check2),
                  (try? AES.GCM.open(box, using: k)) != nil else { return nil }
            return k
        }.value
        guard let key else { return }
        guard !net.blocked else { return }
        do {
            try store.open(key: key)
            stage = .vault
        } catch {
            lock()
        }
    }
}
