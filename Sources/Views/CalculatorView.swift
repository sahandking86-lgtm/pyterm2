import SwiftUI

enum Calc {
    /// Lets you type a calculation with the normal keyboard (+ - * x /) and maps it to calculator symbols.
    static func normalize(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case " ", "\t": continue
            case "*", "x", "X": out.append("×")
            case "/": out.append("÷")
            case "-": out.append("−")
            default: out.append(c)
            }
        }
        return out
    }

    static func evaluate(_ s: String) -> String? {
        var nums: [Double] = []
        var ops: [Character] = []
        var cur = ""
        for (i, c) in s.enumerated() {
            if c.isNumber || c == "." {
                cur.append(c)
            } else if (c == "−" || c == "-") && cur.isEmpty && i == 0 {
                cur = "-"
            } else if "+−×÷".contains(c) {
                guard let n = Double(cur) else { return nil }
                nums.append(n); cur = ""; ops.append(c)
            } else {
                return nil
            }
        }
        guard let last = Double(cur) else { return nil }
        nums.append(last)

        var n2 = [nums[0]]
        var o2: [Character] = []
        for (i, op) in ops.enumerated() {
            let r = nums[i + 1]
            switch op {
            case "×": n2[n2.count - 1] *= r
            case "÷":
                if r == 0 { return nil }
                n2[n2.count - 1] /= r
            default: o2.append(op); n2.append(r)
            }
        }
        var total = n2[0]
        for (i, op) in o2.enumerated() {
            total = op == "+" ? total + n2[i + 1] : total - n2[i + 1]
        }
        if total.isNaN || total.isInfinite { return nil }
        if total == total.rounded(), abs(total) < 1e15 { return String(Int64(total)) }
        return String(format: "%.10g", total)
    }
}

struct CalculatorView: View {
    @EnvironmentObject var session: Session
    @Environment(\.horizontalSizeClass) private var hSize
    let setup: Bool
    @State private var expr = ""
    @State private var message: String?
    @State private var hint = "Set your secret calculation, then press ="
    @State private var firstSetup: String?

    private var big: Bool { hSize == .regular }
    private var display: String { message ?? (expr.isEmpty ? "0" : expr) }

    var body: some View {
        VStack(spacing: 12) {
            if setup {
                Text(hint).font(.footnote).foregroundStyle(.orange).padding(.top, 8)
            }
            Spacer()
            Text(display)
                .font(.system(size: big ? 100 : 76, weight: .light))
                .lineLimit(1)
                .minimumScaleFactor(0.35)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 24)
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow { key("AC").gridCellColumns(2); key("⌫"); key("÷") }
                GridRow { key("7"); key("8"); key("9"); key("×") }
                GridRow { key("4"); key("5"); key("6"); key("−") }
                GridRow { key("1"); key("2"); key("3"); key("+") }
                GridRow { key("0").gridCellColumns(2); key("."); key("=") }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: big ? 560 : .infinity)
        .frame(maxWidth: .infinity)
        .background(Color.black.ignoresSafeArea())
        .alert("Vault problem", isPresented: Binding(get: { session.openError != nil },
                                                      set: { if !$0 { session.openError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.openError ?? "")
        }
    }

    private func keyFill(_ k: String) -> Color {
        if "÷×−+=".contains(k) { return Color(red: 1, green: 0.62, blue: 0.04) }
        if k == "AC" || k == "⌫" { return Color(white: 0.65) }
        return Color(white: 0.20)
    }

    private func keyText(_ k: String) -> Color {
        (k == "AC" || k == "⌫") ? Color.black : Color.white
    }

    private func key(_ k: String) -> some View {
        Button { press(k) } label: { Text(k) }
            .buttonStyle(CalcButtonStyle(fill: keyFill(k), text: keyText(k),
                                         height: big ? 100 : 74, fontSize: big ? 38 : 30))
    }

    private func press(_ k: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        message = nil
        switch k {
        case "AC":
            expr = ""
        case "⌫":
            if !expr.isEmpty { expr.removeLast() }
        case "=":
            equals()
        case "+", "−", "×", "÷":
            if expr.isEmpty {
                if k == "−" { expr = "−" }
            } else if "+−×÷".contains(expr.last!) {
                if expr.count > 1 { expr.removeLast(); expr.append(k) }
            } else {
                expr.append(k)
            }
        case ".":
            if expr.isEmpty || "+−×÷".contains(expr.last!) {
                expr.append("0.")
            } else {
                let seg = expr.split(whereSeparator: { "+−×÷".contains($0) }).last.map(String.init) ?? ""
                if !seg.contains(".") { expr.append(".") }
            }
        default:
            expr.append(k)
        }
    }

    private func equals() {
        guard !expr.isEmpty else { return }
        let typed = expr
        let result = Calc.evaluate(typed)
        if setup {
            handleSetup(typed, valid: result != nil)
            expr = ""                       // clear so the 2nd entry starts fresh
            if result == nil { message = "Error" }
            return
        }
        Task { @MainActor in await session.tryUnlock(expression: typed) }
        if let result { expr = result } else { expr = ""; message = "Error" }
    }

    private func handleSetup(_ typed: String, valid: Bool) {
        let hasOp = typed.dropFirst().contains(where: { "+−×÷".contains($0) })
        guard valid, hasOp else { hint = "Use at least two numbers and an operator."; return }
        if let first = firstSetup {
            if first == typed {
                Task { @MainActor in await session.finishSetup(expression: typed) }
            } else {
                firstSetup = nil
                hint = "Didn't match. Enter your calculation again."
            }
        } else {
            firstSetup = typed
            hint = "Enter the exact same calculation again, press ="
        }
    }
}

struct CalcButtonStyle: ButtonStyle {
    let fill: Color
    let text: Color
    let height: CGFloat
    let fontSize: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(text)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: Capsule())
            .brightness(configuration.isPressed ? 0.18 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
