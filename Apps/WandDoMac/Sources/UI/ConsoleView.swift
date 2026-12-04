import AVFoundation
import SwiftUI
import WandDoCore

extension WandDoSettingsColors {
    static var backgroundColor: Color { Color(background) }
    static var primaryColor: Color { Color(primaryText) }
    static var secondaryColor: Color { Color(secondaryText) }
}

/// WandDo 主控台：權限、鏡頭魔杖、串流、連線裝置、主題與動作紀錄都集中在這裡。
/// 文字與背景使用 `WandDoSettingsColors`（已驗證 WCAG AA ≥ 4.5:1）。
struct ConsoleView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                lockBanner
                permissionsSection
                wandSection
                streamSection
                devicesSection
                appearanceSection
                activitySection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 600, idealWidth: 640, minHeight: 600, idealHeight: 780)
        .background(WandDoSettingsColors.backgroundColor)
        .preferredColorScheme(.dark)
    }

    // MARK: 鎖定狀態

    @ViewBuilder private var lockBanner: some View {
        if let lock = model.lockDescription {
            banner(symbol: "lock.fill", text: lock, detail: "移動魔杖拖曳視窗，快速揮動排版或拋到另一個螢幕，再捏一下放開。")
        } else if let warning = model.lockWarning {
            VStack(alignment: .leading, spacing: 8) {
                banner(symbol: "exclamationmark.triangle.fill", text: warning, detail: nil)
                if !model.isAccessibilityGranted {
                    Button("要求輔助使用授權") { Permissions.promptAccessibility() }
                        .accessibilityLabel("要求輔助使用授權")
                }
            }
        }
    }

    private func banner(symbol: String, text: String, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.headline)
                if let detail { Text(detail).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor) }
            }
            Spacer()
        }
        .foregroundStyle(WandDoSettingsColors.primaryColor)
        .padding(14)
        .background(Color(model.theme.palette.accentStart).opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(model.theme.palette.accentStart), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    // MARK: 1. 權限

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("權限")
            Text("授權後狀態會自動更新。螢幕錄製與相機若剛授權，請結束並重新開啟 WandDo 才會生效。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)

            permissionRow(
                title: "輔助使用（Accessibility）",
                detail: "鎖定、移動、縮放、最小化其他 App 的視窗時必須。",
                granted: model.isAccessibilityGranted,
                request: { Permissions.promptAccessibility() }, pane: .accessibility)
            permissionRow(
                title: "螢幕錄製（Screen Recording）",
                detail: "把顯示器串流給 iPad 時必須。",
                granted: model.isScreenCaptureGranted,
                request: { Permissions.requestScreenCapture() }, pane: .screenCapture)
            permissionRow(
                title: "相機（Camera）",
                detail: "鏡頭魔杖追蹤手的位置時必須。影像只在這台 Mac 即時處理，不錄影、不儲存、不上傳。",
                granted: model.isCameraGranted,
                request: { Task { _ = await AVCaptureDevice.requestAccess(for: .video) } }, pane: .camera,
                undetermined: model.cameraAuthorization == .notDetermined)

            VStack(alignment: .leading, spacing: 4) {
                Text("本地網路").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
                Text("第一次有 iPad 連線時系統會詢問，請選擇「允許」。")
                    .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                Button("打開系統設定") { Permissions.openSystemSettings(.localNetwork) }
                    .accessibilityLabel("打開本地網路隱私設定")
            }
            Text("提示：以不同簽章重新建置後，系統會把它當成另一個 App，授權需要重新勾選。")
                .font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
        }
    }

    private func permissionRow(
        title: String, detail: String, granted: Bool,
        request: @escaping () -> Void, pane: Permissions.Pane, undetermined: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // 燈號同時有圖示與文字，不只靠顏色區分。
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(granted ? Color.green : Color.orange)
                    .accessibilityHidden(true)
                Text(title).font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
                Spacer()
                Text(granted ? "已允許" : "尚未允許")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(WandDoSettingsColors.primaryColor)
            }
            Text(detail).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
            if !granted {
                HStack {
                    if undetermined {
                        Button("要求授權", action: request)
                            .accessibilityLabel("\(title)：要求授權")
                    }
                    Button("打開系統設定") { Permissions.openSystemSettings(pane) }
                        .accessibilityLabel("打開\(title)的系統設定")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: 2. 鏡頭魔杖

    private var wandSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("鏡頭魔杖追蹤")
            Toggle(isOn: $model.cameraEnabled) {
                Text("用前置鏡頭追蹤握筆的手").foregroundStyle(WandDoSettingsColors.primaryColor)
            }
            .accessibilityLabel("鏡頭魔杖追蹤")
            .accessibilityHint("開啟後鏡頭綠燈會亮，關閉後立即熄滅")

            HStack(spacing: 8) {
                Image(systemName: cameraStatusSymbol).accessibilityHidden(true)
                Text(model.cameraStatusText)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(WandDoSettingsColors.primaryColor)
            .accessibilityElement(children: .combine)

            if model.cameraEnabled && model.camera.status == .denied {
                Button("打開相機的系統設定") { Permissions.openSystemSettings(.camera) }
            }

            Text("在鏡頭前握著 Apple Pencil Pro 揮動，螢幕上的魔法光球會跟著你的手。筆尖或筆尾朝向電腦都可以。對準視窗後，輕捏筆身鎖定。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            Picker("瞄準範圍", selection: $model.trackingDisplayPreference) {
                Text("所有螢幕").tag(DisplayID?.none)
                ForEach(model.displays) { Text($0.name).tag(Optional($0.id)) }
            }
            .accessibilityLabel("鏡頭魔杖的瞄準範圍")

            slider("手的移動範圍", value: $model.cameraReach, range: 0.4...1.0, step: 0.05,
                   display: "\(Int(model.cameraReach * 100))%", hint: "越小，手動得越少就能掃過整個螢幕")
            slider("平滑度", value: $model.cameraSmoothing, range: 0...1, step: 0.05,
                   display: "\(Int(model.cameraSmoothing * 100))%", hint: "越大越穩，但跟手度越低")
            slider("快揮門檻", value: $model.cameraFlickSpeed, range: 600...4000, step: 100,
                   display: "\(Int(model.cameraFlickSpeed)) pt/s", hint: "鎖定後揮得比這個快就會排版")
            slider("跨屏拋飛門檻", value: $model.cameraCastSpeed, range: 1500...8000, step: 100,
                   display: "\(Int(model.cameraCastSpeed)) pt/s", hint: "朝另一個螢幕揮得比這個快就會拋過去")
            Button("恢復揮動門檻預設值") { model.resetCameraFlickSpeeds() }
                .accessibilityLabel("將快揮與拋飛門檻恢復預設值")
        }
    }

    private var cameraStatusSymbol: String {
        switch model.camera.status {
        case .tracking: "hand.point.up.left.fill"
        case .searching, .starting: "camera.viewfinder"
        case .off: "camera"
        default: "exclamationmark.triangle.fill"
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).foregroundStyle(WandDoSettingsColors.primaryColor)
                Spacer()
                Text(display).foregroundStyle(WandDoSettingsColors.primaryColor).monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(display)
            Text(hint).font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
        }
    }

    // MARK: 2b. 串流

    private var streamSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("串流目標顯示器")
            Picker("串流目標顯示器", selection: $model.streamDisplayPreference) {
                Text(model.automaticLabel).tag(DisplayID?.none)
                ForEach(model.displays) { Text(model.displayLabel($0)).tag(Optional($0.id)) }
            }
            .accessibilityLabel("串流目標顯示器")
            Text("串流狀態：\(model.streamStatus)")
                .font(.callout).foregroundStyle(WandDoSettingsColors.primaryColor)
        }
    }

    // MARK: 3. 裝置

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("iPad")
            Text(model.statusLine)
                .font(.callout.weight(.medium))
                .foregroundStyle(WandDoSettingsColors.primaryColor)

            Text("已信任的 iPad").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
            if model.trustedDevices.isEmpty {
                Text("尚無。第一次有 iPad 連線時會在這裡詢問你是否允許。")
                    .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
            }
            ForEach(model.trustedDevices) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.deviceName).foregroundStyle(WandDoSettingsColors.primaryColor)
                        Text("信任於 \(device.trustedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
                    }
                    Spacer()
                    Button("忘記", role: .destructive) { model.forgetDevice(device) }
                        .accessibilityLabel("忘記裝置 \(device.deviceName)")
                }
            }
        }
    }

    // MARK: 4. 外觀與 Debug

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("主題與預覽")
            Picker("光球主題", selection: $model.theme) {
                ForEach(WandDoTheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("光球主題")
            Text("切換後立即套用到 Mac 與已連線的 iPad。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)

            Button {
                model.isDebugPreviewOn.toggle()
            } label: {
                Label(model.isDebugPreviewOn ? "關閉 Debug 預覽" : "開啟 Debug 預覽", systemImage: "play.rectangle")
            }
            .accessibilityLabel(model.isDebugPreviewOn ? "關閉 Debug 預覽模式" : "開啟 Debug 預覽模式")
            .accessibilityHint("在本機用滑鼠測試光球、視窗高亮、拖曳與排版，不需要連線 iPad")
        }
    }

    // MARK: 5. 動作紀錄

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("最近動作")
            if model.activity.isEmpty {
                Text("還沒有動作。鎖定、拖曳與排版都會記錄在這裡。")
                    .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
            }
            ForEach(model.activity.prefix(12)) { entry in
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.date.formatted(date: .omitted, time: .standard))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WandDoSettingsColors.secondaryColor)
                    Text(entry.text).foregroundStyle(WandDoSettingsColors.primaryColor)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(WandDoSettingsColors.primaryColor)
            .accessibilityAddTraits(.isHeader)
    }
}
