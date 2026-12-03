import SwiftUI
import UIKit
import WandDoCore

/// 尚未進入串流時的畫面：列出探索到的 Mac、顯示連線與核准狀態。
struct ConnectView: View {
    let session: PadSession
    let browser: MacBrowser

    var body: some View {
        ZStack {
            HUDColors.background.ignoresSafeArea()

            VStack(spacing: 28) {
                header
                content
                    .frame(maxWidth: 520)
                if PencilSupport.isSqueezeIgnored {
                    Label("Apple Pencil 的「捏」目前設為忽略。到 設定 > Apple Pencil 改成任一動作，WandDo 才收得到。", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(HUDColors.secondary)
                        .frame(maxWidth: 520)
                }
            }
            .padding(32)
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(session.theme.accentGradient)
                .accessibilityHidden(true)
            Text("WandDo")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(HUDColors.primary)
            Text("把 iPad 當成 Mac 的延伸螢幕，用 Apple Pencil Pro 控制視窗")
                .font(.callout)
                .foregroundStyle(HUDColors.secondary)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .awaitingApproval(let mac):
            statusCard(
                symbol: "hourglass", title: "等待 Mac 核准",
                message: "請在「\(mac)」上按「允許並記住此裝置」。第一次連線需要核准，之後會自動信任。",
                actions: { Button("取消") { session.disconnect() } }
            )
        case .connecting(let mac):
            statusCard(symbol: "antenna.radiowaves.left.and.right", title: "連線中", message: "正在連線到「\(mac)」…",
                       actions: { Button("取消") { session.disconnect() } })
        case .reconnecting(let mac, let attempt, let delay):
            statusCard(symbol: "arrow.triangle.2.circlepath", title: "重新連線中",
                       message: "與「\(mac)」的連線中斷，\(Int(delay.rounded())) 秒後進行第 \(attempt) 次重試。",
                       actions: {
                           Button("立即重試") { session.retry() }
                           Button("停止") { session.disconnect() }
                       })
        case .rejected(let mac, let reason):
            statusCard(symbol: "xmark.octagon", title: "已被拒絕", message: "「\(mac)」：\(reason)",
                       actions: {
                           Button("再試一次") { session.retry() }
                           Button("返回") { session.disconnect() }
                       })
        case .idle, .connected:
            macList
        }
    }

    private var macList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("附近的 Mac")
                .font(.headline)
                .foregroundStyle(HUDColors.primary)
                .accessibilityAddTraits(.isHeader)

            switch browser.state {
            case .localNetworkDenied:
                guidance("需要「本地網路」權限", "WandDo 需要它才能找到區網內的 Mac。請到 設定 > WandDo 開啟「本地網路」。")
            case .failed(let message):
                guidance("無法搜尋 Mac", message)
            default:
                if browser.macs.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(HUDColors.primary)
                        Text("搜尋中…請確認 Mac 上的 WandDo 已開啟，且與 iPad 在同一個網路。")
                            .font(.callout)
                            .foregroundStyle(HUDColors.secondary)
                    }
                }
            }

            ForEach(browser.macs) { mac in
                Button {
                    session.connect(to: mac)
                } label: {
                    HStack {
                        Image(systemName: "desktopcomputer")
                        Text(mac.name).font(.body.weight(.medium))
                        Spacer()
                        Text("連線").font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(HUDColors.primary)
                    .padding(14)
                    .background(HUDColors.scrim.opacity(1.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(session.theme.accentGradient, lineWidth: 1))
                }
                .accessibilityLabel("連線到 \(mac.name)")
            }
        }
    }

    private func guidance(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(HUDColors.primary)
            Text(message).font(.callout).foregroundStyle(HUDColors.secondary)
            HStack {
                Button("打開設定") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("重新搜尋") { browser.restart() }
            }
        }
    }

    private func statusCard(symbol: String, title: String, message: String, @ViewBuilder actions: () -> some View) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(session.theme.accentGradient).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(HUDColors.primary)
            Text(message).font(.callout).foregroundStyle(HUDColors.secondary).multilineTextAlignment(.center)
            HStack(spacing: 12) { actions() }
                .buttonStyle(.bordered)
                .tint(Color(session.theme.palette.accentStart))
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(HUDColors.scrim.opacity(1.2), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}
