import SwiftUI

/// Compact glowing color-wheel button in the top bar that opens the Café Mood & Rainfall dial.
/// Strictly uses SwiftUI as it shipped in macOS 11 (Big Sur).
struct MoodDialButton: View {
    @ObservedObject private var mood = ThemeMoodStore.shared
    @State private var showPopover = false

    private static let wheelColors: [Color] = [
        Color(hue: 0.0, saturation: 0.85, brightness: 0.96),
        Color(hue: 0.16, saturation: 0.85, brightness: 0.96),
        Color(hue: 0.33, saturation: 0.80, brightness: 0.90),
        Color(hue: 0.50, saturation: 0.85, brightness: 0.94),
        Color(hue: 0.66, saturation: 0.82, brightness: 0.94),
        Color(hue: 0.83, saturation: 0.82, brightness: 0.94),
        Color(hue: 1.0, saturation: 0.85, brightness: 0.96),
    ]

    var body: some View {
        Button(action: { self.showPopover.toggle() }) {
            ZStack {
                Circle()
                    .fill(mood.surfaceWell)
                    .frame(width: 26, height: 26)
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: MoodDialButton.wheelColors),
                            center: .center
                        ),
                        lineWidth: 2.6
                    )
                    .frame(width: 24, height: 24)
                Circle()
                    .fill(mood.accent)
                    .frame(width: 9, height: 9)
                    .shadow(color: mood.accent.opacity(0.85), radius: 4, x: 0, y: 0)
            }
        }
        .buttonStyle(PlainButtonStyle())
        .help("Café Mood & Rainfall Dial — spin to shift the theme color & rain (\(mood.moodLabel))")
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            MoodColorDialPopover(mood: mood)
        }
    }
}

