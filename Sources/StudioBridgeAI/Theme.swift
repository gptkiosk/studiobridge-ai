import SwiftUI

/// Warm Analog Studio theme: deep espresso-charcoal hardware surfaces,
/// brushed amber/copper accents, and warm ivory typography.
/// Strictly uses SwiftUI as it shipped in macOS 11 (Big Sur).
enum Theme {
    // MARK: Core Palette

    static let accent = Color(red: 0.91, green: 0.57, blue: 0.23)        // warm studio amber
    static let accentWarm = Color(red: 0.80, green: 0.36, blue: 0.20)    // rich copper terracotta
    static let accentGold = Color(red: 0.97, green: 0.79, blue: 0.45)    // luminous brass gold
    static let yamahaBlue = Color(red: 0.31, green: 0.60, blue: 0.88)    // subtle nod to MG10XU panel

    static let good = Color(red: 0.34, green: 0.82, blue: 0.54)          // studio LED green
    static let warn = Color(red: 0.96, green: 0.74, blue: 0.32)          // warm amber cue
    static let recordRed = Color(red: 0.88, green: 0.24, blue: 0.22)     // studio record crimson

    // MARK: Hardware Surfaces

    static let surface = Color(red: 0.135, green: 0.122, blue: 0.112)
    static let surfaceRaised = Color(red: 0.188, green: 0.168, blue: 0.152)
    static let surfaceWell = Color(red: 0.078, green: 0.070, blue: 0.064)
    static let stroke = Color(red: 0.96, green: 0.89, blue: 0.78).opacity(0.095)
    static let strokeStrong = Color(red: 0.96, green: 0.89, blue: 0.78).opacity(0.18)
    static let topHighlight = Color(red: 1.00, green: 0.95, blue: 0.86).opacity(0.07)

    // MARK: Typography Ink

    static let ink = Color(red: 0.96, green: 0.94, blue: 0.90)           // warm ivory
    static let dim = Color(red: 0.70, green: 0.66, blue: 0.61)           // warm stone
    static let faint = Color(red: 0.49, green: 0.45, blue: 0.41)         // muted umber
    static let inkOnAccent = Color(red: 0.11, green: 0.07, blue: 0.04)   // deep espresso on gold/amber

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

    static let background = ZStack {
        LinearGradient(
            gradient: Gradient(colors: [
                Color(red: 0.105, green: 0.094, blue: 0.086),
                Color(red: 0.075, green: 0.067, blue: 0.061),
                Color(red: 0.055, green: 0.050, blue: 0.046),
            ]),
            startPoint: .top,
            endPoint: .bottom
        )
        RadialGradient(
            gradient: Gradient(colors: [
                Color(red: 0.91, green: 0.57, blue: 0.23).opacity(0.07),
                Color.clear,
            ]),
            center: UnitPoint(x: 0.15, y: 0.02),
            startRadius: 10,
            endRadius: 520
        )
    }

    static let corner: CGFloat = 13
    static let controlCorner: CGFloat = 8
}

/// The main action on a screen: a warm luminous amber-to-copper hardware pill.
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
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.26), lineWidth: 0.75)
                )
                .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.35)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
        }
    }
}

/// Everyday buttons: a tactile dark hardware button with subtle top highlight.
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
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .fill(configuration.isPressed ? Theme.surfaceRaised.opacity(1.35) : Theme.surfaceRaised)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .stroke(configuration.isPressed ? Theme.accent.opacity(0.55) : Theme.strokeStrong, lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.38)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
        }
    }
}

/// Round transport buttons. `prominent` is the large amber play button.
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
                                .shadow(color: Theme.accent.opacity(isEnabled ? 0.34 : 0), radius: 10, x: 0, y: 3)
                        } else {
                            Circle().fill(configuration.isPressed ? Theme.accent.opacity(0.25) : Theme.surfaceRaised)
                        }
                    }
                )
                .overlay(
                    Circle().stroke(prominent ? Color.white.opacity(0.28) : Theme.strokeStrong, lineWidth: 1)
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
