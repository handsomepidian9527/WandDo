import SwiftUI
import WandDoCore

/// 全螢幕串流畫面：影像畫布 + 主題微光邊框 + 浮動 HUD。
struct StreamView: View {
    let session: PadSession
    let settings: PadSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hudVisible = true
    @State private var fadeTask: Task<Void, Never>?
    @State private var showPencilHint = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VideoCanvas(session: session, settings: settings)
                .ignoresSafeArea()

            ThemeGlowBorder(theme: session.theme, isVisible: hudVisible || session.isGrabbed, reduceMotion: reduceMotion)
                .ignoresSafeArea()

            if !session.hasVideo {
                Text("等待 Mac 提供畫面…")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(HUDColors.primary)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(HUDColors.scrim, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }

            HUDView(session: session, settings: settings, isVisible: $hudVisible, onInteraction: wakeHUD)

            if let warning = session.lockWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(HUDColors.primary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(HUDColors.scrim, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 24)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if showPencilHint {
                Label("Apple Pencil 的「捏」目前設為忽略，請到 設定 > Apple Pencil 開啟。", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(HUDColors.primary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(HUDColors.scrim, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .background(Color.black)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden(true)
        .onAppear {
            wakeHUD()
            if PencilSupport.isSqueezeIgnored {
                showPencilHint = true
                Task {
                    try? await Task.sleep(for: .seconds(8))
                    withAnimation { showPencilHint = false }
                }
            }
        }
        .onChange(of: session.theme) { _, _ in wakeHUD() }
        .onChange(of: session.phase) { _, _ in wakeHUD() }
        .onChange(of: session.hasVideo) { _, _ in wakeHUD() }
        .onChange(of: session.lock) { _, _ in wakeHUD() }
    }

    /// 顯示 HUD，並在沒有互動 3 秒後淡出。
    private func wakeHUD() {
        hudVisible = true
        fadeTask?.cancel()
        fadeTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            hudVisible = false
        }
    }
}
