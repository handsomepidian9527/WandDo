import AppKit
import ApplicationServices
import AVFoundation

/// 權限檢查與「系統設定」捷徑。全部使用公開 API。
enum Permissions {
    enum Pane {
        case accessibility
        case screenCapture
        case localNetwork
        case camera

        var url: URL {
            switch self {
            case .accessibility:
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
            case .screenCapture:
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
            case .localNetwork:
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!
            case .camera:
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
            }
        }
    }

    /// 移動視窗需要「輔助使用」。
    static var isAccessibilityGranted: Bool { AXIsProcessTrusted() }

    /// 跳出系統的輔助使用授權提示。
    static func promptAccessibility() {
        // 與 `kAXTrustedCheckOptionPrompt` 相同的鍵；直接用字面值以避開 Swift 6 對該全域變數的併發檢查。
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// 串流副螢幕（Phase 3）與讀取他 App 視窗標題需要「螢幕錄製」。
    static var isScreenCaptureGranted: Bool { CGPreflightScreenCaptureAccess() }

    static func requestScreenCapture() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openSystemSettings(_ pane: Pane) {
        NSWorkspace.shared.open(pane.url)
    }
}
