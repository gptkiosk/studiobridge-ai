import AppKit
import StudioBridgeCore
import SwiftUI

/// One-time studio setup: OpenRouter account, Yamaha mixer audio routing,
/// local stem splitter, and Ableton Live MIDI diagnostics.
/// Keeps technical configuration out of the main creative screens.
struct StudioSettingsSheet: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var midi: MIDIManager
    @ObservedObject var hub: AudioHub
    @ObservedObject var session: SongSession
    @ObservedObject var splitter: SplitterSession
    @ObservedObject var stemLibrary: StemLibrarySession
    @Binding var isPresented: Bool

    @State private var keyEntry = ""
    @State private var freesoundKeyEntry = ""
    @State private var showModels = false
    @State private var splitterAddress = ""
    @State private var splitterSecret = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 9) {
                    StudioBridgeMark(size: 24)
                    Text("Studio Settings")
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

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    openRouterSection
                    audioSection
                    splitterSection
                    stemLibrarySection
                    abletonSection
                }
                .padding(18)
            }
        }
        .frame(width: 640, height: 560)
        .background(Theme.background)
        .buttonStyle(SoftButtonStyle())
        .accentColor(Theme.accent)
        .foregroundColor(Theme.ink)
        .onAppear {
            self.splitterAddress = self.splitter.address
            self.splitterSecret = ""
        }
    }

    // MARK: OpenRouter

    private var openRouterSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("AI SONGWRITING (OPENROUTER)")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.1)
                        .foregroundColor(Theme.accentGold)
                    Spacer()
                    if session.hasKey {
                        HStack(spacing: 6) {
                            Circle().fill(Theme.good).frame(width: 7, height: 7)
                            Text("Key saved in Keychain")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Theme.dim)
                        }
                    }
                }

                if session.hasKey {
                    HStack(spacing: 10) {
                        Text("Text model")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(Theme.dim)
                        modelPickerButton
                        Spacer()
                        Button("Remove key") { self.session.removeKey() }
                    }
                    Text("\"openrouter/free\" automatically picks a free model for song ideas, lyrics, and coaching.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.faint)
                } else {
                    HStack(spacing: 10) {
                        Button(action: {
                            self.session.signInWithOpenRouter { url in NSWorkspace.shared.open(url) }
                        }) {
                            HStack(spacing: 6) {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                                Text("Sign in with OpenRouter").font(.system(size: 12.5, weight: .bold))
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(session.isWorking)
                        Text("Opens openrouter.ai in your browser. Stored only in your Mac's Keychain.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Text("or")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.faint)
                        StudioSecureField(placeholder: "paste an OpenRouter API key", text: $keyEntry, onCommit: { self.saveKey() })
                        Button("Save key") { self.saveKey() }
                            .disabled(keyEntry.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private var modelPickerButton: some View {
        Button(action: {
            self.session.loadModels()
            self.showModels = true
        }) {
            HStack(spacing: 8) {
                Text(session.model)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.accentGold.opacity(0.85))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 210, maxWidth: 260, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.surfaceWell))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).stroke(Theme.strokeStrong, lineWidth: 1))
        }
        .buttonStyle(PlainButtonStyle())
        .popover(isPresented: $showModels, arrowEdge: .bottom) {
            ModelPicker(session: self.session, isPresented: self.$showModels)
        }
    }

    private func saveKey() {
        session.saveKey(keyEntry)
        keyEntry = ""
    }

    // MARK: Audio & Mixer

    private var audioSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("YAMAHA MIXER & AUDIO ROUTING")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.1)
                    .foregroundColor(Theme.accentGold)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Plays through (Output)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Theme.dim)
                        deviceDropdown(
                            choice: hub.outputChoice,
                            automatic: hub.resolvedOutputName,
                            names: hub.devices.filter { $0.outputChannels > 0 }.map { $0.name },
                            set: { self.hub.setOutputDevice($0) }
                        )
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Records from (Mic / Guitar Input)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Theme.dim)
                        deviceDropdown(
                            choice: hub.inputChoice,
                            automatic: hub.resolvedInputName,
                            names: hub.devices.filter { $0.inputChannels > 0 }.map { $0.name },
                            set: { self.hub.setInputDevice($0) }
                        )
                    }
                }
            }
        }
    }

    private func deviceDropdown(choice: String, automatic: String, names: [String], set: @escaping (String) -> Void) -> some View {
        var options = [StudioDropdown<String>.Option(value: "", label: "Automatic (\(automatic))")]
        for name in names {
            options.append(StudioDropdown.Option(value: name, label: name))
        }
        return StudioDropdown(
            selection: Binding(get: { choice }, set: set),
            options: options
        )
    }

    // MARK: Stem Splitter

    private var splitterSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("LOCAL STEM SPLITTER")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.1)
                        .foregroundColor(Theme.accentGold)
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(splitter.isConfigured ? Theme.good : Theme.warn)
                            .frame(width: 7, height: 7)
                        Text(splitter.isConfigured ? "Configured" : "Not set up")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Theme.dim)
                    }
                }
                HStack(spacing: 8) {
                    StudioTextField(placeholder: "http://my-mac.local:8765", text: $splitterAddress)
                    StudioSecureField(placeholder: splitter.hasSecret ? "secret saved; type to replace" : "secret", text: $splitterSecret)
                        .frame(width: 180)
                    Button("Save") {
                        self.splitter.configure(address: self.splitterAddress, secret: self.splitterSecret)
                        self.splitterSecret = ""
                    }
                }
            }
        }
    }

    // MARK: Stem Library & Freesound (BYOK)

    private var stemLibrarySection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("STEM LIBRARY & FREESOUND (BYOK)")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.1)
                        .foregroundColor(Theme.accentGold)
                    Spacer()
                    if stemLibrary.hasFreesoundKey {
                        HStack(spacing: 6) {
                            Circle().fill(Theme.good).frame(width: 7, height: 7)
                            Text("Freesound connected")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Theme.dim)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Text("Local folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.dim)
                        .frame(width: 76, alignment: .leading)
                    Text(stemLibrary.libraryFolder.isEmpty ? "Not chosen (Splice, Loopcloud, Maschine…)" : stemLibrary.libraryFolder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(stemLibrary.libraryFolder.isEmpty ? Theme.faint : Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose…") { self.chooseStemFolder() }
                }
                StudioDivider()
                if stemLibrary.hasFreesoundKey {
                    HStack {
                        Text("Freesound.org API key is saved in your Mac's Keychain.")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.dim)
                        Spacer()
                        Button("Remove key") { self.stemLibrary.removeFreesoundKey() }
                    }
                } else {
                    HStack(spacing: 8) {
                        StudioSecureField(placeholder: "paste your free Freesound.org API key", text: $freesoundKeyEntry, onCommit: { self.saveFreesoundKey() })
                        Button("Save key") { self.saveFreesoundKey() }
                            .disabled(freesoundKeyEntry.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func chooseStemFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            stemLibrary.setLibraryFolder(url.path)
        }
    }

    private func saveFreesoundKey() {
        stemLibrary.saveFreesoundKey(freesoundKeyEntry)
        freesoundKeyEntry = ""
    }

    // MARK: Ableton & MIDI Diagnostics

    private var abletonSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("ABLETON LIVE PORTS & MIDI MONITOR")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.1)
                    .foregroundColor(Theme.accentGold)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.right.circle.fill").font(.system(size: 12)).foregroundColor(Theme.accentGold)
                        Text(midi.config.keysPortName).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundColor(Theme.ink)
                        Text("turn on Track in Ableton Preferences").font(.system(size: 11.5)).foregroundColor(Theme.dim)
                    }
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.right.circle.fill").font(.system(size: 12)).foregroundColor(Theme.accentGold)
                        Text(midi.config.controlPortName).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundColor(Theme.ink)
                        Text("turn on Remote in Ableton Preferences").font(.system(size: 11.5)).foregroundColor(Theme.dim)
                    }
                }
                StudioDivider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Live MIDI activity")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.dim)
                    if midi.events.isEmpty {
                        Text("Play a key on the Yamaha P-125 or hit a Maschine pad to verify MIDI traffic.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.faint)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(midi.events.suffix(30)) { event in
                                    HStack(spacing: 8) {
                                        Text(event.role == .piano ? "KEYS" : "PADS")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundColor(event.role == .piano ? Theme.yamahaBlue : Theme.accentGold)
                                            .frame(width: 36, alignment: .leading)
                                        Text(event.text)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(Theme.ink)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 90)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceWell))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            }
        }
    }
}
