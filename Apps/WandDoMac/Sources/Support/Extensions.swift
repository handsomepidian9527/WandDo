import AppKit
import SwiftUI
import WandDoCore

extension NSColor {
    convenience init(_ c: WandDoColor) {
        self.init(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

extension Color {
    init(_ c: WandDoColor) {
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
}

extension CGPoint {
    var isFinite: Bool { x.isFinite && y.isFinite }
}

extension NSScreen {
    /// 對應的 `CGDirectDisplayID`。
    var displayID: DisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
