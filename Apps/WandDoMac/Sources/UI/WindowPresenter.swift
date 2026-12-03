import AppKit
import SwiftUI

/// 開啟設定視窗。MenuBar App（LSUIElement）預設不會有前景視窗，需要主動 activate。
@MainActor
final class WindowPresenter {
    private var settingsWindow: NSWindow?

    func showSettings(model: AppModel) {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "WandDo 權限與設定"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
