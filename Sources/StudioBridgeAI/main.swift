import AppKit

// Documentation pictures and the CI layout check: render every screen and exit.
if let folder = ScreenshotMode.folder(from: CommandLine.arguments) {
    ScreenshotMode.run(into: folder)
}

// A plain AppKit entry point (no @main / SwiftUI App) so the menu bar item and the floating
// console window behave the same on macOS 11 as on current releases.
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()
