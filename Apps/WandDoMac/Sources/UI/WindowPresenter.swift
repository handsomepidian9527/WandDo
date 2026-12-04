import AppKit
import SwiftUI

/// 主控台視窗。關閉視窗後 App 仍常駐（選單列與 Dock），再次點擊 Dock 或選單即可叫回。
@MainActor
final class WindowPresenter {
    private var consoleWindow: NSWindow?

    func showConsole(model: AppModel) {
        if consoleWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 780),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "WandDo 主控台"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: ConsoleView(model: model))
            window.setContentSize(NSSize(width: 640, height: 780))
            window.center()
            consoleWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        consoleWindow?.makeKeyAndOrderFront(nil)
    }
}
