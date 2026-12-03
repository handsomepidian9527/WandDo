import SwiftUI
import WandDoCore

extension Color {
    init(_ c: WandDoColor) {
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
}

extension WandDoTheme {
    var accentGradient: LinearGradient {
        LinearGradient(
            colors: [Color(palette.accentStart), Color(palette.accentEnd)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

/// HUD 與連線畫面使用的文字色，與 Mac 設定頁共用同一組 WCAG AA 已驗證的色票。
enum HUDColors {
    static let primary = Color(WandDoSettingsColors.primaryText)
    static let secondary = Color(WandDoSettingsColors.secondaryText)
    static let background = Color(WandDoSettingsColors.background)
    /// 浮在影像上的面板底色。0.62 的黑色疊在最亮的白色畫面上，底色約為 38% 灰，白字對比約 5.7:1。
    static let scrim = Color.black.opacity(0.62)
}

/// 螢幕邊緣的主題微光。平常完全透明，HUD 顯示或抓取視窗時才浮現。
struct ThemeGlowBorder: View {
    let theme: WandDoTheme
    let isVisible: Bool
    let reduceMotion: Bool

    var body: some View {
        let style = theme.effectStyle(reduceMotion: reduceMotion)
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(theme.accentGradient, lineWidth: 3)
                .shadow(color: Color(theme.palette.accentStart).opacity(0.7), radius: 14)

            if style.showsStarRing {
                // 星辰奇幻：細緻虛線星環。允許動態時緩慢轉動，否則保持靜態。
                TimelineView(.animation(minimumInterval: 1 / 30, paused: style.starRingRotationPeriod == nil)) { context in
                    let period = style.starRingRotationPeriod ?? 1
                    let phase = style.starRingRotationPeriod == nil ? 0 : context.date.timeIntervalSinceReferenceDate / period * 24
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .inset(by: 7)
                        .stroke(Color(theme.palette.highlight).opacity(0.8),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.5, 9], dashPhase: phase))
                }
            }
        }
        .padding(2)
        .opacity(isVisible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: isVisible)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
