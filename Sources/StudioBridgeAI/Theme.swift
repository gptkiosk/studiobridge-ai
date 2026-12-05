import AppKit
import Combine
import SwiftUI

// MARK: - Mood & Rainfall Theme Store

enum RainIntensity: String, CaseIterable, Identifiable {
    case off
    case drizzle
    case rain
    case storm

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .drizzle: return "Drizzle"
        case .rain: return "Rain"
        case .storm: return "Storm"
        }
    }

    var dropCount: Int {
        switch self {
        case .off: return 0
        case .drizzle: return 14
        case .rain: return 26
        case .storm: return 38
        }
    }

    var speedMultiplier: Double {
        switch self {
        case .off: return 0
        case .drizzle: return 0.65
        case .rain: return 1.0
        case .storm: return 1.55
        }
    }

    var glassDropletCount: Int {
        switch self {
        case .off: return 0
        case .drizzle: return 4
        case .rain: return 7
        case .storm: return 10
        }
    }
}

enum ThemeMoodPreset: String, CaseIterable, Identifiable {
    case midnightCafe
    case shibuyaNeon
    case sakuraRain
    case matchaDawn
    case vinylSunset
    case violetJazz

    var id: String { rawValue }

    var title: String {
        switch self {
        case .midnightCafe: return "Midnight Café"
        case .shibuyaNeon: return "Shibuya Neon"
        case .sakuraRain: return "Sakura Rain"
        case .matchaDawn: return "Matcha Dawn"
        case .vinylSunset: return "Vinyl Sunset"
        case .violetJazz: return "Violet Jazz"
        }
    }

    var hueDegrees: Double {
        switch self {
        case .midnightCafe: return 32
        case .shibuyaNeon: return 194
        case .sakuraRain: return 342
        case .matchaDawn: return 148
        case .vinylSunset: return 14
        case .violetJazz: return 268
        }
    }

    var defaultRain: RainIntensity {
        switch self {
        case .midnightCafe: return .rain
        case .shibuyaNeon: return .storm
        case .sakuraRain: return .rain
        case .matchaDawn: return .drizzle
        case .vinylSunset: return .drizzle
        case .violetJazz: return .rain
        }
    }

    var swatchColor: Color {
        Color(hue: hueDegrees / 360.0, saturation: 0.78, brightness: 0.96)
    }
}

/// Live reactive mood, color-dial hue, and rainfall settings for the Tokyo Lofi Café theme.
final class ThemeMoodStore: ObservableObject {
    static let shared = ThemeMoodStore()

    private static let hueKey = "theme.mood.hueDegrees"
    private static let rainKey = "theme.mood.rainIntensity"
    private static let motionKey = "theme.mood.motionEnabled"

    @Published var hueDegrees: Double {
        didSet {
            let wrapped = hueDegrees.truncatingRemainder(dividingBy: 360)
            let normalized = wrapped < 0 ? wrapped + 360 : wrapped
            if abs(normalized - hueDegrees) > 0.001 {
                hueDegrees = normalized
                return
            }
            UserDefaults.standard.set(normalized, forKey: ThemeMoodStore.hueKey)
        }
    }

    @Published var rainIntensity: RainIntensity {
        didSet {
            UserDefaults.standard.set(rainIntensity.rawValue, forKey: ThemeMoodStore.rainKey)
        }
    }

