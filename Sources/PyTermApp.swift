import SwiftUI

@main
struct PyTermApp: App {
    @StateObject private var session = Session()
    @Environment(\.scenePhase) private var phase

    init() {
        // wipe any leftover temp files (picked media, exports)
        let tmp = FileManager.default.temporaryDirectory
        for f in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(f))
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.black.ignoresSafeArea()
                switch session.stage {
                case .setupKey, .terminal: TerminalView()
                case .setupCalc: CalculatorView(setup: true)
                case .calculator: CalculatorView(setup: false)
                case .vault: VaultRoot().environmentObject(session.store)
                }
                // privacy cover: app switcher never shows content
                if phase != .active { Color.black.ignoresSafeArea() }
            }
            .environmentObject(session)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .onChange(of: phase) { _, p in
                if p == .background { session.lockOrDefer() }
                else if p == .active { session.cancelDeferredLock() }
            }
        }
    }
}
