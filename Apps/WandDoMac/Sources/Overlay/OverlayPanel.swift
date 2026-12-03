import AppKit

/// 覆蓋整個顯示器的透明穿透面板。
///
/// - 滑鼠事件完全穿透。
/// - `sharingType = .readOnly`：**不會**被排除在螢幕錄影／ScreenCaptureKit 之外，
///   Phase 3 串流副螢幕時 iPad 才看得到同一顆光球。
/// - 每個顯示器一個面板，frame 直接取 `NSScreen.frame`（AppKit 全域座標，負值也成立）。
final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        // 不使用 init(...screen:)：該參數會讓 contentRect 變成相對於該螢幕左下角。
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        sharingType = .readOnly
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// 預設會把視窗推離選單列／螢幕邊緣；覆蓋層必須精確貼齊螢幕。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
