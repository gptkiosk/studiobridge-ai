import AppKit
import SwiftUI

/// Nighttime Tokyo Lofi Café & DJ theme:
/// cozy rainy midnight indigo-wood café glass, glowing Edison lantern amber/gold,
/// subtle Tokyo neon sakura-coral & rainy cyan accents, and warm moonlit ivory typography.
/// Strictly uses SwiftUI as it shipped in macOS 11 (Big Sur).
enum Theme {
    // MARK: Core Palette

    static let accent = Color(red: 0.96, green: 0.61, blue: 0.28)        // warm Edison lantern amber
    static let accentWarm = Color(red: 0.89, green: 0.36, blue: 0.48)    // Tokyo neon sakura-coral
    static let accentGold = Color(red: 1.00, green: 0.82, blue: 0.47)    // luminous café lantern gold
    static let yamahaBlue = Color(red: 0.31, green: 0.78, blue: 0.94)    // rainy Tokyo neon cyan

    static let good = Color(red: 0.30, green: 0.85, blue: 0.58)          // lofi mint LED green
    static let warn = Color(red: 0.99, green: 0.76, blue: 0.34)          // warm lantern amber cue
    static let recordRed = Color(red: 0.94, green: 0.27, blue: 0.36)     // Tokyo neon crimson

    // MARK: Smoky Café-Glass Surfaces (translucent so the rainy Tokyo café peeks softly through)

    static let surface = Color(red: 0.082, green: 0.080, blue: 0.122).opacity(0.78)
    static let surfaceRaised = Color(red: 0.145, green: 0.135, blue: 0.198).opacity(0.86)
    static let surfaceWell = Color(red: 0.048, green: 0.050, blue: 0.085).opacity(0.84)
    static let stroke = Color(red: 1.00, green: 0.86, blue: 0.68).opacity(0.14)
    static let strokeStrong = Color(red: 1.00, green: 0.86, blue: 0.68).opacity(0.26)
    static let topHighlight = Color(red: 1.00, green: 0.85, blue: 0.62).opacity(0.10)

    // MARK: Typography Ink

    static let ink = Color(red: 0.97, green: 0.95, blue: 0.92)           // warm moonlit ivory
    static let dim = Color(red: 0.77, green: 0.75, blue: 0.82)           // soft rainy lavender-stone
    static let faint = Color(red: 0.55, green: 0.54, blue: 0.63)         // muted midnight mist
    static let inkOnAccent = Color(red: 0.09, green: 0.06, blue: 0.09)   // deep midnight espresso on gold/amber

    // MARK: Gradients

    static let accentGradient = LinearGradient(
        gradient: Gradient(colors: [accentGold, accent, accentWarm]),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let warmBarGradient = LinearGradient(
        gradient: Gradient(colors: [accentGold, accent]),
        startPoint: .leading,
        endPoint: .trailing
    )

    static var background: some View {
        TokyoLofiBackdrop()
    }

    static let corner: CGFloat = 14
    static let controlCorner: CGFloat = 9
}

/// Animated Nighttime Tokyo Lofi Café backdrop:
/// bundles the anime rainy Tokyo café illustration with a cozy dark scrim, subtle animated
/// falling rain streaks, and gently breathing Edison lantern bokeh.
struct TokyoLofiBackdrop: View {
    private static let cachedImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "TokyoLofiCafe", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        // Fallback for `swift run` / headless `--screenshots` from the repository root
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/TokyoLofiCafe.jpg")
        if let img = NSImage(contentsOf: cwdURL) {
            return img
        }
        return nil
    }()

    @State private var rainPhase: CGFloat = 0
    @State private var lanternPulse: Bool = false

    private struct RainDrop {
        let x: CGFloat
        let startY: CGFloat
        let length: CGFloat
        let opacity: Double
    }

    private static let drops: [RainDrop] = [
        RainDrop(x: 0.07, startY: 0.05, length: 34, opacity: 0.22),
        RainDrop(x: 0.14, startY: 0.42, length: 26, opacity: 0.16),
        RainDrop(x: 0.21, startY: 0.18, length: 40, opacity: 0.20),
        RainDrop(x: 0.29, startY: 0.65, length: 28, opacity: 0.15),
        RainDrop(x: 0.36, startY: 0.12, length: 38, opacity: 0.24),
        RainDrop(x: 0.43, startY: 0.50, length: 32, opacity: 0.22),
        RainDrop(x: 0.49, startY: 0.28, length: 44, opacity: 0.26),
        RainDrop(x: 0.54, startY: 0.72, length: 30, opacity: 0.20),
        RainDrop(x: 0.61, startY: 0.09, length: 36, opacity: 0.22),
        RainDrop(x: 0.68, startY: 0.58, length: 28, opacity: 0.18),
        RainDrop(x: 0.75, startY: 0.22, length: 34, opacity: 0.20),
        RainDrop(x: 0.83, startY: 0.48, length: 26, opacity: 0.15),
        RainDrop(x: 0.91, startY: 0.15, length: 32, opacity: 0.18),
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Deep rainy Tokyo night base fallback
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color(red: 0.07, green: 0.08, blue: 0.15),
                        Color(red: 0.05, green: 0.05, blue: 0.10),
                        Color(red: 0.04, green: 0.04, blue: 0.07),
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Original anime nighttime Tokyo lofi café illustration
                if let img = TokyoLofiBackdrop.cachedImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(0.62)
                }

