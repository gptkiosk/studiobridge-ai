import SwiftUI

// Custom Warm Analog Studio brand mark and hardware-inspired controls.
// Every view here sticks strictly to SwiftUI as it shipped in macOS 11 (Big Sur).

// MARK: - Brand Logo

/// The StudioBridge emblem: a luminous golden bridge arch over copper soundwave pillars.
struct StudioBridgeMark: View {
    var size: CGFloat = 30
    @ObservedObject private var mood = ThemeMoodStore.shared

    private static let heights: [CGFloat] = [0.24, 0.50, 0.72, 0.84, 0.72, 0.50, 0.24]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .fill(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color(red: 0.18, green: 0.16, blue: 0.14),
                            Color(red: 0.08, green: 0.07, blue: 0.06),
                        ]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .fill(
                    RadialGradient(
                        gradient: Gradient(colors: [Theme.accent.opacity(0.32), Color.clear]),
                        center: .center,
                        startRadius: 0,
                        endRadius: size * 0.52
                    )
                )
            // Bridge arch
            BridgeArchShape()
                .stroke(
                    LinearGradient(
                        gradient: Gradient(colors: [Theme.accentGold, Theme.accent]),
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: max(1.6, size * 0.065), lineCap: .round)
                )
                .padding(.horizontal, size * 0.15)
                .padding(.top, size * 0.18)
                .padding(.bottom, size * 0.30)

            // Soundwave pillars tucked beneath the arch
            HStack(alignment: .bottom, spacing: size * 0.045) {
                ForEach(0..<StudioBridgeMark.heights.count, id: \.self) { index in
                    RoundedRectangle(cornerRadius: size * 0.03, style: .continuous)
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [Theme.accentGold, Theme.accent, Theme.accentWarm]),
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: max(1.6, size * 0.055), height: size * 0.42 * StudioBridgeMark.heights[index])
                }
            }
            .frame(height: size * 0.42, alignment: .bottom)
            .offset(y: -size * 0.01)

            // Subtle brass horizon deck line
            RoundedRectangle(cornerRadius: 1)
                .fill(Theme.accentGold.opacity(0.65))
                .frame(width: size * 0.66, height: max(1.2, size * 0.045))
                .offset(y: size * 0.26)

            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .stroke(Theme.accentGold.opacity(0.30), lineWidth: 1)
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.35), radius: 4, x: 0, y: 2)
    }
}

private struct BridgeArchShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.42)
        )
        return path
    }
}

/// Full header lockup: emblem + typographic wordmark.
struct BrandLockup: View {
    @ObservedObject private var mood = ThemeMoodStore.shared
    var body: some View {
        HStack(spacing: 9) {
            StudioBridgeMark(size: 30)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("Studio")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.ink)
                Text("Bridge")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundColor(Theme.accentGold)
            }
        }
    }
}

// MARK: - Hairline Divider

struct StudioDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.stroke)
            .frame(height: 1)
    }
}

// MARK: - Recessed Text Inputs

struct StudioTextField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String? = nil
    var onCommit: () -> Void = {}

    var body: some View {
        HStack(spacing: 7) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.faint)
            }
            TextField(placeholder, text: $text, onCommit: onCommit)
                .textFieldStyle(PlainTextFieldStyle())
                .font(.system(size: 13))
                .foregroundColor(Theme.ink)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .fill(Theme.surfaceWell)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .stroke(Theme.strokeStrong, lineWidth: 1)
        )
    }
}

struct StudioSecureField: View {
    let placeholder: String
    @Binding var text: String
    var onCommit: () -> Void = {}

    var body: some View {
        SecureField(placeholder, text: $text, onCommit: onCommit)
            .textFieldStyle(PlainTextFieldStyle())
            .font(.system(size: 13))
            .foregroundColor(Theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(Theme.surfaceWell)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .stroke(Theme.strokeStrong, lineWidth: 1)
            )
    }
}

// MARK: - Custom Dropdown Menu

/// Replaces default grey macOS Pickers with a warm hardware-styled dropdown button.
struct StudioDropdown<Selection: Hashable>: View {
    struct Option: Identifiable {
        let value: Selection
        let label: String
        var id: Selection { return value }
    }

    @Binding var selection: Selection
    let options: [Option]
    var monospaced: Bool = false
    @ObservedObject private var mood = ThemeMoodStore.shared

    private var currentLabel: String {
        for option in options {
            if option.value == selection { return option.label }
        }
        return options.first?.label ?? ""
    }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button(action: { self.selection = option.value }) {
                    if option.value == self.selection {
                        Text("✓  \(option.label)")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            Text(currentLabel)
                .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12.5, weight: .medium))
                .foregroundColor(Theme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .menuStyle(BorderlessButtonMenuStyle())
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(Theme.surfaceWell)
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
                .stroke(Theme.accentGold.opacity(0.28), lineWidth: 1)
        )
    }
}

