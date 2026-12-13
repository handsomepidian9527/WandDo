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
                gestureSection
                faceGuardSection
                streamSection
                workspaceSection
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

            Text("用劍指（食指與中指併攏伸直）在鏡頭前瞄準，螢幕上的魔法光球會跟著你的手。對準視窗後，拇指與食指捏合，或輕捏 Apple Pencil Pro 筆身，就能鎖定。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            if model.displays.count > 1 {
                Text("已偵測 \(model.displays.count) 塊螢幕：\(model.displays.map(\.name).joined(separator: " ↔ ")) — 可直接拖曳或甩向相鄰螢幕")
                    .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
            } else {
                Text("在 macOS 控制中心開啟 Sidecar 即可將 iPad 變為延伸螢幕，或選配安裝 WandDoPad")
                    .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
            }

            Picker("瞄準範圍", selection: $model.trackingDisplayPreference) {
                Text("所有螢幕").tag(DisplayID?.none)
                ForEach(model.displays) { Text($0.name).tag(Optional($0.id)) }
            }
            .accessibilityLabel("鏡頭魔杖的瞄準範圍")

            slider("手的移動範圍", value: $model.cameraReach, range: 0.4...1.0, step: 0.05,
                   display: "\(Int(model.cameraReach * 100))%", hint: "佔有效範圍的比例。越小，手動得越少就能掃過整個螢幕")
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

    // MARK: 2a. 手勢

    private var gestureSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("手勢")

            twoHandCard

            Picker("手部模式", selection: $model.handMode) {
                ForEach(HandMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .accessibilityLabel("手部模式")
            Text(model.handMode.detail)
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            Picker("瞄準方式", selection: $model.aimStyle) {
                ForEach(AimStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("瞄準方式")
            Text(model.aimStyle.detail)
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(isOn: $model.invertChirality) {
                Text("左右手對調").foregroundStyle(WandDoSettingsColors.primaryColor)
            }
            .accessibilityHint("如果你舉右手卻被認成左手，就打開這個")

            VStack(alignment: .leading, spacing: 4) {
                row("目前追蹤", model.hands.summary)
                row("iPad 鏡頭協作", model.hands.padCameraActive ? "已收到協作資料（不傳影像）" : "未啟用")
                if model.hands.activeSource != nil {
                    let bounds = model.trackingBounds
                    row("目前瞄準螢幕", model.displays.first { $0.bounds == bounds }?.name ?? "所有螢幕")
                }
            }

            slider("辨識信心門檻", value: $model.handMinimumConfidence, range: 0.1...0.8, step: 0.05,
                   display: "\(Int(model.handMinimumConfidence * 100))%",
                   hint: "手被遮住或太暗時，信心低於這個值就暫停動作並顯示「看不清楚」。常誤判就調高，常說看不清楚就調低")
            row("目前信心", model.hands.trackedHand.map { "\(Int($0.confidence * 100))%" } ?? "—")

            Text("忽略區").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
            Text("預設忽略畫面下方 46%。舉手後稍微放低，仍會繼續追蹤。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
            if model.ignoreBottom == 0.25 {
                Button("目前沿用 25%，將下方忽略區改為 46%") {
                    model.ignoreBottom = ActiveTrackingRegion.default.bottom
                }
            }
            slider("上方", value: $model.ignoreTop, range: 0...0.6, step: 0.01,
                   display: "\(Int(model.ignoreTop * 100))%", hint: "忽略鏡頭畫面最上面的這一段")
            slider("下方（鍵盤區）", value: $model.ignoreBottom, range: 0...0.6, step: 0.01,
                   display: "\(Int(model.ignoreBottom * 100))%", hint: "斜擺時鏡頭看得到鍵盤，就把這個調大")
            slider("左側", value: $model.ignoreLeft, range: 0...0.6, step: 0.01,
                   display: "\(Int(model.ignoreLeft * 100))%", hint: "忽略畫面左邊（你的左手邊）")
            slider("右側", value: $model.ignoreRight, range: 0...0.6, step: 0.01,
                   display: "\(Int(model.ignoreRight * 100))%", hint: "忽略畫面右邊（你的右手邊）")
            Button("忽略區恢復預設") { model.resetIgnoreRegion() }
                .accessibilityLabel("將忽略區恢復預設值")

            Text("手勢速查").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
            VStack(alignment: .leading, spacing: 4) {
                cheat("① 單手自然舉到上方有效區（不用特殊手勢）", "光球約 0.15 秒後浮現，並吸附高亮視窗")
                cheat("② 握拳或捏合並按住", "抓住視窗，手移到哪視窗跟到哪")
                cheat("② 張開手", "放下；放開前手帶著明顯速度，就順勢左／右半屏、最大化、最小化，朝副螢幕＝拋飛")
                cheat("③ 雙手都握拳或捏合，拉開／合攏（不用先抓視窗）", "放大／縮小；拉很大放開＝最大化，縮很小放開＝最小化")
                cheat("③ 雙手張掌，快速向外一撥", "視窗散開（Mission Control）；之後單手指向、握拳選取，快速橫拂取消")
                cheat("④ 單手張掌，快速左右橫拂（目前暫停）", "實機體驗待優化，已暫時停用避免干擾跨屏移動")
                cheat("Apple Pencil Pro 輕捏（Squeeze）", "抓取與放開；手只負責帶著視窗移動，張掌放開")
            }
            Text("手被遮蔽或移出鏡頭，1.5 秒內不會自動放下；單幀漏判不會掉鎖（張開要持續約 0.15 秒、其他姿勢要持續約 0.25 秒才放開）。雙手縮放要「兩手都握拳或捏合」，講話時比畫不會誤縮放。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)

            Picker("單掌橫拂（目前暫停）", selection: $model.palmSwipeAction) {
                ForEach(PalmSwipeAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(true)
            .accessibilityLabel("單掌橫拂的動作（目前暫停）")
            Button("叫出浮動面板（含 Safari 分頁操作）") { model.hands.openPaletteFromUI() }
                .accessibilityHint("手勢不再提供叫出面板的動作，改由這裡叫出；叫出後用手指向項目、握拳或捏合確認")
        }
    }

    // MARK: 2a-1. 雙手

    private var twoHandCard: some View {
        let hands = model.hands
        let report = hands.activeSource == .pad ? hands.padReport : hands.macReport
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $model.twoHandEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("雙手模式（用兩隻手縮放視窗）").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
                    Text(model.twoHandEnabled
                         ? "目前：雙手模式。一隻手瞄準與拖曳，另一隻手加入就能縮放。"
                         : "目前：單手模式（\(model.handMode.title)）。第二隻手不會被使用。")
                        .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("雙手模式")

            row("鏡頭看到", "\(report.seen) 隻手")
            row("目前可用", "\(report.usable) 隻手")
            ForEach(report.hands, id: \.trackID) { entry in
                row(HandCoordinator.sideName(entry.chirality), handLine(entry))
            }
            if model.twoHandEnabled, let hint = hands.gestureHint {
                row("雙手縮放", hint)
            }

            DisclosureGroup("診斷（信心、忽略原因、鏡頭來源）") {
                VStack(alignment: .leading, spacing: 6) {
                    row("負責的鏡頭", hands.activeSource.map { $0 == .mac ? "Mac 鏡頭" : "iPad 鏡頭" } ?? "—")
                    diagnostics("Mac 鏡頭", hands.macReport)
                    if hands.padCameraActive { diagnostics("iPad 鏡頭", hands.padReport) }
                    Text("平均信心是全部 21 個關節的平均；關鍵點信心是拇指尖、食指尖、手腕、中指根部裡最低的一個。雙手縮放看的是關鍵點信心。只顯示關鍵點數值，沒有任何影像。")
                        .font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            }
            .foregroundStyle(WandDoSettingsColors.primaryColor)
        }
        .padding(14)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func handLine(_ entry: TrackedHandReport) -> String {
        if let exclusion = entry.exclusion { return "未使用：\(exclusion.text)" }
        let minimum = Float(model.handMinimumConfidence)
        if entry.hand.confidence < minimum || !entry.hand.keyJointsClear(minimum: minimum) {
            return "暫時看不清楚"
        }
        let locked = model.hands.isLockedByHand
        let role: String = switch (entry.role, locked) {
        case (.primary, true): "主手・拖曳"
        case (.secondary, true): "另一隻手・準備加入縮放"
        case (.primary, false): "主手・瞄準"
        default: "另一隻手・待命"
        }
        return "\(role)・\(HandCoordinator.postureName(entry.hand.posture))"
    }

    private func diagnostics(_ title: String, _ report: HandTrackingReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title)：看到 \(report.seen)、可用 \(report.usable)").font(.callout.weight(.semibold))
                .foregroundStyle(WandDoSettingsColors.primaryColor)
            ForEach(report.hands, id: \.trackID) { entry in
                let key = entry.hand.keyJointConfidence.map { "\(Int($0 * 100))%" } ?? "—"
                let role = entry.role.map { $0 == .primary ? "主手" : "另一隻手" } ?? "未使用"
                Text("#\(entry.trackID) \(HandCoordinator.sideName(entry.chirality))｜\(HandCoordinator.postureName(entry.hand.posture))｜平均 \(Int(entry.hand.confidence * 100))%｜關鍵點 \(key)｜\(role)\(entry.exclusion.map { "（\($0.text)）" } ?? "")")
                    .font(.caption.monospacedDigit()).foregroundStyle(WandDoSettingsColors.secondaryColor)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(WandDoSettingsColors.secondaryColor)
            Spacer()
            Text(value).foregroundStyle(WandDoSettingsColors.primaryColor)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func cheat(_ gesture: String, _ action: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(gesture).font(.callout.weight(.semibold)).foregroundStyle(WandDoSettingsColors.primaryColor)
            Text("→ \(action)").font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 2b-1. 人臉防護

    private var faceGuardSection: some View {
        let guardController = model.faceGuard
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("人臉防護（本機）")
            Text("全部在這台 Mac 離線運算，不保存任何照片，不上傳。它是降低旁人誤觸與誤用的輔助，不是安全鎖。")
                .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: Bindable(guardController).basicEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("基礎防護：沒人、多人、頭轉太側就暫停手勢").foregroundStyle(WandDoSettingsColors.primaryColor)
                    Text("頭轉角超過約 ±45° 才算轉開（大螢幕、側邊螢幕都不會被誤判）。需要前置鏡頭開著。")
                        .font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
                }
            }
            .accessibilityLabel("人臉基礎防護")
            row("目前狀態", guardController.statusText)
            if let error = guardController.storeError {
                Text(error).font(.callout).foregroundStyle(Color.orange)
            }

            DisclosureGroup("進階：只接受我本人（預設關閉）") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("先註冊三個角度（正面、看主螢幕、看側邊的大螢幕或 iPad），之後非本人的臉在畫面中時，手勢會被忽略。比對用的是 Vision 的影像特徵向量，只存在 macOS Keychain，不是照片。它擋不住照片，也可能把長得像的人當成你，所以請當成「減少旁人誤用」，不要當成安全鎖。若你只用 iPad 鏡頭、Mac 鏡頭沒開，啟用後手勢會一律暫停。")
                        .font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                        .fixedSize(horizontal: false, vertical: true)
                    row("已註冊樣本", "\(guardController.enrolledCount) 筆")

                    if guardController.isEnrolling {
                        Text(guardController.enrollment.currentStep?.title ?? "完成")
                            .font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
                        if let message = guardController.enrollmentMessage {
                            Text(message).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                        }
                        HStack {
                            Button("擷取這一角度") { guardController.captureCurrentStep() }
                            Button("取消註冊") { guardController.cancelEnrollment() }
                        }
                    } else {
                        if let message = guardController.enrollmentMessage {
                            Text(message).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                        }
                        HStack {
                            Button(guardController.enrolledCount > 0 ? "重新註冊我的臉" : "註冊我的臉（3 個角度）") { guardController.beginEnrollment() }
                            Button("一鍵永久清除已註冊的人臉特徵", role: .destructive) { guardController.clearEnrolledFaces() }
                                .disabled(guardController.enrolledCount == 0)
                        }
                    }

                    Toggle(isOn: Bindable(guardController).ownerEnabled) {
                        Text("只接受我本人").foregroundStyle(WandDoSettingsColors.primaryColor)
                    }
                    .disabled(guardController.enrolledCount == 0)
                    .accessibilityLabel("只接受已註冊的本人")
                    slider("比對寬鬆度", value: Bindable(guardController).ownerThreshold, range: 0.1...1.2, step: 0.05,
                           display: String(format: "%.2f", guardController.ownerThreshold),
                           hint: "特徵距離小於這個值才算本人，越大越寬鬆。距離的大小因環境而異：站在鏡頭前看下方「最近一次距離」，把門檻設在它之上一點；請別人來看看他的距離，確認會被擋下。")
                    row("最近一次距離", guardController.lastOwnerDistance.map { String(format: "%.2f", $0) } ?? "—")
                }
                .padding(.top, 4)
            }
            .foregroundStyle(WandDoSettingsColors.primaryColor)
        }
    }

    // MARK: 2c. 延伸桌面

    private var workspaceSection: some View {
        let assessment = model.workspaceAssessment
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("延伸桌面")
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: assessment.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(assessment.isReady ? Color.green : Color.orange)
                    .accessibilityHidden(true)
                Text(assessment.headline).font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
            }
            ForEach(assessment.guidance, id: \.self) { line in
                Text(line).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Safari 分頁操作").font(.headline).foregroundStyle(WandDoSettingsColors.primaryColor)
            Text(model.safariAutomationText).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
            Text("用浮動面板的「分頁 → 新視窗／另一個視窗」。做法是在目的地用網址開分頁，成功後才關掉原分頁，所以捲動位置與表單內容不會跟過去；私密視窗與只有一個分頁的視窗不支援。")
                .font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 2b. 串流

    private var streamSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("串流目標顯示器")
            Toggle(isOn: $model.virtualDisplayEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("建立 iPad 專用延伸虛擬螢幕").foregroundStyle(WandDoSettingsColors.primaryColor)
                    Text("1194×834 @2x、60Hz，延伸模式（不是鏡像），開啟後自動串流它。關閉或結束 WandDo 時會移除。這是整個專案唯一用到系統私有介面的功能（CGVirtualDisplay），日後 macOS 更新可能失效，失效時只會顯示原因，不影響其他功能。")
                        .font(.caption).foregroundStyle(WandDoSettingsColors.secondaryColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityLabel("建立 iPad 專用延伸虛擬螢幕")
            if let status = model.virtualDisplayStatus {
                Text(status).font(.callout).foregroundStyle(WandDoSettingsColors.secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("串流目標顯示器", selection: $model.streamDisplayPreference) {
                Text(model.automaticLabel).tag(DisplayID?.none)
                ForEach(model.displays) { Text(model.displayLabel($0)).tag(Optional($0.id)) }
            }
            .disabled(model.virtualDisplayEnabled)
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


extension HandMode {
    var title: String {
        switch self {
        case .rightOnly: "僅右手"
        case .leftOnly: "僅左手"
        case .autoSingle: "自動單手"
        case .twoHand: "雙手模式（Two-Hand）"
        }
    }

    var detail: String {
        switch self {
        case .rightOnly: "只追蹤右手，左手一律忽略。"
        case .leftOnly: "只追蹤左手，右手一律忽略。"
        case .autoSingle: "鎖定第一隻出現的手，之後忽略另一隻，兩隻手不會搶同一顆光球。"
        case .twoHand: "一隻手瞄準與抓甩；兩隻手都握拳或捏合，拉開或合攏就能縮放視窗（不用先抓視窗），雙手張掌向外一撥可散開視窗。"
        }
    }
}

extension AimStyle {
    var title: String {
        switch self {
        case .sword: "徒手（自然舉手）"
        case .free: "自由指向／持筆"
        }
    }

    var detail: String {
        switch self {
        case .sword: "單手自然舉進上方有效區，穩定約 0.15 秒光球就浮現。握拳或捏合是抓取，光球停住。下方的鍵盤區會被忽略，打字不會誤觸。"
        case .free: "手在畫面中就跟著移動，追蹤握筆處（拇指與食指指尖的中點）。握筆本身就像捏合或握拳，所以這個模式停用純手勢抓取，請用 Apple Pencil 的 Squeeze 抓取；手只負責帶著視窗移動，張掌放開。"
        }
    }
}
