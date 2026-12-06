import CoreGraphics
import Foundation

/// 瞄準目標的穩定器。
///
/// 直接取「指標底下最上層的視窗」，在視窗邊緣、重疊處會因為手抖而在兩個視窗之間來回跳，
/// 而且捏合鎖定時可能鎖到和預覽不同的視窗。這裡加入三個規則：
/// - **遲滯**：目前的目標只要指標還在它的範圍內（外加 `exitMargin` 的緩衝），就不會換。
/// - **停留**：要換成另一個視窗，那個視窗必須連續位於指標底下 `dwell` 秒。
/// - **吸附**：指標落在空隙，但距離某個視窗在 `snapDistance` 以內，就吸附到那個視窗。
///
/// 鎖定時應該直接使用這裡穩定後的目標（預覽看到什麼，就抓什麼）。
public struct TargetStabilizer: Sendable {
    public struct Configuration: Sendable, Equatable {
        public var dwell: TimeInterval = 0.12
        public var exitMargin: CGFloat = 14
        public var snapDistance: CGFloat = 16
        public init() {}
    }

    public var configuration: Configuration
    public private(set) var currentID: WindowID?
    private var challenger: (id: WindowID?, since: TimeInterval)?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public mutating func reset() {
        currentID = nil
        challenger = nil
    }

    /// - Parameter windows: 由前到後的視窗（z-order）。
    /// - Returns: 穩定後的目標視窗 ID；沒有目標時為 nil。
    @discardableResult
    public mutating func update(pointer: CGPoint, windows: [WindowInfo], now: TimeInterval) -> WindowID? {
        let raw = rawTarget(at: pointer, in: windows)

        guard let currentID, let current = windows.first(where: { $0.id == currentID }) else {
            // 沒有目前目標，或它已經消失：直接採用。
            self.currentID = raw
            challenger = nil
            return raw
        }

        // 目前目標還涵蓋著指標（含緩衝）：只有另一個視窗「持續」在指標底下才換。
        let stillInside = current.frame.insetBy(dx: -configuration.exitMargin, dy: -configuration.exitMargin).contains(pointer)
        if !stillInside {
            self.currentID = raw
            challenger = nil
            return raw
        }

        if raw == currentID {
            challenger = nil
            return currentID
        }
        if challenger?.id != raw { challenger = (raw, now) }
        if let c = challenger, now - c.since >= configuration.dwell {
            self.currentID = raw
            challenger = nil
            return raw
        }
        return currentID
    }

    private func rawTarget(at pointer: CGPoint, in windows: [WindowInfo]) -> WindowID? {
        if let hit = windows.first(where: { $0.frame.contains(pointer) }) { return hit.id }
        guard configuration.snapDistance > 0 else { return nil }
        // 吸附到最近的視窗（距離在範圍內）。
        var best: (id: WindowID, distance: CGFloat)?
        for w in windows {
            let dx = max(w.frame.minX - pointer.x, 0, pointer.x - w.frame.maxX)
            let dy = max(w.frame.minY - pointer.y, 0, pointer.y - w.frame.maxY)
            let d = hypot(dx, dy)
            if d <= configuration.snapDistance, best == nil || d < best!.distance { best = (w.id, d) }
        }
        return best?.id
    }
}