// MARK: - Custom Segmented Control

/// Replaces default grey macOS SegmentedPickerStyle with a recessed studio switch bar.
struct StudioSegmented<Selection: Hashable>: View {
    struct Item: Identifiable {
        let value: Selection
        let title: String
        let icon: String?
        var id: Selection { return value }

        init(_ value: Selection, _ title: String, icon: String? = nil) {
            self.value = value
            self.title = title
            self.icon = icon
        }
    }

    @Binding var selection: Selection
    let items: [Item]
    @ObservedObject private var mood = ThemeMoodStore.shared

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                let active = (self.selection == item.value)
                Button(action: { self.selection = item.value }) {
                    HStack(spacing: 5) {
                        if let icon = item.icon {
                            Image(systemName: icon)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(item.title)
                            .font(.system(size: 12, weight: active ? .bold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(active ? Theme.inkOnAccent : Theme.dim)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(
                        Group {
                            if active {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Theme.warmBarGradient)
                                    .shadow(color: Theme.accent.opacity(0.32), radius: 5, x: 0, y: 1)
                            } else {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.clear)
                            }
                        }
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.surfaceWell)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Theme.stroke, lineWidth: 1)
        )
    }
}

// MARK: - Custom Studio Fader / Scrub Slider

/// Replaces default grey macOS Slider with a warm studio fader groove and tactile cap.
struct StudioSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }
    var trackHeight: CGFloat = 5
    var thumbSize: CGFloat = 14

    @Environment(\.isEnabled) private var isEnabled
    @State private var isDragging = false

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        return CGFloat((clamped - range.lowerBound) / span)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - self.thumbSize)
            let fillWidth = max(0, width * self.fraction + self.thumbSize / 2)
            let thumbX = width * self.fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.surfaceWell)
                    .frame(height: self.trackHeight)
                    .overlay(Capsule().stroke(Theme.stroke, lineWidth: 0.75))

                Capsule()
                    .fill(Theme.warmBarGradient)
                    .frame(width: min(geometry.size.width, fillWidth), height: self.trackHeight)

                Circle()
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [Theme.ink, Color(red: 0.80, green: 0.76, blue: 0.70)]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: self.thumbSize, height: self.thumbSize)
                    .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.45), radius: 2, x: 0, y: 1)
                    .offset(x: thumbX)
            }
            .frame(height: max(self.thumbSize, 18))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard self.isEnabled else { return }
                        if !self.isDragging {
                            self.isDragging = true
                            self.onEditingChanged(true)
                        }
                        let raw = (gesture.location.x - self.thumbSize / 2) / width
                        let pct = min(max(Double(raw), 0), 1)
                        self.value = self.range.lowerBound + pct * (self.range.upperBound - self.range.lowerBound)
                    }
                    .onEnded { _ in
                        guard self.isEnabled else { return }
                        self.isDragging = false
                        self.onEditingChanged(false)
                    }
            )
        }
        .frame(height: max(thumbSize, 18))
        .opacity(isEnabled ? 1 : 0.38)
    }
}

// MARK: - Custom Studio Stepper

/// Replaces default macOS Stepper with a clean hardware - / readout / + control.
struct StudioStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let label: String

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 0) {
            Button(action: { self.value = max(self.range.lowerBound, self.value - self.step) }) {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(value <= range.lowerBound ? Theme.faint : Theme.ink)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(value <= range.lowerBound)

            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.ink)
                .padding(.horizontal, 8)
                .lineLimit(1)

            Button(action: { self.value = min(self.range.upperBound, self.value + self.step) }) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(value >= range.upperBound ? Theme.faint : Theme.ink)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(value >= range.upperBound)
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .fill(Theme.surfaceWell)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .stroke(Theme.strokeStrong, lineWidth: 1)
        )
        .opacity(isEnabled ? 1 : 0.4)
    }
}

// MARK: - Custom Studio Checkbox

/// Replaces default macOS checkbox with a tactile amber-lit studio toggle.
struct StudioCheckbox: View {
    let title: String
    @Binding var isOn: Bool
    var bold: Bool = false

    var body: some View {
        Button(action: { self.isOn.toggle() }) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(isOn ? Theme.accent : Theme.surfaceWell)
                        .frame(width: 16, height: 16)
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .stroke(isOn ? Theme.accentGold.opacity(0.7) : Theme.strokeStrong, lineWidth: 1)
                        .frame(width: 16, height: 16)
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundColor(Theme.inkOnAccent)
                    }
                }
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: 12.5, weight: bold ? .semibold : .regular))
                        .foregroundColor(Theme.ink)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }
}