    @Published var motionEnabled: Bool {
        didSet {
            UserDefaults.standard.set(motionEnabled, forKey: ThemeMoodStore.motionKey)
        }
    }

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: ThemeMoodStore.hueKey) != nil {
            self.hueDegrees = defaults.double(forKey: ThemeMoodStore.hueKey)
        } else {
            self.hueDegrees = ThemeMoodPreset.midnightCafe.hueDegrees
        }
        if let raw = defaults.string(forKey: ThemeMoodStore.rainKey),
           let parsed = RainIntensity(rawValue: raw) {
            self.rainIntensity = parsed
        } else {
            self.rainIntensity = .rain
        }
        if defaults.object(forKey: ThemeMoodStore.motionKey) != nil {
            self.motionEnabled = defaults.bool(forKey: ThemeMoodStore.motionKey)
        } else {
            self.motionEnabled = true
        }
    }

    func applyPreset(_ preset: ThemeMoodPreset) {
        hueDegrees = preset.hueDegrees
        rainIntensity = preset.defaultRain
    }

    var activePreset: ThemeMoodPreset? {
        for preset in ThemeMoodPreset.allCases {
            let diff = abs(hueDegrees - preset.hueDegrees)
            let circularDiff = min(diff, 360 - diff)
            if circularDiff <= 8 {
                return preset
            }
        }
        return nil
    }

    var moodLabel: String {
        if let preset = activePreset {
            return preset.title
        }
        return String(format: "Custom %.0f°", hueDegrees)
    }

    // MARK: Derived Dynamic Palette

    private var h: Double { hueDegrees / 360.0 }

    private func shiftHue(_ degrees: Double) -> Double {
        let raw = (hueDegrees + degrees).truncatingRemainder(dividingBy: 360)
        return (raw < 0 ? raw + 360 : raw) / 360.0
    }

    var accent: Color {
        Color(hue: h, saturation: 0.76, brightness: 0.96)
    }

    var accentGold: Color {
        Color(hue: shiftHue(14), saturation: 0.54, brightness: 1.00)
    }

    var accentWarm: Color {
        Color(hue: shiftHue(-36), saturation: 0.72, brightness: 0.91)
    }

    var neonAccent: Color {
        Color(hue: shiftHue(166), saturation: 0.68, brightness: 0.94)
    }

    var surface: Color {
        Color(hue: shiftHue(212), saturation: 0.34, brightness: 0.125).opacity(0.78)
    }

    var surfaceRaised: Color {
        Color(hue: shiftHue(212), saturation: 0.30, brightness: 0.195).opacity(0.86)
    }

    var surfaceWell: Color {
        Color(hue: shiftHue(212), saturation: 0.38, brightness: 0.082).opacity(0.84)
    }

    var stroke: Color {
        accentGold.opacity(0.15)
    }

    var strokeStrong: Color {
        accentGold.opacity(0.28)
    }

    var topHighlight: Color {
        accentGold.opacity(0.11)
    }
}

/// Nighttime Tokyo Lofi Café & DJ theme with live color-dial mood tinting & animated rainfall.
/// Strictly uses SwiftUI as it shipped in macOS 11 (Big Sur).
enum Theme {
    // MARK: Dynamic Mood Palette

    static var accent: Color { ThemeMoodStore.shared.accent }
    static var accentWarm: Color { ThemeMoodStore.shared.accentWarm }
    static var accentGold: Color { ThemeMoodStore.shared.accentGold }
    static var yamahaBlue: Color { ThemeMoodStore.shared.neonAccent }

    static let good = Color(red: 0.30, green: 0.85, blue: 0.58)          // lofi mint LED green
    static let warn = Color(red: 0.99, green: 0.76, blue: 0.34)          // warm lantern amber cue
    static let recordRed = Color(red: 0.94, green: 0.27, blue: 0.36)     // Tokyo neon crimson

    // MARK: Smoky Café-Glass Surfaces

    static var surface: Color { ThemeMoodStore.shared.surface }
    static var surfaceRaised: Color { ThemeMoodStore.shared.surfaceRaised }
    static var surfaceWell: Color { ThemeMoodStore.shared.surfaceWell }
    static var stroke: Color { ThemeMoodStore.shared.stroke }
    static var strokeStrong: Color { ThemeMoodStore.shared.strokeStrong }
    static var topHighlight: Color { ThemeMoodStore.shared.topHighlight }

    // MARK: Typography Ink

    static let ink = Color(red: 0.97, green: 0.95, blue: 0.92)           // warm moonlit ivory
    static let dim = Color(red: 0.77, green: 0.75, blue: 0.82)           // soft rainy lavender-stone
    static let faint = Color(red: 0.55, green: 0.54, blue: 0.63)         // muted midnight mist
    static let inkOnAccent = Color(red: 0.08, green: 0.06, blue: 0.09)   // deep midnight espresso on luminous buttons

    // MARK: Gradients

