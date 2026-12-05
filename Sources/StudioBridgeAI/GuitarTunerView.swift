import StudioBridgeCore
import SwiftUI

/// Live guitar & vocal tuner strip driven by `MicLevels.tuner` (Yamaha MG10XU Ch 3 guitar / Ch 1–2 mics).
/// macOS 11 compatible SwiftUI.
struct GuitarTunerStrip: View {
    @ObservedObject var levels: MicLevels
    let active: Bool

    var body: some View {
        let reading = active ? levels.tuner : nil
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "guitars.fill")
                        .font(.system(size: 11))
                        .foregroundColor(reading != nil ? Theme.accentGold : Theme.faint)
                    Text("GUITAR TUNER")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.0)
                        .foregroundColor(Theme.faint)
                }

                // Standard 6-string guitar badges (E A D G B e)
                HStack(spacing: 4) {
                    ForEach(TunerReading.guitarStrings, id: \.midi) { str in
                        let matched = reading?.midiNote == str.midi
                        Text(str.label)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(matched ? Theme.inkOnAccent : Theme.dim)
                            .frame(width: 20, height: 18)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(matched ? (reading?.inTune == true ? Theme.good : Theme.accentGold) : Theme.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .stroke(matched ? Color.clear : Theme.stroke, lineWidth: 1)
                            )
                    }
                }

                Spacer(minLength: 4)

                if let r = reading {
                    HStack(spacing: 6) {
                        Text(r.noteName)
                            .font(.system(size: 14, weight: .heavy, design: .monospaced))
                            .foregroundColor(r.inTune ? Theme.good : Theme.accentGold)
                        Text(String(format: "%.1f Hz", r.frequency))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Theme.faint)
                        Text(r.inTune ? "In tune" : (r.cents < 0 ? "\(r.cents)¢ flat" : "+\(r.cents)¢ sharp"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(r.inTune ? Theme.good : Theme.warn)
                    }
                } else {
                    Text(active ? "Pluck a string (Port 3)…" : "Turn on mixer levels to tune")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.faint)
                }
            }

            // Center-zero tuning needle bar
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let center = width * 0.5
                let offsetFrac = reading.map { Double($0.cents) / 50.0 } ?? 0
                let needleX = center + CGFloat(offsetFrac) * (width * 0.44)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Theme.surface)
                    // Center target zone
                    Rectangle()
                        .fill(Theme.good.opacity(0.28))
                        .frame(width: 16, height: 6)
                        .offset(x: center - 8)
                    Rectangle()
                        .fill(Theme.strokeStrong)
                        .frame(width: 1, height: 8)
                        .offset(x: center - 0.5)
                    if let r = reading {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(r.inTune ? Theme.good : Theme.accentGold)
                            .frame(width: 6, height: 10)
                            .offset(x: min(max(needleX - 3, 0), width - 6))
                    }
                }
            }
            .frame(height: 10)
        }
    }
}
