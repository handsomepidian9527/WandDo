import CoreGraphics
import Foundation

/// 浮動控制面板上的一個動作。
public enum PaletteAction: Sendable, Equatable {
    /// 對目標視窗排版：左半屏、右半屏、最大化、最小化。
    case window(WindowAction)
    /// 把目標視窗送到另一個螢幕。
    case sendToOtherDisplay
    /// 視窗總覽（Mission Control）。
    case overview
    /// 切換桌面。
    case space(HorizontalDirection)
    /// Safari：把目前分頁拆成新視窗。
    case tabToNewWindow
    /// Safari：把目前分頁移到另一個 Safari 視窗。
    case tabToOtherWindow
    case close
}

public struct PaletteItem: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var action: PaletteAction

    public init(id: String, title: String, action: PaletteAction) {
        self.id = id
        self.title = title
        self.action = action
    }
}

public enum PaletteItems {
    /// 依目前情境組出面板項目：只有在真的能用的時候才顯示該項目，
    /// 例如只有一個螢幕時不會出現「送到另一個螢幕」。
    public static func make(hasTargetWindow: Bool, hasOtherDisplay: Bool, targetIsSafari: Bool, otherSafariWindowExists: Bool) -> [PaletteItem] {
        var items: [PaletteItem] = []
        if hasTargetWindow {
            items += [
                PaletteItem(id: "snapLeft", title: "左半屏", action: .window(.snapLeft)),
                PaletteItem(id: "snapRight", title: "右半屏", action: .window(.snapRight)),
                PaletteItem(id: "maximize", title: "最大化", action: .window(.maximize)),
                PaletteItem(id: "minimize", title: "最小化", action: .window(.minimize)),
            ]
            if hasOtherDisplay {
                items.append(PaletteItem(id: "send", title: "送到另一個螢幕", action: .sendToOtherDisplay))
            }
            if targetIsSafari {
                items.append(PaletteItem(id: "tabNew", title: "分頁 → 新視窗", action: .tabToNewWindow))
                if otherSafariWindowExists {
                    items.append(PaletteItem(id: "tabMove", title: "分頁 → 另一個視窗", action: .tabToOtherWindow))
                }
            }
        }
        items += [
            PaletteItem(id: "overview", title: "視窗總覽", action: .overview),
            PaletteItem(id: "spaceLeft", title: "← 左邊桌面", action: .space(.left)),
            PaletteItem(id: "spaceRight", title: "右邊桌面 →", action: .space(.right)),
            PaletteItem(id: "close", title: "關閉面板", action: .close),
        ]
        return items
    }
}

/// 面板的版面（Quartz 全域座標）。
public struct PaletteLayout: Sendable, Equatable {
    public static let columns = 3
    public static let itemSize = CGSize(width: 148, height: 56)
    public static let spacing: CGFloat = 10
    public static let padding: CGFloat = 14

    public var items: [PaletteItem]
    /// 整個面板的外框。
    public var frame: CGRect

    /// 把面板放在 `point` 附近，並確保整個面板落在 `bounds`（目前所在螢幕的可用範圍）內。
    public static func place(items: [PaletteItem], near point: CGPoint, in bounds: CGRect) -> PaletteLayout {
        let count = max(items.count, 1)
        let rows = (count + columns - 1) / columns
        let cols = min(count, columns)
        let width = CGFloat(cols) * itemSize.width + CGFloat(cols - 1) * spacing + padding * 2
        let height = CGFloat(rows) * itemSize.height + CGFloat(rows - 1) * spacing + padding * 2
        var origin = CGPoint(x: point.x - width / 2, y: point.y - height / 2)
        origin.x = min(max(origin.x, bounds.minX + 8), max(bounds.maxX - width - 8, bounds.minX + 8))
        origin.y = min(max(origin.y, bounds.minY + 8), max(bounds.maxY - height - 8, bounds.minY + 8))
        return PaletteLayout(items: items, frame: CGRect(x: origin.x, y: origin.y, width: width, height: height))
    }

    public func itemFrame(at index: Int) -> CGRect {
        let row = index / Self.columns, col = index % Self.columns
        return CGRect(
            x: frame.minX + Self.padding + CGFloat(col) * (Self.itemSize.width + Self.spacing),
            y: frame.minY + Self.padding + CGFloat(row) * (Self.itemSize.height + Self.spacing),
            width: Self.itemSize.width, height: Self.itemSize.height)
    }

    /// 指標底下的項目。
    public func index(at point: CGPoint, inflate: CGFloat = 0) -> Int? {
        items.indices.first { itemFrame(at: $0).insetBy(dx: -inflate, dy: -inflate).contains(point) }
    }
}

/// 面板選取：指標移到哪個項目，就預覽（高亮）哪個；要停留一下才換，避免手抖時高亮亂跳。
public struct PaletteSelector: Sendable {
    public var dwell: TimeInterval = 0.08
    /// 目前高亮的項目，指標離開它之後仍保留的緩衝（點）。
    public var hysteresis: CGFloat = 10

    public private(set) var highlighted: Int?
    private var challenger: (index: Int?, since: TimeInterval)?

    public init() {}

    public mutating func reset() {
        highlighted = nil
        challenger = nil
    }

    @discardableResult
    public mutating func update(pointer: CGPoint, layout: PaletteLayout, now: TimeInterval) -> Int? {
        let raw = layout.index(at: pointer)
        if let current = highlighted, layout.index(at: pointer, inflate: hysteresis) == current {
            challenger = nil
            return current   // 還在目前項目（含緩衝）內：不換
        }
        if raw == highlighted { challenger = nil; return highlighted }
        if challenger?.index != raw { challenger = (raw, now) }
        if let c = challenger, now - c.since >= dwell {
            highlighted = raw
            challenger = nil
        }
        return highlighted
    }
}