    static var accentGradient: LinearGradient {
        LinearGradient(
            gradient: Gradient(colors: [accentGold, accent, accentWarm]),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var warmBarGradient: LinearGradient {
        LinearGradient(
            gradient: Gradient(colors: [accentGold, accent]),
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static var background: some View {
        TokyoLofiBackdrop()
    }

    static let corner: CGFloat = 14
    static let controlCorner: CGFloat = 9
}

// MARK: - Animated Motion & Rainfall Backdrop

/// Animated Nighttime Tokyo Lofi Café backdrop:
/// bundles the anime rainy Tokyo café illustration with gentle slow Ken Burns camera motion,
/// multi-layer parallax falling rainfall, sliding window-glass rain bokeh droplets, rising
/// warm café dust motes, and live mood-tinted lantern & neon reflections.
struct TokyoLofiBackdrop: View {
    @ObservedObject private var mood = ThemeMoodStore.shared
    @State private var clock: Double = 1.4

    private let frameTimer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    private static let cachedImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "TokyoLofiCafe", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/TokyoLofiCafe.jpg")
        if let img = NSImage(contentsOf: cwdURL) {
            return img
        }
        return nil
    }()

    private struct RainStreak {
        let x: Double
        let seedY: Double
        let speed: Double
        let length: CGFloat
        let width: CGFloat
        let opacity: Double
        let warmTint: Bool
    }

    private struct GlassDroplet {
        let x: Double
        let seedY: Double
        let speed: Double
        let radius: CGFloat
        let opacity: Double
    }

    private struct LanternMote {
        let x: Double
        let seedY: Double
        let speed: Double
        let size: CGFloat
        let drift: Double
    }

    private static let streaks: [RainStreak] = (0..<38).map { i in
        let layer = i % 3 // 0 = far mist, 1 = mid, 2 = near foreground
        let x = Double((i * 29 + 11) % 97) / 97.0
        let seedY = Double((i * 43 + 7) % 100) / 100.0
        let speed = layer == 0 ? 0.24 : (layer == 1 ? 0.42 : 0.68)
        let length: CGFloat = layer == 0 ? 22 : (layer == 1 ? 38 : 56)
        let width: CGFloat = layer == 0 ? 1.0 : (layer == 1 ? 1.35 : 1.85)
        let opacity = layer == 0 ? 0.14 : (layer == 1 ? 0.24 : 0.34)
        return RainStreak(x: x, seedY: seedY, speed: speed, length: length, width: width, opacity: opacity, warmTint: i % 5 == 0)
    }

    private static let droplets: [GlassDroplet] = (0..<10).map { i in
        let x = Double((i * 37 + 13) % 92 + 4) / 100.0
        let seedY = Double((i * 53 + 19) % 100) / 100.0
        let speed = 0.032 + Double(i % 4) * 0.012
        let radius: CGFloat = 2.6 + CGFloat(i % 3) * 1.4
        let opacity = 0.16 + Double(i % 3) * 0.06
        return GlassDroplet(x: x, seedY: seedY, speed: speed, radius: radius, opacity: opacity)
    }

    private static let motes: [LanternMote] = (0..<8).map { i in
        let x = Double((i * 41 + 9) % 88 + 6) / 100.0
        let seedY = Double((i * 29 + 17) % 100) / 100.0
        let speed = 0.018 + Double(i % 3) * 0.008
        let size: CGFloat = 2.5 + CGFloat(i % 3) * 1.5
        let drift = Double(i % 2 == 0 ? 1 : -1) * (10.0 + Double(i % 4) * 4.0)
        return LanternMote(x: x, seedY: seedY, speed: speed, size: size, drift: drift)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let pulse = 0.5 + 0.5 * sin(clock * 0.85)
            let driftX: CGFloat = mood.motionEnabled ? CGFloat(sin(clock * 0.14) * 14.0) : 0
            let driftY: CGFloat = mood.motionEnabled ? CGFloat(cos(clock * 0.10) * 8.0) : 0
            let zoomScale: CGFloat = mood.motionEnabled ? CGFloat(1.06 + sin(clock * 0.11) * 0.025) : 1.02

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

                // Original anime nighttime Tokyo lofi café illustration with gentle ambient motion
                if let img = TokyoLofiBackdrop.cachedImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: w, height: h)
                        .scaleEffect(zoomScale)
                        .offset(x: driftX, y: driftY)
                        .clipped()
                        .opacity(0.64)
                }

                // Mood color wash + dark atmospheric vignette so translucent café-glass cards stay crisp
                LinearGradient(
                    gradient: Gradient(colors: [
                        mood.surfaceWell.opacity(0.76),
                        mood.surface.opacity(0.42),
                        mood.surfaceWell.opacity(0.84),
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Soft breathing mood lantern glow at top-left & top-right
                RadialGradient(
                    gradient: Gradient(colors: [
                        mood.accentGold.opacity(0.11 + pulse * 0.07),
                        Color.clear,
                    ]),
                    center: UnitPoint(x: 0.15 + (mood.motionEnabled ? sin(clock * 0.18) * 0.03 : 0), y: 0.06),
                    startRadius: 10,
                    endRadius: 360
                )
                RadialGradient(
                    gradient: Gradient(colors: [
                        mood.accentWarm.opacity(0.09 + (1.0 - pulse) * 0.06),
                        Color.clear,
                    ]),
                    center: UnitPoint(x: 0.85 - (mood.motionEnabled ? cos(clock * 0.15) * 0.03 : 0), y: 0.12),
                    startRadius: 10,
                    endRadius: 340
                )
                // Rainy neon street reflection near the café window
                RadialGradient(
                    gradient: Gradient(colors: [
                        mood.neonAccent.opacity(0.08 + pulse * 0.04),
                        Color.clear,
                    ]),
                    center: UnitPoint(x: 0.50, y: 0.44),
                    startRadius: 20,
                    endRadius: 400
                )

                // Rising warm café lantern motes / coffee steam specks
                if mood.motionEnabled {
                    ForEach(0..<TokyoLofiBackdrop.motes.count, id: \.self) { idx in
                        let mote = TokyoLofiBackdrop.motes[idx]
                        let yFrac = 1.0 - (mote.seedY + clock * mote.speed).truncatingRemainder(dividingBy: 1.0)
                        let xPos = CGFloat(mote.x) * w + CGFloat(sin(clock * 0.7 + Double(idx)) * mote.drift)
                        Circle()
                            .fill(mood.accentGold.opacity(0.24 * sin(yFrac * .pi)))
                            .frame(width: mote.size, height: mote.size)
                            .blur(radius: 0.8)
                            .position(x: xPos, y: CGFloat(yFrac) * h)
                    }
                }

                // Multi-layer parallax falling rainfall
                if mood.rainIntensity != .off {
                    let count = mood.rainIntensity.dropCount
                    let speedMult = mood.rainIntensity.speedMultiplier
                    let totalH = Double(h) + 120.0
                    let windSlope = 0.16

                    ForEach(0..<count, id: \.self) { idx in
                        let drop = TokyoLofiBackdrop.streaks[idx]
                        let progress = (drop.seedY + clock * drop.speed * speedMult).truncatingRemainder(dividingBy: 1.0)
                        let yPos = CGFloat(progress * totalH - 60.0)
                        let xRaw = (drop.x * Double(w) - progress * totalH * windSlope).truncatingRemainder(dividingBy: Double(w) + 80.0)
                        let xPos = CGFloat(xRaw < -40 ? xRaw + Double(w) + 80.0 : xRaw)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [
                                        Color.clear,
                                        (drop.warmTint ? mood.accentGold : mood.neonAccent).opacity(drop.opacity),
                                        Color.white.opacity(drop.opacity * 0.85),
                                    ]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: drop.width, height: drop.length)
                            .rotationEffect(.degrees(9.5))
                            .position(x: xPos, y: yPos)
                    }

                    // Raindrops gliding down the café window glass with bokeh highlight
                    let glassCount = mood.rainIntensity.glassDropletCount
                    ForEach(0..<glassCount, id: \.self) { idx in
                        let bead = TokyoLofiBackdrop.droplets[idx]
                        let yFrac = (bead.seedY + clock * bead.speed * speedMult).truncatingRemainder(dividingBy: 1.0)
                        let xWobble = CGFloat(sin(yFrac * 18.0 + Double(idx)) * 2.5)
                        Circle()
                            .fill(
                                RadialGradient(
                                    gradient: Gradient(colors: [
                                        Color.white.opacity(bead.opacity * 1.15),
                                        mood.accentGold.opacity(bead.opacity * 0.55),
                                        Color.clear,
                                    ]),
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: bead.radius * 1.4
                                )
                            )
                            .frame(width: bead.radius * 2.4, height: bead.radius * 2.4)
                            .position(x: CGFloat(bead.x) * w + xWobble, y: CGFloat(yFrac) * h)
                    }
                }
            }
            .clipped()
        }
        .onReceive(frameTimer) { _ in
            if self.mood.motionEnabled || self.mood.rainIntensity != .off {
                self.clock += 1.0 / 30.0
            }
        }
    }
}

/// The main action on a screen: a warm luminous mood-gradient pill.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @ObservedObject private var mood = ThemeMoodStore.shared
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundColor(Theme.inkOnAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [mood.accentGold, mood.accent, mood.accentWarm]),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: mood.accent.opacity(isEnabled ? 0.36 : 0), radius: 8, x: 0, y: 2)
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

/// Everyday buttons: smoky midnight café-glass with mood lantern rim highlight.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @ObservedObject private var mood = ThemeMoodStore.shared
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
                            .fill(configuration.isPressed ? mood.accent.opacity(0.24) : mood.surfaceRaised)
                        RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [mood.topHighlight, Color.clear]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .stroke(configuration.isPressed ? mood.accentGold.opacity(0.7) : mood.strokeStrong, lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.38)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
        }
    }
}

/// Round transport buttons. `prominent` is the glowing mood-gradient play button.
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
        @ObservedObject private var mood = ThemeMoodStore.shared
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundColor(prominent ? Theme.inkOnAccent : Theme.ink)
                .frame(width: size, height: size)
                .background(
                    Group {
                        if prominent {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        gradient: Gradient(colors: [mood.accentGold, mood.accent, mood.accentWarm]),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: mood.accent.opacity(isEnabled ? 0.45 : 0), radius: 12, x: 0, y: 3)
                        } else {
                            Circle().fill(configuration.isPressed ? mood.accent.opacity(0.28) : mood.surfaceRaised)
                        }
                    }
                )
                .overlay(
                    Circle().stroke(prominent ? Color.white.opacity(0.32) : mood.strokeStrong, lineWidth: 1)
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