/// Interactive circular color dial + Tokyo Café mood presets + rainfall & motion controls.
struct MoodColorDialPopover: View {
    @ObservedObject var mood: ThemeMoodStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Café Mood & Rain")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.ink)
                    Text("Spin the dial to tune the room lighting")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                }
                Spacer()
                Text(mood.moodLabel)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Theme.inkOnAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(mood.accentGold))
            }

            // Rotary Color Wheel Dial
            HStack {
                Spacer()
                ColorWheelDial(hueDegrees: $mood.hueDegrees, mood: mood)
                    .frame(width: 158, height: 158)
                Spacer()
            }

            // Curated Mood Presets (2 rows x 3)
            VStack(alignment: .leading, spacing: 6) {
                Text("TOKYO LOFI MOODS")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(Theme.faint)
                VStack(spacing: 6) {
                    presetRow([.midnightCafe, .shibuyaNeon, .sakuraRain])
                    presetRow([.matchaDawn, .vinylSunset, .violetJazz])
                }
            }

            StudioDivider()

            // Rainfall Intensity
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "cloud.rain.fill")
                        .font(.system(size: 11))
                        .foregroundColor(mood.neonAccent)
                    Text("RAINFALL")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(Theme.faint)
                    Spacer()
                    Button(action: { self.mood.motionEnabled.toggle() }) {
                        HStack(spacing: 4) {
                            Image(systemName: mood.motionEnabled ? "sparkles" : "pause.circle")
                                .font(.system(size: 10))
                            Text(mood.motionEnabled ? "Motion On" : "Still")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(mood.motionEnabled ? mood.accentGold : Theme.dim)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(mood.surfaceWell))
                        .overlay(Capsule().stroke(mood.motionEnabled ? mood.accentGold.opacity(0.45) : mood.stroke, lineWidth: 1))
                    }
                    .buttonStyle(PlainButtonStyle())
                }

                HStack(spacing: 5) {
                    ForEach(RainIntensity.allCases) { level in
                        let selected = mood.rainIntensity == level
                        Button(action: { self.mood.rainIntensity = level }) {
                            Text(level.label)
                                .font(.system(size: 11, weight: selected ? .bold : .medium))
                                .foregroundColor(selected ? Theme.inkOnAccent : Theme.dim)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? mood.accentGold : mood.surfaceWell)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(selected ? Color.white.opacity(0.28) : mood.stroke, lineWidth: 1)
                                )
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }

                // Mutable rain ambience audio (muted by default for music production)
                HStack(spacing: 8) {
                    Button(action: { self.mood.rainAudioMuted.toggle() }) {
                        HStack(spacing: 5) {
                            Image(systemName: mood.rainAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 10.5))
                            Text(mood.rainAudioMuted ? "Rain Sound Muted" : "Rain Sound On")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(mood.rainAudioMuted ? Theme.dim : Theme.inkOnAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule().fill(mood.rainAudioMuted ? mood.surfaceWell : mood.neonAccent)
                        )
                        .overlay(
                            Capsule().stroke(mood.rainAudioMuted ? mood.strokeStrong : Color.white.opacity(0.25), lineWidth: 1)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(mood.rainIntensity == .off)
                    .opacity(mood.rainIntensity == .off ? 0.45 : 1)

                    if !mood.rainAudioMuted && mood.rainIntensity != .off {
                        StudioSlider(value: $mood.rainVolume, range: 0.0...1.0)
                        Text("\(Int((mood.rainVolume * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.dim)
                            .frame(width: 30, alignment: .trailing)
                    } else {
                        Spacer()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 292)
        .background(
            ZStack {
                Color(red: 0.06, green: 0.06, blue: 0.10)
                mood.surface
            }
        )
    }

    private func presetRow(_ presets: [ThemeMoodPreset]) -> some View {
        HStack(spacing: 6) {
            ForEach(presets) { preset in
                let isSelected = mood.activePreset == preset
                Button(action: { self.mood.applyPreset(preset) }) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(preset.swatchColor)
                            .frame(width: 7, height: 7)
                            .shadow(color: preset.swatchColor.opacity(0.8), radius: 2, x: 0, y: 0)
                        Text(preset.title)
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                            .foregroundColor(isSelected ? Theme.ink : Theme.dim)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? preset.swatchColor.opacity(0.22) : mood.surfaceWell)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isSelected ? preset.swatchColor.opacity(0.85) : mood.stroke, lineWidth: 1)
                    )
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }
}

/// Draggable 360° rotary color dial with a brushed DJ jog-wheel center and glowing thumb.
private struct ColorWheelDial: View {
    @Binding var hueDegrees: Double
    @ObservedObject var mood: ThemeMoodStore

    private static let spectrum: [Color] = (0...12).map { i in
        Color(hue: Double(i) / 12.0, saturation: 0.82, brightness: 0.96)
    }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: size / 2, y: size / 2)
            let ringRadius = size * 0.41
            let angleRad = hueDegrees * .pi / 180.0
            let thumbX = center.x + CGFloat(cos(angleRad)) * ringRadius
            let thumbY = center.y + CGFloat(sin(angleRad)) * ringRadius

            ZStack {
                // Soft ambient glow behind the dial
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [mood.accent.opacity(0.32), Color.clear]),
                            center: .center,
                            startRadius: 10,
                            endRadius: size * 0.54
                        )
                    )

                // Outer 360° color wheel track
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: ColorWheelDial.spectrum),
                            center: .center
                        ),
                        lineWidth: 16
                    )
                    .padding(6)

                // Subtle rim bezel
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
                    .padding(6)

                // Inner DJ rotary knob platter
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [
                                Color(red: 0.16, green: 0.15, blue: 0.21),
                                Color(red: 0.06, green: 0.06, blue: 0.09),
                            ]),
                            center: .center,
                            startRadius: 4,
                            endRadius: size * 0.30
                        )
                    )
                    .frame(width: size * 0.58, height: size * 0.58)
                    .overlay(
                        Circle()
                            .stroke(mood.accentGold.opacity(0.35), lineWidth: 1)
                    )

                // Center readout inside the jog wheel
                VStack(spacing: 2) {
                    Circle()
                        .fill(mood.accent)
                        .frame(width: 14, height: 14)
                        .shadow(color: mood.accent.opacity(0.9), radius: 6, x: 0, y: 0)
                    Text(String(format: "%.0f°", hueDegrees))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(Theme.ink)
                    Text("DIAL")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(Theme.faint)
                }

                // Glowing draggable thumb on the color ring
                Circle()
                    .fill(mood.accent)
                    .frame(width: 20, height: 20)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                    .shadow(color: Color.black.opacity(0.55), radius: 4, x: 0, y: 2)
                    .position(x: thumbX, y: thumbY)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = Double(value.location.x - center.x)
                        let dy = Double(value.location.y - center.y)
                        guard dx * dx + dy * dy > 16 else { return }
                        var deg = atan2(dy, dx) * 180.0 / .pi
                        if deg < 0 { deg += 360.0 }
                        self.hueDegrees = deg
                    }
            )
        }
    }
}
