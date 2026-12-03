import SwiftUI

/// The app's look: a dark studio surface with a violet-to-pink accent.
/// Everything here uses SwiftUI as it shipped in macOS 11.
enum Theme {
    static let accent = Color(red: 0.56, green: 0.40, blue: 1.00)
    static let accentWarm = Color(red: 0.98, green: 0.36, blue: 0.62)
    static let good = Color(red: 0.30, green: 0.85, blue: 0.56)
    static let warn = Color(red: 1.00, green: 0.70, blue: 0.28)

    static let surface = Color.white.opacity(0.055)
    static let surfaceRaised = Color.white.opacity(0.10)
    static let stroke = Color.white.opacity(0.09)
    static let dim = Color.white.opacity(0.58)
    static let faint = Color.white.opacity(0.34)

    static let accentGradient = LinearGradient(
        gradient: Gradient(colors: [accent, accentWarm]), startPoint: .leading, endPoint: .trailing
    )

    static let background = LinearGradient(
        gradient: Gradient(colors: [
            Color(red: 0.075, green: 0.070, blue: 0.135),
            Color(red: 0.050, green: 0.050, blue: 0.090),
            Color(red: 0.035, green: 0.037, blue: 0.060),
        ]),
        startPoint: .top, endPoint: .bottom
    )

    static let corner: CGFloat = 14
}

/// The main action on a screen: a filled accent capsule.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Capsule().fill(Theme.accentGradient))
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
        }
    }
}

/// Everyday buttons: a soft translucent capsule.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(configuration.isPressed ? Color.white.opacity(0.20) : Theme.surfaceRaised))
                .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

/// Round transport buttons. `prominent` is the large play button.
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
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(
                    Group {
                        if prominent {
                            Circle().fill(Theme.accentGradient)
                        } else {
                            Circle().fill(configuration.isPressed ? Color.white.opacity(0.22) : Theme.surfaceRaised)
                        }
                    }
                )
                .overlay(Circle().stroke(Theme.stroke, lineWidth: prominent ? 0 : 1))
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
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
        case .failed: return Theme.accentWarm
        case .done: return Theme.good
        }
    }
}
