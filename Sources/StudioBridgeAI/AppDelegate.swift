import AppKit
import Combine
import StudioBridgeCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let bridge: BridgeController
    private let hub: AudioHub
    private let session: SongSession
    private let prompter: Teleprompter
    private let chords: ChordPlayer
    private let splitter: SplitterSession
    private let recording: RecordingSession
    private let coach: CoachSession
    private var folderLink: AnyCancellable?
    private var lyricsLink: AnyCancellable?
    private var clockLink: AnyCancellable?
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private var showHideItem: NSMenuItem?
    private var keepOnTopItem: NSMenuItem?

    private static let keepOnTopKey = "console.keepOnTop"

    override init() {
        let config = AppConfig.load()
        bridge = BridgeController(config: config)
        hub = AudioHub(settings: config.deck, mixerMatches: config.mixerNameMatches)
        session = SongSession(settings: config.song)
        prompter = Teleprompter(beatsPerLine: config.song.beatsPerLine)
        chords = ChordPlayer(midi: bridge.midi)
        splitter = SplitterSession(settings: config.splitter)
        recording = RecordingSession(hub: hub)
        coach = CoachSession(session: session)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [AppDelegate.keepOnTopKey: true])
        buildMainMenu()
        buildStatusItem()
        buildWindow()
        bridge.link(to: hub)
        bridge.link(session: session, teleprompter: prompter, hub: hub)
        // One-way: the teleprompter shows whatever the lyrics currently are.
        lyricsLink = session.$lyrics.sink { [weak self] text in
            guard let self = self else { return }
            self.prompter.setText(text)
            if let saved = self.session.storedTimings(for: self.prompter.sheet.lines.map { $0.text }) {
                self.prompter.setTimings(saved)
            }
        }
        // With audio in the deck, the words follow the music: rewind the song and they rewind too.
        clockLink = hub.clock.$position.sink { [weak self] position in
            guard let self = self, self.hub.duration > 0 else { return }
            self.prompter.follow(position: position)
        }
        // One-way: recordings belong to whichever song is open.
        folderLink = session.$projectFolder.sink { [weak self] folder in
            self?.recording.setFolder(folder)
            self?.coach.setFolder(folder)
        }
        // The coach plays through the same kit and piano as the user, and lights the pads.
        coach.tempo = { [weak self] in self?.hub.bpm ?? 100 }
        coach.onDrum = { [weak self] pad, velocity in self?.hub.hitDrum(pad: pad, velocity: velocity) }
        coach.onPiano = { [weak self] message in self?.bridge.midi.sendToPiano(message) }
        coach.onPads = { [weak self] pads in self?.bridge.lightPads(pads) }
        bridge.onDrumHit = { [weak self] pad, velocity in
            self?.hub.hitDrum(pad: pad, velocity: velocity)
        }
        session.restore()
        bridge.link(splitter: splitter, hub: hub, teleprompter: prompter)
        splitter.importSetup(from: AppConfig.defaultURL.deletingLastPathComponent().appendingPathComponent("splitter-setup.json"))
        bridge.start()
        showConsole()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coach.stop()
        chords.stop()
        session.flush()
        hub.shutDown()
        bridge.stop()
    }

    // Closing the console leaves the menu bar item (and the MIDI bridge) running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showConsole()
        return true
    }

    // MARK: Menu bar item

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "pianokeys", accessibilityDescription: "StudioBridge AI") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "SB"
        }

        let menu = NSMenu()
        let showHide = NSMenuItem(title: "Show Console", action: #selector(toggleConsole), keyEquivalent: "")
        showHide.target = self
        menu.addItem(showHide)
        let keepOnTop = NSMenuItem(title: "Keep Console on Top", action: #selector(toggleKeepOnTop), keyEquivalent: "")
        keepOnTop.target = self
        menu.addItem(keepOnTop)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit StudioBridge AI", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        item.menu = menu

        statusItem = item
        showHideItem = showHide
        keepOnTopItem = keepOnTop
    }

    // MARK: Console window

    private func buildWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "StudioBridge AI"
        // A dark, edge-to-edge surface: the content draws under a transparent title bar.
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(calibratedRed: 0.05, green: 0.05, blue: 0.09, alpha: 1)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 900, height: 660)
        window.contentView = NSHostingView(rootView: ConsoleView(bridge: bridge, hub: hub, session: session, prompter: prompter, chords: chords, splitter: splitter, recording: recording, coach: coach))
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("StudioBridgeConsole3")
        self.window = window
        applyWindowLevel()
    }

    private var keepOnTop: Bool {
        return UserDefaults.standard.bool(forKey: AppDelegate.keepOnTopKey)
    }

    /// Floating keeps the console above Ableton Live while the user plays.
    private func applyWindowLevel() {
        window?.level = keepOnTop ? .floating : .normal
    }

    private func showConsole() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleConsole() {
        if window?.isVisible == true {
            window?.orderOut(nil)
        } else {
            showConsole()
        }
    }

    @objc private func toggleKeepOnTop() {
        UserDefaults.standard.set(!keepOnTop, forKey: AppDelegate.keepOnTopKey)
        applyWindowLevel()
    }

    // MARK: Main menu

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "About StudioBridge AI", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Hide StudioBridge AI", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem(title: "Quit StudioBridge AI", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        // Standard editing commands, so text fields added in later phases support copy and paste.
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        showHideItem?.title = window?.isVisible == true ? "Hide Console" : "Show Console"
        keepOnTopItem?.state = keepOnTop ? .on : .off
    }
}
