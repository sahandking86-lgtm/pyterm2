import SwiftUI

enum Theme {
    static let accent = Color(red: 0.30, green: 0.85, blue: 0.70)
    static let accent2 = Color(red: 0.38, green: 0.55, blue: 1.0)
    static let card = Color.white.opacity(0.07)
    static let stroke = Color.white.opacity(0.10)

    static let gradient = LinearGradient(
        colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)

    private static let palettes: [[Color]] = [
        [Color(red: 0.30, green: 0.85, blue: 0.70), Color(red: 0.20, green: 0.60, blue: 0.90)],
        [Color(red: 0.60, green: 0.45, blue: 1.00), Color(red: 0.35, green: 0.35, blue: 0.95)],
        [Color(red: 1.00, green: 0.60, blue: 0.35), Color(red: 0.95, green: 0.35, blue: 0.50)],
        [Color(red: 0.95, green: 0.75, blue: 0.30), Color(red: 0.95, green: 0.55, blue: 0.25)],
        [Color(red: 0.35, green: 0.80, blue: 0.95), Color(red: 0.35, green: 0.50, blue: 0.95)],
        [Color(red: 0.95, green: 0.45, blue: 0.75), Color(red: 0.65, green: 0.35, blue: 0.95)]
    ]

    /// Stable per-item color so each folder keeps its own look.
    static func tile(for id: UUID) -> LinearGradient {
        let p = palettes[Int(id.uuid.0) % palettes.count]
        return LinearGradient(colors: p, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.03, green: 0.04, blue: 0.08),
                         Color(red: 0.07, green: 0.05, blue: 0.13)],
                startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.accent.opacity(0.16), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Theme.accent2.opacity(0.14), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 480)
        }
        .ignoresSafeArea()
    }
}

struct CardStyle: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

extension View {
    func card(radius: CGFloat = 20) -> some View {
        modifier(CardStyle(radius: radius))
    }
}
