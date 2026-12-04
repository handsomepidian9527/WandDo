import AppKit
import CoreGraphics
import WandDoCore

/// 觸發 macOS 內建的空間操作。只使用公開 API。
@MainActor
enum SystemActions {
    private static let missionControlURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app")

    /// 視窗散開：啟動 Mission Control。
    static func missionControl() {
        NSWorkspace.shared.openApplication(at: missionControlURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    /// 切換到左邊或右邊的桌面（Spaces）。
    ///
    /// 做法是送出「Control + 左／右方向鍵」，這是 macOS 預設的「移到左／右邊的空間」鍵盤快速鍵
    /// （系統設定 > 鍵盤 > 鍵盤快速鍵 > Mission Control）。如果你關掉或改過這個快速鍵，這個手勢就不會有作用。
    /// 送出按鍵需要「輔助使用」權限。
    static func switchSpace(_ direction: HorizontalDirection) {
        guard Permissions.isAccessibilityGranted else {
            Permissions.promptAccessibility()
            return
        }
        let keyCode: CGKeyCode = direction == .left ? 123 : 124   // ←、→
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else { continue }
            // 方向鍵事件通常帶有 fn 旗標。
            event.flags = [.maskControl, .maskSecondaryFn]
            event.post(tap: .cghidEventTap)
        }
    }
}
