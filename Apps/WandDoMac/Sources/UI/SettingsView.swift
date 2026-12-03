import SwiftUI
import WandDoCore

extension WandDoSettingsColors {
    static var backgroundColor: Color { Color(background) }
    static var primaryColor: Color { Color(primaryText) }
    static var secondaryColor: Color { Color(secondaryText) }
}

/// 設定與權限引導。文字與背景使用 `WandDoSettingsColors`（已驗證 WCAG AA ≥ 4.5:1）。
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                permissionsSection
                themeSection
                devicesSection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 520, height: 560)
        .background(WandDoSettingsColors.backgroundColor)
        .preferredColorScheme(.dark)
    }

    // MARK: 權限

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("權限")
            Text("WandDo 需要下面的權限才能運作。授權後狀態會自動更新，不需要重新啟動。")
                .font(.callout)
                .foregroundStyle(WandDoSettingsColors.secondaryColor)

            permissionRow(
                title: "輔助使用（Accessibility）",
                detail: "移動、縮放、最小化其他 App 的視窗時必須。",
                granted: model.isAccessibilityGranted,
                primaryTitle: "要求授權",
                primary: { Permissions.promptAccessibility() },
                pane: .accessibility
            )
            permissionRow(
                title: "螢幕錄製（Screen Recording）",
                detail: "把顯示器串流給 iPad 時必須；也能讓視窗標題顯示得更完整。授權後請結束並重新開啟 WandDo 才會生效。",
                granted: model.isScreenCaptureGranted,
                primaryTitle: "要求授權",
                primary: { Permissions.requestScreenCapture() },
                pane: .screenCapture
            )
            VStack(alignment: .leading, spacing: 4) {
                Text("本地網路").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
                Text("第一次有 iPad 連線時系統會詢問，請選擇「允許」。若之前按了不允許，可到系統設定修改。")
                    .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                Button("打開系統設定") { Permissions.openSystemSettings(.localNetwork) }
                    .accessibilityLabel("打開本地網路隱私設定")
            }
            Text("串流狀態：\(model.streamStatus)")
                .font(.callout)
                .foregroundStyle(WandDoSettingsColors.primaryColor)
            Text("提示：以不同簽章重新建置後，系統會把它當成另一個 App，輔助使用需要重新勾選。")
                .font(.caption)
                .foregroundStyle(WandDoSettingsColors.secondaryColor)
        }
    }

    private func permissionRow(
        title: String, detail: String, granted: Bool,
        primaryTitle: String, primary: @escaping () -> Void, pane: Permissions.Pane
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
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
                    Button(primaryTitle, action: primary)
                        .accessibilityLabel("\(title)：\(primaryTitle)")
                    Button("打開系統設定") { Permissions.openSystemSettings(pane) }
                        .accessibilityLabel("打開\(title)的系統設定")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: 主題

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("主題")
            Picker("光球主題", selection: $model.theme) {
                ForEach(WandDoTheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("光球主題")
            Text("切換後立即套用到 Mac 與已連線的 iPad。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
        }
    }

    // MARK: 已信任裝置

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("已信任的 iPad")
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

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(WandDoSettingsColors.primaryColor)
            .accessibilityAddTraits(.isHeader)
    }
}
