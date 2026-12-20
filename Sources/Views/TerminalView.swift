import SwiftUI

struct TermLine: Identifiable {
    let id = UUID()
    let text: String
    var color: Color = .green
}

struct TerminalView: View {
    @EnvironmentObject var session: Session
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var lines: [TermLine] = []
    @State private var input = ""
    @State private var working = false
    @State private var firstKey: String?
    @FocusState private var focused: Bool

    private var setup: Bool { session.stage == .setupKey }
    private var prompt: String {
        setup ? (firstKey == nil ? "new key: " : "repeat:  ") : ">>> "
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(lines) { l in
                        Text(l.text)
                            .foregroundStyle(l.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 0) {
                        Text(prompt)
                        SecureField("", text: $input)
                            .focused($focused)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit(submit)
                    }
                    .id("input")
                }
                .padding()
            }
            .onChange(of: lines.count) { _, _ in
                proxy.scrollTo("input", anchor: .bottom)
            }
        }
        .font(.system(size: hSize == .regular ? 21 : 14, design: .monospaced))
        .foregroundStyle(.green)
        .background(Color.black)
        .onAppear {
            lines = setup
                ? [TermLine(text: "PyTerm first-run setup"),
                   TermLine(text: "Choose an access key (10+ characters).")]
                : [TermLine(text: "Python 3.11.4 (main, Jun  7 2023, 12:45:18) [Clang 14.0.3] on darwin"),
                   TermLine(text: "Type \"help\", \"copyright\", \"credits\" or \"license\" for more information.")]
            focused = true
        }
    }

    private func echo(_ text: String) {
        lines.append(TermLine(text: prompt + String(repeating: "•", count: min(text.count, 24))))
    }

    private func submit() {
        let text = input
        input = ""
        guard !working else { return }
        if text.isEmpty {
            lines.append(TermLine(text: prompt))
            focused = true
            return
        }
        echo(text)
        if setup {
            if firstKey == nil {
                if text.count < 10 {
                    lines.append(TermLine(text: "error: key too short (min 10).", color: .red))
                } else {
                    firstKey = text
                }
            } else if text == firstKey {
                session.setPass(text)
            } else {
                firstKey = nil
                lines.append(TermLine(text: "keys do not match. start over.", color: .red))
            }
            focused = true
            return
        }
        working = true
        Task { @MainActor in
            let ok = await session.verifyPass(text)
            if !ok {
                lines.append(TermLine(
                    text: "No Network Found, Please connect to a network and try again. Error code: Se2445",
                    color: .red))
            }
            working = false
            focused = true
        }
    }
}
