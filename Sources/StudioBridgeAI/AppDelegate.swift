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
    private let stemLibrary: StemLibrarySession
    private let voiceToStem: VoiceToStemSession
    private var folderLink: AnyCancellable?
    private var lyricsLink: AnyCancellable?
    private var clockLink: AnyCancellable?
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private var showHideItem: NSMenuItem?
    private var keepOnTopItem: NSMenuItem?
    private var keyMonitor: Any?

    private static let keepOnTopKey = "console.keepOnTop"

    override init() {
        let config = AppConfig.load()
        bridge = BridgeController(config: config)
        hub = AudioHub(settings: config.deck, mixerMatches: config.mixerNameMatches)
        session = SongSession(settings: config.song)
        prompter = Teleprompter(beatsPerLine: config.song.beatsPerLine)
        chords = ChordPlayer(midi: bridge.midi)
        splitter = SplitterSession(settings: config.splitter, archiveRoot: StemLibrary.defaultStemsRoot)
        recording = RecordingSession(hub: hub)
        coach = CoachSession(session: session)
        stemLibrary = StemLibrarySession(settings: config.stemLibrary)
        voiceToStem = VoiceToStemSession()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [AppDelegate.keepOnTopKey: false])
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
        // With audio in the deck (or recorded parts), the words follow the music smoothly.
        clockLink = hub.clock.$position.sink { [weak self] position in
            guard let self = self, self.hub.duration > 0 || self.hub.isPlaying else { return }
            self.prompter.follow(position: position)
        }
        // One-way: recordings belong to whichever song is open.
        folderLink = session.$projectFolder.sink { [weak self] folder in
            self?.recording.setFolder(folder)
            self?.coach.setFolder(folder)
        }
        // The coach plays through the same kit and piano as the user, and lights the pads.
        coach.tempo = { [weak self] in self?.hub.bpm ?? 100 }
        recording.songKey = { [weak self] in self?.bridge.config.key ?? MusicalKey() }
        hub.songKeyProvider = { [weak self] in self?.bridge.config.key ?? MusicalKey() }
        coach.onDrum = { [weak self] pad, velocity in self?.hub.hitDrum(pad: pad, velocity: velocity) }
        coach.onPiano = { [weak self] message in self?.bridge.midi.sendToPiano(message) }
        coach.onPads = { [weak self] pads in self?.bridge.lightPads(pads) }
        bridge.onDrumHit = { [weak self] pad, velocity in
            self?.hub.hitDrum(pad: pad, velocity: velocity)
        }
        session.restore()
        bridge.link(splitter: splitter, hub: hub, teleprompter: prompter)
        bridge.link(stemLibrary: stemLibrary, hub: hub)
        splitter.onArchiveUpdated = { [weak self] in
            self?.stemLibrary.refreshLocalLibrary()
        }
        voiceToStem.onArchiveUpdated = { [weak self] in
            self?.stemLibrary.refreshLocalLibrary()
        }
        splitter.importSetup(from: AppConfig.defaultURL.deletingLastPathComponent().appendingPathComponent("splitter-setup.json"))
        bridge.start()
        installTransportShortcuts()
        showConsole()
    }

    /// Hands-free keyboard shortcuts (Space = play/pause, R = record/stop, Left/Right = skip 10s).
    /// Yields automatically whenever a text box or lyric editor has focus, or when tapping lyrics.
    private func installTransportShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard mods.isEmpty else { return event }
            if let responder = self.window?.firstResponder, responder is NSTextView {
                return event
            }
            if self.window?.attachedSheet != nil {
                return event
            }
            switch event.keyCode {
            case 49: // Space
                if self.prompter.isTapping { return event }
                if self.hub.canPlay || !self.hub.extras.isEmpty {
                    self.hub.togglePlay()
                    return nil
                }
            case 15: // R
                if self.recording.canRecord {
                    self.recording.toggleRecording()
                    return nil
                }
            case 123: // Left arrow
                if self.hub.duration > 0 {
                    self.hub.skip(by: -10)
                    return nil
                }
            case 124: // Right arrow
                if self.hub.duration > 0 {
                    self.hub.skip(by: 10)
                    return nil
                }
            default:
                break
            }
            return event
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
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
        let icon = makeMenuBarIcon()
        icon.isTemplate = true
        item.button?.image = icon
        item.button?.image?.accessibilityDescription = "StudioBridge AI"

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

    /// Draws the StudioBridge arch-and-pillars silhouette as a crisp template menu bar icon.
    private func makeMenuBarIcon() -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Bridge arch
            let arch = NSBezierPath()
            arch.lineWidth = 1.8
            arch.lineCapStyle = .round
            arch.move(to: NSPoint(x: 2.0, y: 4.5))
            arch.curve(
                to: NSPoint(x: 18.0, y: 4.5),
                controlPoint1: NSPoint(x: 6.5, y: 17.5),
                controlPoint2: NSPoint(x: 13.5, y: 17.5)
            )
            arch.stroke()

            // Five soundwave pillars beneath the arch
            let pillars: [(CGFloat, CGFloat)] = [
                (5.2, 4.2), (7.6, 6.8), (10.0, 8.0), (12.4, 6.8), (14.8, 4.2),
            ]
            for (cx, h) in pillars {
                let bar = NSBezierPath(
                    roundedRect: NSRect(x: cx - 0.75, y: 4.5, width: 1.5, height: h),
                    xRadius: 0.75, yRadius: 0.75
                )
                bar.fill()
            }

            // Deck line
            let deck = NSBezierPath(roundedRect: NSRect(x: 2.0, y: 2.2, width: 16.0, height: 1.4), xRadius: 0.7, yRadius: 0.7)
            deck.fill()
            return true
        }
        image.isTemplate = true
        return image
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
        window.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.072, blue: 0.065, alpha: 1)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = NSSize(width: 900, height: 660)
        window.contentView = NSHostingView(rootView: ConsoleView(bridge: bridge, hub: hub, session: session, prompter: prompter, chords: chords, splitter: splitter, recording: recording, coach: coach, stemLibrary: stemLibrary, voiceToStem: voiceToStem))
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("StudioBridgeConsole3")
        self.window = window
        applyWindowLevel()
    }

    private var keepOnTop: Bool {
        return UserDefaults.standard.bool(forKey: AppDelegate.keepOnTopKey)
    }

    /// Floating keeps the console above Ableton Live while the user plays (disabled in Full Screen so Spaces swiping works).
    private func applyWindowLevel() {
        let isFullScreen = window?.styleMask.contains(.fullScreen) == true
        window?.level = (keepOnTop && !isFullScreen) ? .floating : .normal
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        window?.level = .normal
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        applyWindowLevel()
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

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let fullScreenItem = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreenItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreenItem)
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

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
