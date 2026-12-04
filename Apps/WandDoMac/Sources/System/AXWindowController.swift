import ApplicationServices
import CoreGraphics
import WandDoCore

/// 透過 Accessibility（AXUIElement）移動／縮放／最小化視窗。只使用公開 API。
///
/// 做成 actor：AX 呼叫可能因目標 App 無回應而阻塞，不能卡住主執行緒；
/// `AXUIElement` 也不是 Sendable，限制在 actor 內部使用即可。
actor AXWindowController {
    enum Outcome: Sendable, Equatable {
        case done
        case notTrusted
        case windowNotFound
        case failed(String)
    }

    private struct AXWindow {
        let element: AXUIElement
        let frame: CGRect
    }

    /// 拖曳期間快取的 AX 視窗，避免每次移動都重新掃描與配對。
    private var dragElement: AXUIElement?

    /// - Parameters:
    ///   - window: 目標視窗（來自 `WindowScanner`）。
    ///   - siblings: 同一個 App 的視窗，維持 CGWindowList 的 z-order，用來配對 AX 視窗。
    func perform(_ plan: WindowActionPlan, window: WindowInfo, siblings: [WindowInfo]) -> Outcome {
        guard AXIsProcessTrusted() else { return .notTrusted }
        guard let element = locate(window, siblings: siblings) else { return .windowNotFound }

        switch plan {
        case .minimize:
            let error = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            return error == .success ? .done : .failed("最小化失敗（AXError \(error.rawValue)）")

        case .move(let move):
            var firstError: AXError = .success
            for step in move.steps {
                let error: AXError
                switch step {
                case .setSize(let size): error = set(size: size, on: element)
                case .setPosition(let point): error = set(position: point, on: element)
                }
                if error != .success && firstError == .success { firstError = error }
            }
            _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            return firstError == .success ? .done : .failed("移動視窗失敗（AXError \(firstError.rawValue)）")
        }
    }

    // MARK: 拖曳

    /// 開始拖曳：找到並快取目標視窗的 AX 元素。
    func beginDrag(window: WindowInfo, siblings: [WindowInfo]) -> Outcome {
        guard AXIsProcessTrusted() else { return .notTrusted }
        guard let element = locate(window, siblings: siblings) else { return .windowNotFound }
        dragElement = element
        _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        return .done
    }

    /// 只改位置、不改尺寸，所以可以高頻率呼叫。
    func drag(to origin: CGPoint) {
        guard let dragElement else { return }
        _ = set(position: origin, on: dragElement)
    }

    func endDrag() {
        dragElement = nil
    }

    /// 鎖定期間縮放視窗：先改尺寸再改位置（以中心為準縮放）。只用在已經 `beginDrag` 的視窗上。
    func setFrame(_ frame: CGRect) {
        guard let dragElement else { return }
        _ = set(size: frame.size, on: dragElement)
        _ = set(position: frame.origin, on: dragElement)
    }

    // MARK: 原生全螢幕

    /// 若視窗是原生全螢幕，先退出全螢幕並等動畫完成，之後才能移動、排版或拋飛。
    ///
    /// 讀寫的是 Accessibility 視窗的 `AXFullScreen` 屬性（布林）。這個屬性名稱不在公開標頭的常數裡，
    /// 但透過公開的 `AXUIElementCopyAttributeValue` / `AXUIElementSetAttributeValue` 存取；
    /// 若某個 App 不支援，就視為沒有全螢幕，直接回傳 false。
    /// - Returns: 是否真的退出了全螢幕（呼叫端需要重新掃描視窗位置）。
    func exitFullScreenIfNeeded(window: WindowInfo, siblings: [WindowInfo]) async -> Bool {
        guard AXIsProcessTrusted(), let element = locate(window, siblings: siblings), isFullScreen(element) else { return false }

        _ = AXUIElementSetAttributeValue(element, Self.fullScreenAttribute, kCFBooleanFalse)
        // 等屬性變成 false（最多 2 秒），再多等一下讓退出動畫跑完。
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(50))
            if !isFullScreen(element) { break }
        }
        try? await Task.sleep(for: .milliseconds(450))
        return true
    }

    private static var fullScreenAttribute: CFString { "AXFullScreen" as CFString }

    private func isFullScreen(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, Self.fullScreenAttribute, &value) == .success else { return false }
        return (value as? Bool) == true
    }

    // MARK: 定位

    /// 以 `(position, size)` ±2pt 與同 PID 順序，把 CGWindowList 的視窗配對到 AX 標準視窗。
    private func locate(_ window: WindowInfo, siblings: [WindowInfo]) -> AXUIElement? {
        let axWindows = standardWindows(pid: window.pid)
        let cgEntries = siblings.filter { $0.pid == window.pid }
            .map { CGWindowEntry(id: $0.id, pid: $0.pid, frame: $0.frame) }
        let axEntries = axWindows.enumerated()
            .map { AXWindowEntry(index: $0.offset, pid: window.pid, frame: $0.element.frame) }
        guard let index = WindowMatcher.match(cgWindows: cgEntries, axWindows: axEntries)[window.id] else { return nil }
        return axWindows[index].element
    }

    // MARK: AX 讀寫

    private func standardWindows(pid: Int32) -> [AXWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.6)   // 避免無回應的 App 卡住

        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let elements = value as? [AXUIElement]
        else { return [] }

        return elements.compactMap { element in
            AXUIElementSetMessagingTimeout(element, 0.6)
            guard string(kAXSubroleAttribute, of: element) == kAXStandardWindowSubrole,
                  let position = point(kAXPositionAttribute, of: element),
                  let size = size(kAXSizeAttribute, of: element)
            else { return nil }
            return AXWindow(element: element, frame: CGRect(origin: position, size: size))
        }
    }

    private func string(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func point(_ attribute: String, of element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &result) ? result : nil
    }

    private func size(_ attribute: String, of element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &result) ? result : nil
    }

    private func set(size: CGSize, on element: AXUIElement) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    private func set(position: CGPoint, on element: AXUIElement) -> AXError {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }
}
