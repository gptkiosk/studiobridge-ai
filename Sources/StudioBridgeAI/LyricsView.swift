import StudioBridgeCore
import SwiftUI

/// Lyrics editor on the left, large teleprompter on the right.
struct LyricsView: View {
    @ObservedObject var session: SongSession
    @ObservedObject var prompter: Teleprompter
    @ObservedObject var hub: AudioHub

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Edit lyrics").font(.headline)
                    TextEditor(text: Binding(get: { self.session.lyrics }, set: { self.session.setLyrics($0) }))
                        .font(.system(size: 13))
                        .frame(maxHeight: .infinity)
                    Text("Start a section with a line like [Verse 1] or [Chorus].")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: 290)

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    controls
                    sectionPills
                    lines
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button(action: { self.prompter.setScrolling(!self.prompter.isScrolling) }) {
                HStack(spacing: 5) {
                    Image(systemName: prompter.isScrolling ? "pause.fill" : "play.fill")
                    Text(prompter.isScrolling ? "Stop scroll" : "Start scroll")
                }
            }
            .disabled(prompter.sheet.lines.isEmpty)
            .help("Pad 4 does the same")
            Stepper(value: Binding(get: { self.prompter.beatsPerLine }, set: { self.prompter.setBeatsPerLine($0) }), in: 1...32) {
                Text("\(prompter.beatsPerLine) beats per line")
            }
            Text("at \(hub.bpm) BPM")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.secondary)
            Spacer()
        }
    }

    private var sectionPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(prompter.sheet.sections) { section in
                    Button(action: { self.prompter.jump(toSection: section.id) }) {
                        Text(section.name)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(self.isCurrent(section) ? Color.accentColor : Color.gray.opacity(0.25)))
                            .foregroundColor(self.isCurrent(section) ? .white : .primary)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(section.firstLine == nil)
                }
            }
        }
    }

    private func isCurrent(_ section: LyricSheet.SectionMark) -> Bool {
        guard let line = prompter.currentLine, prompter.sheet.lines.indices.contains(line) else { return false }
        return prompter.sheet.lines[line].section == section.id
    }

    private var lines: some View {
        Group {
            if prompter.sheet.lines.isEmpty {
                Text("No lyrics yet. Create a song idea on the Song tab, or type your own on the left.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(prompter.sheet.lines) { line in
                                VStack(alignment: .leading, spacing: 4) {
                                    if self.prompter.sheet.sections[line.section].firstLine == line.id {
                                        Text(self.prompter.sheet.sections[line.section].name.uppercased())
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.accentColor)
                                            .padding(.top, 8)
                                    }
                                    Text(line.text)
                                        .font(.system(size: self.prompter.currentLine == line.id ? 30 : 22,
                                                      weight: self.prompter.currentLine == line.id ? .bold : .regular))
                                        .foregroundColor(self.prompter.currentLine == line.id ? .primary : .secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { self.prompter.jump(toLine: line.id) }
                                .id(line.id)
                            }
                        }
                        .padding(.bottom, 120)
                    }
                    .onChange(of: prompter.currentLine) { line in
                        guard let line = line else { return }
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(line, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
