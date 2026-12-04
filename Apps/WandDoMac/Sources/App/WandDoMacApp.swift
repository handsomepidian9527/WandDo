import AppKit
import SwiftUI
import WandDoCore

@main
struct WandDoMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Bindable private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: "wand.and.stars")
                .accessibilityLabel("WandDo")
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.start() }
    }

    /// 關閉主控台視窗後 App 仍常駐選單列。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 點 Dock 圖示：叫回主控台。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            let model = AppModel.shared
            model.windows.showConsole(model: model)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.stop() }
    }
}

struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Text(model.lockDescription ?? model.statusLine)
        Text(model.streamStatus)

        Button("打開主控台…") { model.windows.showConsole(model: model) }
            .keyboardShortcut("0")

        if !model.isScreenCaptureGranted {
            Button("需要螢幕錄製權限…") { model.windows.showConsole(model: model) }
                .accessibilityHint("串流副螢幕給 iPad 前必須授權")
        }

        Divider()

        Menu("串流目標顯示器") {
            Picker("串流目標顯示器", selection: $model.streamDisplayPreference) {
                Text(model.automaticLabel).tag(DisplayID?.none)
                ForEach(model.displays) { display in
                    Text(model.displayLabel(display)).tag(Optional(display.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .accessibilityLabel("串流目標顯示器")

        Divider()

        Picker("主題", selection: $model.theme) {
            ForEach(WandDoTheme.allCases, id: \.self) { theme in
                Text(theme.displayName).tag(theme)
            }
        }
        .pickerStyle(.inline)
        .accessibilityLabel("光球主題")

        Toggle("鏡頭魔杖追蹤", isOn: $model.cameraEnabled)
            .accessibilityHint("用 Mac 前置鏡頭在本機追蹤握筆的手，關閉時鏡頭綠燈立即熄滅")

        Toggle("Debug 預覽模式", isOn: $model.isDebugPreviewOn)
            .accessibilityHint("在本機用滑鼠測試光球、視窗高亮與排版，不需要連線 iPad")

        Divider()

        Menu("已信任的 iPad") {
            if model.trustedDevices.isEmpty {
                Text("尚無")
            }
            ForEach(model.trustedDevices) { device in
                Button("忘記「\(device.deviceName)」") { model.forgetDevice(device) }
            }
        }


        Divider()

        Button("結束 WandDo") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
