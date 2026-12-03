import CoreGraphics
import Foundation

public enum WindowActionPlan: Sendable, Equatable {
    /// 以 `Size → Position → Size` 移動／縮放。
    case move(WindowMovePlan)
    /// 呼叫 AX 最小化。
    case minimize
}

/// 把 `WindowAction` 換算成具體的 AX 操作計畫（純邏輯）。
public enum WindowActionPlanner {
    /// - Returns: nil 表示動作無法執行（找不到螢幕、Cast 目標不存在或與來源相同）。
    public static func plan(action: WindowAction, windowFrame: CGRect, displays: [DisplayInfo]) -> WindowActionPlan? {
        guard let source = QuartzGeometry.display(mostlyContaining: windowFrame, in: displays) else { return nil }

        switch action {
        case .minimize:
            return .minimize

        case .snapLeft, .snapRight, .maximize:
            guard let frame = QuartzGeometry.snapFrame(for: action, in: source.visibleBounds) else { return nil }
            return .move(WindowMovePlan(desiredFrame: frame, targetBounds: source.visibleBounds))

        case .cast(let targetID):
            guard targetID != source.id, let target = displays.first(where: { $0.id == targetID }) else { return nil }
            let frame = QuartzGeometry.castFrame(for: windowFrame, to: target.visibleBounds)
            return .move(WindowMovePlan(desiredFrame: frame, targetBounds: target.visibleBounds))
        }
    }
}
