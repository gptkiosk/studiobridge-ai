import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Unified Stem Browser sheet:
/// 1. Import Stem Pack / .zip (works with Karaoke-Version, Tracklib, Splice, Loopcloud, Maschine)
/// 2. Local Stem Library (browse your Splice, Loopcloud, Maschine, or custom folder)
/// 3. Freesound.org (BYOK free Creative Commons loops & stems)
struct StemBrowserSheet: View {
    @ObservedObject var library: StemLibrarySession
    @ObservedObject var hub: AudioHub
    let projectFolder: URL?
    let onOpenSettings: () -> Void
    @Binding var isPresented: Bool

    @State private var mode = Mode.importPack
    @State private var localFilter = ""
    @State private var isDropTargeted = false

    enum Mode: Hashable {
        case importPack, localLibrary, freesound
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                HStack(spacing: 9) {
                    StudioBridgeMark(size: 24)
                    Text("Stem Library & Importer")
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .foregroundColor(Theme.ink)
                }
                Spacer()
                Button("Done") { self.isPresented = false }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Theme.surface)

            StudioDivider()

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    StudioSegmented(
                        selection: $mode,
                        items: [
                            StudioSegmented.Item(.importPack, "Import Pack / ZIP", icon: "archivebox.fill"),
                            StudioSegmented.Item(.localLibrary, "Local Library", icon: "folder.fill"),
                            StudioSegmented.Item(.freesound, "Freesound (Free)", icon: "globe"),
                        ]
                    )
                    .frame(width: 440)
                    Spacer()
                    if library.isWorking {
                        ProgressView().controlSize(.small)
                    }
                }

                if mode == .importPack {
                    importPackTab
                } else if mode == .localLibrary {
                    localLibraryTab
                } else {
                    freesoundTab
                }

                statusFooter
            }
            .padding(18)
        }
        .frame(width: 700, height: 540)
        .background(Theme.background)
        .buttonStyle(SoftButtonStyle())
        .accentColor(Theme.accent)
        .foregroundColor(Theme.ink)
    }

    // MARK: Tab 1 — Import Stem Pack / .zip

    private var importPackTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 12) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 34))
                    .foregroundColor(isDropTargeted ? Theme.accentGold : Theme.accent)
                Text("Drop a stem folder or .zip pack here")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Theme.ink)
                Text("Works with downloads from Karaoke-Version, Tracklib, Splice, Loopcloud, ccMixter, or Maschine / Ableton stem exports.")
                    .font(.system(size: 12.5))
                    .foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                HStack(spacing: 10) {
                    Button(action: { self.choosePack(allowFolders: true) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus")
                            Text("Choose Folder or .zip…").font(.system(size: 13, weight: .bold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(library.isWorking)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceWell))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isDropTargeted ? Theme.accentGold : Theme.strokeStrong,
                            style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.25, dash: [6, 4]))
            )
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url = url else { return }
                    DispatchQueue.main.async {
                        self.library.importPack(from: url, into: self.projectFolder)
                    }
                }
                return true
            }

            Card {
                VStack(alignment: .leading, spacing: 5) {
                    Text("AUTOMATIC SORTING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundColor(Theme.accentGold)
                    Text("Vocals go to the Vocals row · Drums & Bass go to Bass / drums / loop · Guitars, Piano & Keys go to Backing track with individual mute chips. BPM and Key in filenames are applied automatically.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func choosePack(allowFolders: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = allowFolders
        panel.canChooseFiles = true
        panel.allowedContentTypes = [UTType.zip, UTType.folder]
        panel.message = "Choose a folder of audio stems or a .zip stem pack."
        if panel.runModal() == .OK, let url = panel.url {
            library.importPack(from: url, into: projectFolder)
        }
    }

    // MARK: Tab 2 — Local Library (Splice, Loopcloud, Maschine, custom folder)

    private var localLibraryTab: some View {
        let filtered = library.localEntries.filter { entry in
            localFilter.trimmingCharacters(in: .whitespaces).isEmpty
                || entry.name.localizedCaseInsensitiveContains(localFilter)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StudioTextField(placeholder: "Filter stems or packs…", text: $localFilter, icon: "magnifyingglass")
                Button("Choose folder…") { self.chooseLibraryFolder() }
                Button(action: { self.library.refreshLocalLibrary() }) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Rescan folder")
            }

            if library.libraryFolder.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 32))
                        .foregroundColor(Theme.accent.opacity(0.6))
                    Text("Connect your local stem folder")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text("Point StudioBridge at your Splice, Loopcloud, Maschine Exports, or Downloads folder to pull stems straight into your Mix deck.")
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.dim)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                    HStack(spacing: 8) {
                        ForEach(StemLibrary.suggestedLocalFolders(), id: \.self) { folder in
                            Button("Use \(folder.lastPathComponent)") {
                                self.library.setLibraryFolder(folder.path)
                            }
                        }
                        Button("Browse…") { self.chooseLibraryFolder() }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            } else {
                HStack {
                    Text(library.libraryFolder)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(filtered.count) items")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.faint)
                }

                if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Text("No audio stems or .zip packs found here.")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(filtered) { entry in
                                self.localEntryRow(entry)
                            }
                        }
                        .padding(8)
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                }
            }
        }
    }

    private func localEntryRow(_ entry: LocalStemEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: iconFor(entry.kind))
                .font(.system(size: 13))
                .foregroundColor(Theme.accentGold)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                Text(subtitleFor(entry.kind))
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
            }
            Spacer()
            switch entry.kind {
            case .pack, .zip:
                Button("Import Pack") {
                    self.library.importPack(from: entry.url, into: self.projectFolder)
                }
                .disabled(library.isWorking)
            case let .audioFile(suggested):
                Button("Swap → \(suggested.title)") {
                    self.hub.addLayer(entry.url, into: suggested.rawValue, muteExisting: true)
                }
                Menu {
                    Button("Swap into Backing track (keep current)") { self.hub.addLayer(entry.url, into: StemKind.backing.rawValue, muteExisting: true) }
                    Button("Swap into Bass / drums / loop (keep current)") { self.hub.addLayer(entry.url, into: StemKind.rhythm.rawValue, muteExisting: true) }
                    Button("Swap into Vocals (keep current)") { self.hub.addLayer(entry.url, into: StemKind.vocals.rawValue, muteExisting: true) }
                    Divider()
                    Button("Replace Backing track") { self.hub.load(entry.url, into: StemKind.backing.rawValue) }
                    Button("Replace Bass / drums / loop") { self.hub.load(entry.url, into: StemKind.rhythm.rawValue) }
                    Button("Replace Vocals") { self.hub.load(entry.url, into: StemKind.vocals.rawValue) }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundColor(Theme.dim)
                        .frame(width: 22, height: 22)
                }
                .menuStyle(BorderlessButtonMenuStyle())
                .frame(width: 26)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 0.75))
    }

    private func iconFor(_ kind: LocalStemEntry.Kind) -> String {
        switch kind {
        case .pack: return "folder.fill"
        case .zip: return "archivebox.fill"
        case .audioFile: return "waveform"
        }
    }

    private func subtitleFor(_ kind: LocalStemEntry.Kind) -> String {
        switch kind {
        case let .pack(count): return "Stem pack folder · \(count) audio tracks"
        case .zip: return "ZIP stem pack"
        case let .audioFile(stem): return "Audio file · detected as \(stem.title)"
        }
    }

    private func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose your local stems folder (Splice, Loopcloud, Maschine, or Downloads)."
        if panel.runModal() == .OK, let url = panel.url {
            library.setLibraryFolder(url.path)
        }
    }

    // MARK: Tab 3 — Freesound.org (BYOK Creative Commons)

    private var freesoundTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !library.hasFreesoundKey {
                VStack(spacing: 10) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 30))
                        .foregroundColor(Theme.warn)
                    Text("Connect Freesound.org (Free BYOK)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text("Freesound offers thousands of free Creative Commons drum loops, basslines, acoustic guitars, and vocal stems. Get a free API key at freesound.org/apiv2/apply and save it in Studio Settings.")
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.dim)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    HStack(spacing: 10) {
                        Button("Get Free Key at freesound.org") {
                            if let url = URL(string: "https://freesound.org/apiv2/apply/") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Button("Open Studio Settings") {
                            self.isPresented = false
                            self.onOpenSettings()
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            } else {
                HStack(spacing: 8) {
                    StudioTextField(
                        placeholder: "Search free loops & stems (e.g. \"94 bpm drum loop\", \"acoustic guitar\")",
                        text: $library.freesoundQuery,
                        icon: "magnifyingglass",
                        onCommit: { self.library.searchFreesound() }
                    )
                    Button("Search") { self.library.searchFreesound() }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(library.isWorking)
                }

                if library.freesoundResults.isEmpty {
                    VStack(spacing: 6) {
                        Text("Search Freesound.org for Creative Commons loops, drum breaks, basslines, or vocals.")
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(library.freesoundResults) { item in
                                HStack(spacing: 10) {
                                    Image(systemName: "waveform")
                                        .foregroundColor(Theme.accentGold)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(Theme.ink)
                                            .lineLimit(1)
                                        Text("\(DeckMath.timeText(item.duration)) · by \(item.username) · \(item.shortLicense)")
                                            .font(.system(size: 11))
                                            .foregroundColor(Theme.dim)
                                    }
                                    Spacer()
                                    Menu {
                                        Button("Load into Backing track") {
                                            self.library.downloadFreesound(item, into: StemKind.backing.rawValue, projectFolder: self.projectFolder)
                                        }
                                        Button("Load into Bass / drums / loop") {
                                            self.library.downloadFreesound(item, into: StemKind.rhythm.rawValue, projectFolder: self.projectFolder)
                                        }
                                        Button("Load into Vocals") {
                                            self.library.downloadFreesound(item, into: StemKind.vocals.rawValue, projectFolder: self.projectFolder)
                                        }
                                    } label: {
                                        Text("Load into…")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(Theme.ink)
                                    }
                                    .menuStyle(BorderlessButtonMenuStyle())
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surfaceRaised))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.strokeStrong, lineWidth: 1))
                                    .frame(width: 96)
                                    .disabled(library.isWorking || item.previewURL == nil)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 0.75))
                            }
                        }
                        .padding(8)
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                }
            }
        }
    }

    // MARK: Status footer

    private var statusFooter: some View {
        HStack {
            switch library.status {
            case .idle:
                StatusText(kind: .idle, text: "Added stems preserve your existing track as a switchable chip on the Mix tab for instant A/B swapping.")
            case let .working(text):
                StatusText(kind: .working, text: text)
            case let .failed(text):
                StatusText(kind: .failed, text: text)
            case let .done(text):
                StatusText(kind: .done, text: text)
            }
            Spacer()
        }
    }
}
