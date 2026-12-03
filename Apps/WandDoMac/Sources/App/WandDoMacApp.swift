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

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.stop() }
    }
}

struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Text(model.statusLine)

        Divider()

        Picker("主題", selection: $model.theme) {
            ForEach(WandDoTheme.allCases, id: \.self) { theme in
                Text(theme.displayName).tag(theme)
            }
        }
        .pickerStyle(.inline)
        .accessibilityLabel("光球主題")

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

        Button("權限與設定…") { model.windows.showSettings(model: model) }
            .keyboardShortcut(",")

        Divider()

        Button("結束 WandDo") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
