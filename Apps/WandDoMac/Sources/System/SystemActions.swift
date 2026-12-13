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

    // MARK: 總覽挑選（用系統游標驅動 Mission Control）

    /// 把系統游標移到指定位置（Quartz 全域座標），Mission Control 會原生高亮該視窗。
    static func moveCursor(to point: CGPoint) {
        guard point.isFinite else { return }
        CGWarpMouseCursorPosition(point)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    /// 在指定位置按一下滑鼠左鍵（點選 Mission Control 裡的視窗縮圖）。
    static func click(at point: CGPoint) {
        guard Permissions.isAccessibilityGranted, point.isFinite else { return }
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    /// 按下 Esc（取消 Mission Control）。
    static func pressEscape() {
        guard Permissions.isAccessibilityGranted else { return }
        for keyDown in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: keyDown)?.post(tap: .cghidEventTap)
        }
    }

    /// 切換到左邊或右邊的桌面（Spaces）。
    ///
    /// 做法是送出「Control + 左／右方向鍵」，這是 macOS 預設的「移到左／右邊的空間」鍵盤快速鍵
    /// （系統設定 > 鍵盤 > 鍵盤快速鍵 > Mission Control）。如果你關掉或改過這個快速鍵，這個手勢就不會有作用。
    /// 送出按鍵需要「輔助使用」權限。
    @discardableResult
    static func switchSpace(_ direction: HorizontalDirection) -> Bool {
        guard Permissions.isAccessibilityGranted else {
            Permissions.promptAccessibility()
            return false
        }
        let keyCode: CGKeyCode = direction == .left ? 123 : 124   // ←、→
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else { continue }
            // 方向鍵事件通常帶有 fn 旗標。
            event.flags = [.maskControl, .maskSecondaryFn]
            event.post(tap: .cghidEventTap)
        }
        return true
    }
}
