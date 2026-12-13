import SwiftUI
import WandDoCore

/// 角落的極簡狀態膠囊。待機自動淡出，點擊展開；展開後可調整抓取模式與 Flick / Cast 速度門檻。
struct HUDView: View {
    let session: PadSession
    @Bindable var settings: PadSettings
    @Binding var isVisible: Bool
    /// 任何互動時呼叫，重新計時淡出。
    let onInteraction: () -> Void

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 8) {
                capsule.opacity(isVisible || isExpanded ? 1 : 0)
                Toggle(isOn: $settings.cameraAssist) {
                    Label(settings.cameraAssist ? session.handTracker.status.text : "前鏡頭關閉",
                          systemImage: settings.cameraAssist ? "video.fill" : "video.slash")
                }
                .toggleStyle(.switch)
                .fixedSize()
                .font(.footnote.weight(.semibold))
                .foregroundStyle(HUDColors.primary)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(HUDColors.scrim, in: Capsule())
                .accessibilityLabel("iPad 前鏡頭協作追蹤")
                .accessibilityValue(session.handTracker.status.text)
                .accessibilityHint("傳送手勢與臉部朝向摘要給 Mac，不傳影像")
                .onChange(of: settings.cameraAssist) { _, _ in
                    session.syncHandTracking()
                    onInteraction()
                }
            }
            if isExpanded { panel }
        }
        .padding(16)
        .animation(.easeInOut(duration: 0.3), value: isVisible)
        // 淡出後仍可點擊，並讓 VoiceOver 找得到。
        .contentShape(Rectangle())
    }

    // MARK: 膠囊

    private var capsule: some View {
        Button {
            withAnimation(.snappy) { isExpanded.toggle() }
            isVisible = true
            onInteraction()
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(HUDColors.primary.opacity(0.6), lineWidth: 1))
                Text(capsuleText)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(HUDColors.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(HUDColors.scrim, in: Capsule())
            .overlay(Capsule().strokeBorder(session.theme.accentGradient, lineWidth: 1.2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("WandDo 狀態：\(capsuleText)")
        .accessibilityHint(isExpanded ? "收合設定面板" : "展開設定面板")
    }

    private var capsuleText: String {
        switch session.phase {
        case .connected(let mac):
            if session.lock.isLocked { "已鎖定 \(session.lock.appName ?? "視窗")" }
            else { session.hasVideo ? "\(mac)・\(session.fps) fps" : "\(mac)・等待畫面" }
        case .connecting(let mac): "連線 \(mac)…"
        case .awaitingApproval: "等待 Mac 核准"
        case .reconnecting(let mac, let attempt, _): "重新連線 \(mac)（第 \(attempt) 次）"
        case .rejected: "已被拒絕"
        case .idle: "未連線"
        }
    }

    private var statusColor: Color {
        switch session.phase {
        case .connected: session.lock.isLocked ? Color(session.theme.palette.highlight) : (session.hasVideo ? Color(session.theme.palette.accentStart) : Color.yellow)
        case .rejected: Color.red
        default: Color.orange
        }
    }

    // MARK: 展開面板

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                row("Mac", session.phase.macName ?? "—")
                row("影像", videoDescription)
                row("主題", session.theme.displayName)
            }

            Picker("抓取模式", selection: $settings.grabMode) {
                ForEach(GrabMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("抓取模式")
            .onChange(of: settings.grabMode) { _, _ in onInteraction() }

            Text(settings.grabMode == .toggle
                 ? "捏一下鎖定（筆可以在空中）。移動就是拖曳視窗，快速揮動排版或拋到另一個螢幕並自動解鎖。再捏一下放開。"
                 : "捏住筆身抓取視窗，移動拖曳，放開時依最後 100ms 的揮動方向排版。")
                .font(.caption)
                .foregroundStyle(HUDColors.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("懸浮瞄準（約 1 公分）", isOn: $settings.hoverEnabled)
                .font(.footnote)
                .foregroundStyle(HUDColors.primary)
                .tint(Color(session.theme.palette.accentStart))
                .accessibilityLabel("Apple Pencil 懸浮瞄準")
                .accessibilityHint("預設關閉。手指或筆尖在玻璃上拖曳，或使用 Mac 鏡頭魔杖，都可以瞄準")
                .onChange(of: settings.hoverEnabled) { _, _ in onInteraction() }

            Text("前鏡頭：\(session.handTracker.status.text)。開啟後僅在連線且 App 在前景時，傳送手勢、臉數、臉部面積與轉角，不傳影像。")
                .font(.caption)
                .foregroundStyle(HUDColors.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let warning = session.lockWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(HUDColors.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            speedSlider(title: "Flick 速度門檻", value: $settings.flickSpeed, range: PadSettings.flickSpeedRange, label: "Flick 速度門檻")
            speedSlider(
                title: "Cast 速度門檻", value: $settings.castSpeed,
                range: max(PadSettings.castSpeedRange.lowerBound, settings.flickSpeed + PadSettings.minimumCastMargin)...PadSettings.castSpeedRange.upperBound,
                label: "Cast 跨螢幕速度門檻"
            )

            if PencilSupport.isSqueezeIgnored {
                Label("Apple Pencil 的「捏」目前設為忽略。到 設定 > Apple Pencil 改成任一動作，WandDo 才收得到。", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(HUDColors.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("恢復預設") { settings.resetSpeeds(); onInteraction() }
                    .accessibilityLabel("將速度門檻恢復預設值")
                Spacer()
                Button("要求畫面") { session.requestKeyframe(); onInteraction() }
                    .accessibilityLabel("向 Mac 重新要求完整畫面")
                Button("中斷連線", role: .destructive) { session.disconnect() }
                    .accessibilityLabel("中斷與 Mac 的連線")
            }
            .font(.footnote.weight(.semibold))
            .tint(Color(session.theme.palette.accentStart))
        }
        .padding(16)
        .frame(width: 340)
        .background(HUDColors.scrim, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(session.theme.accentGradient, lineWidth: 1.2))
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
    }

    private var videoDescription: String {
        guard let size = session.videoSize else { return "尚無畫面" }
        return "\(Int(size.width))×\(Int(size.height))・\(session.fps) fps"
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(HUDColors.secondary)
            Spacer()
            Text(value).foregroundStyle(HUDColors.primary).lineLimit(1)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }

    private func speedSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).foregroundStyle(HUDColors.secondary)
                Spacer()
                Text("\(Int(value.wrappedValue)) pt/s").foregroundStyle(HUDColors.primary).monospacedDigit()
            }
            .font(.footnote)
            Slider(value: value, in: range, step: 50) { editing in
                if editing { onInteraction() }
            }
            .tint(Color(session.theme.palette.accentStart))
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(value.wrappedValue)) 點每秒")
        }
    }
}
