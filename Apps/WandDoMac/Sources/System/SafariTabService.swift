import AppKit
import CoreServices
import WandDoCore

/// Safari 分頁操作的執行者。只用 Safari 公開的 AppleScript 字典（Apple Events）。
/// 腳本由 `WandDoCore.SafariScript` 產生，全部參數都是整數；來源分頁只會在新分頁建立成功後才關閉。
@MainActor
enum SafariTabService {
    enum AutomationState: Equatable {
        case notRunning
        case undetermined
        case denied
        case granted
    }

    struct Failure: Error { var message: String }

    /// 查詢（不會跳出授權視窗）WandDo 是否能控制 Safari。
    static func automationState() -> AutomationState {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: SafariScript.bundleIdentifier).isEmpty else {
            return .notRunning
        }
        let target = NSAppleEventDescriptor(bundleIdentifier: SafariScript.bundleIdentifier)
        guard let aeDesc = target.aeDesc else { return .undetermined }
        let status = AEDeterminePermissionToAutomateTarget(aeDesc, typeWildCard, typeWildCard, false)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .undetermined   // -1744 還沒決定、-600 沒在執行
        }
    }

    static func isSafari(pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == SafariScript.bundleIdentifier
    }

    /// 目前所有 Safari 視窗（由前到後）。第一次呼叫會觸發系統的「自動化」授權視窗。
    static func listWindows() throws -> [SafariWindow] {
        let output = try run(SafariScript.listWindows)
        return SafariScript.parseWindows(output)
    }

    /// 以 CGWindowList 的視窗外框找出對應的 Safari 視窗。
    static func match(_ window: WindowInfo) throws -> (SafariWindow, [SafariWindow]) {
        let all = try listWindows()
        guard let found = SafariScript.match(frame: window.frame, in: all) else {
            throw Failure(message: "找不到對應的 Safari 視窗（可能是私密視窗或外框不一致）")
        }
        return (found, all)
    }

    /// 依放開位置執行：拆成新視窗，或放進另一個 Safari 視窗。
    /// - Returns: 給使用者看的結果文字。
    static func perform(_ plan: TabDropPlan, source: SafariWindow) throws -> String {
        switch plan {
        case .cancel(let reason):
            return "分頁沒有移動：\(reason)"
        case .detach(let frame):
            _ = try run(SafariScript.detachTab(windowID: source.id, tabIndex: max(source.currentTabIndex, 1), frame: frame))
            return "分頁已拆成新視窗"
        case .moveInto(let windowID):
            _ = try run(SafariScript.moveTab(fromWindowID: source.id, tabIndex: max(source.currentTabIndex, 1), toWindowID: windowID))
            return "分頁已移到另一個 Safari 視窗"
        }
    }

    // MARK: Apple Events

    private static func run(_ source: String) throws -> String {
        guard let script = NSAppleScript(source: source) else {
            throw Failure(message: "無法建立 Safari 腳本")
        }
        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let number = errorInfo[NSAppleScript.errorNumber] as? Int ?? 0
            switch number {
            case -1743: throw Failure(message: "沒有控制 Safari 的權限：請到 系統設定 > 隱私權與安全性 > 自動化，允許 WandDo 控制 Safari")
            case SafariScript.noURLErrorNumber: throw Failure(message: "這個分頁沒有可轉移的網址")
            case SafariScript.singleTabErrorNumber: throw Failure(message: "只有一個分頁，請直接拖曳視窗")
            default:
                let message = errorInfo[NSAppleScript.errorMessage] as? String ?? "未知錯誤"
                throw Failure(message: "Safari 腳本失敗（\(number)）：\(message)")
            }
        }
        return result.stringValue ?? ""
    }
}
