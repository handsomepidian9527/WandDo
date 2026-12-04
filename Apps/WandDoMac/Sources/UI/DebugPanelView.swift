import SwiftUI
import WandDoCore

struct DebugPanelView: View {
    @Bindable var debug: DebugPreviewController
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("把滑鼠移到要測試的視窗上，光球會跟著滑鼠，視窗會亮起外框。按「抓取」鎖定後，移動滑鼠會拖曳視窗，快速揮動會排版；也可以按下面的按鈕。")
                .font(.callout)
                .foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 2) {
                Text("目前目標").font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
                Text(debug.targetDescription)
                    .font(.headline)
                    .foregroundStyle(WandDoSettingsColors.primaryColor)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)

            Picker("主題", selection: $model.theme) {
                ForEach(WandDoTheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("光球主題")

            Toggle("模擬「減少動態效果」", isOn: $debug.simulateReduceMotion)
                .foregroundStyle(WandDoSettingsColors.primaryColor)

            HStack {
                Button("顯示光球") { debug.showOrb() }
                    .accessibilityLabel("在主螢幕中央顯示光球")
                Button(debug.isGrabbing ? "放開（結束 Squeeze）" : "抓取（模擬 Squeeze）") { debug.toggleGrab() }
                    .accessibilityLabel(debug.isGrabbing ? "放開目前抓取的視窗" : "抓取目前目標視窗")
            }

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Color.clear.frame(height: 1)
                    flickButton("最大化", "arrow.up.left.and.arrow.down.right", .maximize)
                    Color.clear.frame(height: 1)
                }
                GridRow {
                    flickButton("左半屏", "rectangle.lefthalf.inset.filled", .snapLeft)
                    flickButton("最小化", "arrow.down.right.and.arrow.up.left", .minimize)
                    flickButton("右半屏", "rectangle.righthalf.inset.filled", .snapRight)
                }
            }

            Button {
                debug.cast()
            } label: {
                Label("拋到另一個螢幕（Cast）", systemImage: "arrow.up.forward.app")
                    .frame(maxWidth: .infinity)
            }
            .disabled(!debug.castAvailable)
            .accessibilityLabel("將目標視窗拋到另一個螢幕")
            .accessibilityHint(debug.castAvailable ? "" : "目前只有一個螢幕，請先接上副螢幕或 BetterDisplay 虛擬螢幕")

            if !debug.castAvailable {
                Text("只偵測到一個螢幕，Cast 無法測試。可用 BetterDisplay 建立虛擬螢幕。")
                    .font(.caption)
                    .foregroundStyle(WandDoSettingsColors.secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.isAccessibilityGranted {
                Text("尚未授權「輔助使用」，排版按鈕無法移動視窗。請到選單「權限與設定…」處理。")
                    .font(.caption)
                    .foregroundStyle(WandDoSettingsColors.primaryColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.lastEvent.isEmpty {
                Divider()
                Text(model.lastEvent)
                    .font(.caption)
                    .foregroundStyle(WandDoSettingsColors.secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("最近事件：\(model.lastEvent)")
            }
        }
        .padding(16)
        .frame(width: 340)
        .background(WandDoSettingsColors.backgroundColor)
        .preferredColorScheme(.dark)
    }

    private func flickButton(_ title: String, _ symbol: String, _ action: WindowAction) -> some View {
        Button {
            debug.flick(action)
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("將目標視窗\(title)")
    }
}