                // Cozy dark atmospheric vignette so translucent café-glass cards stay effortlessly readable
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color(red: 0.05, green: 0.05, blue: 0.10).opacity(0.62),
                        Color(red: 0.05, green: 0.05, blue: 0.09).opacity(0.46),
                        Color(red: 0.04, green: 0.04, blue: 0.08).opacity(0.72),
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Soft breathing Edison lantern glow at top-left & top-right
                RadialGradient(
                    gradient: Gradient(colors: [
                        Theme.accentGold.opacity(lanternPulse ? 0.14 : 0.08),
                        Color.clear,
                    ]),
                    center: UnitPoint(x: 0.16, y: 0.06),
                    startRadius: 10,
                    endRadius: 340
                )
                RadialGradient(
                    gradient: Gradient(colors: [
                        Theme.accentWarm.opacity(lanternPulse ? 0.11 : 0.06),
                        Color.clear,
                    ]),
                    center: UnitPoint(x: 0.84, y: 0.12),
                    startRadius: 10,
                    endRadius: 320
                )
                // Subtle rainy neon cyan reflection near the café window center
                RadialGradient(
                    gradient: Gradient(colors: [
                        Theme.yamahaBlue.opacity(0.08),
                        Color.clear,
                    ]),
                    center: UnitPoint(x: 0.50, y: 0.45),
                    startRadius: 20,
                    endRadius: 380
                )

                // Gentle animated rainy window streaks (lightweight pure SwiftUI, macOS 11 safe)
                ForEach(0..<TokyoLofiBackdrop.drops.count, id: \.self) { idx in
                    let drop = TokyoLofiBackdrop.drops[idx]
                    let totalH = geo.size.height + 80
                    let rawY = (drop.startY * totalH + rainPhase * totalH).truncatingRemainder(dividingBy: totalH) - 40
                    Capsule()
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    Color.clear,
                                    Theme.yamahaBlue.opacity(drop.opacity),
                                    Color.white.opacity(drop.opacity * 0.7),
                                ]),
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 1.4, height: drop.length)
                        .rotationEffect(.degrees(8))
                        .position(x: drop.x * geo.size.width, y: rawY)
                }
            }
            .clipped()
        }
        .onAppear {
            withAnimation(Animation.linear(duration: 3.8).repeatForever(autoreverses: false)) {
                self.rainPhase = 1.0
            }
            withAnimation(Animation.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                self.lanternPulse = true
            }
        }
    }
}

/// The main action on a screen: a warm luminous lantern-gold to sakura-coral pill.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundColor(Theme.inkOnAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(Theme.accentGradient)
                        .shadow(color: Theme.accent.opacity(isEnabled ? 0.34 : 0), radius: 8, x: 0, y: 2)
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.32), lineWidth: 0.85)
                )
                .opacity(isEnabled ? (configuration.isPressed ? 0.84 : 1) : 0.35)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
        }
    }
}

/// Everyday buttons: smoky midnight café-glass with warm lantern rim highlight.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                            .fill(configuration.isPressed ? Theme.accent.opacity(0.24) : Theme.surfaceRaised)
                        RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [Theme.topHighlight, Color.clear]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .stroke(configuration.isPressed ? Theme.accentGold.opacity(0.7) : Theme.strokeStrong, lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.38)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
        }
    }
}

/// Round transport buttons. `prominent` is the glowing lantern-amber play button.
struct RoundButtonStyle: ButtonStyle {
    var size: CGFloat = 38
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, size: size, prominent: prominent)
    }

    private struct Styled: View {
        let configuration: Configuration
        let size: CGFloat
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundColor(prominent ? Theme.inkOnAccent : Theme.ink)
                .frame(width: size, height: size)
                .background(
                    Group {
                        if prominent {
                            Circle()
                                .fill(Theme.accentGradient)
                                .shadow(color: Theme.accent.opacity(isEnabled ? 0.45 : 0), radius: 12, x: 0, y: 3)
                        } else {
                            Circle().fill(configuration.isPressed ? Theme.accent.opacity(0.28) : Theme.surfaceRaised)
                        }
                    }
                )
                .overlay(
                    Circle().stroke(prominent ? Color.white.opacity(0.32) : Theme.strokeStrong, lineWidth: 1)
                )
                .opacity(isEnabled ? (configuration.isPressed ? 0.84 : 1) : 0.35)
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
        }
    }
}

/// A small status line used under long-running actions.
struct StatusText: View {
    enum Kind {
        case idle, working, failed, done
    }

    let kind: Kind
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var color: Color {
        switch kind {
        case .idle, .working: return Theme.dim
        case .failed: return Theme.recordRed
        case .done: return Theme.good
        }
    }
}
