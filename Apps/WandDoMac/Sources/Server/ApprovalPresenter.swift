import AppKit

/// 首次連線核准（Trust-on-First-Use）。同一時間只顯示一個提示；其他陌生裝置會直接被拒絕，避免區網內洗版。
@MainActor
final class ApprovalPresenter {
    private var isPresenting = false
    /// 使用者沒回應時自動拒絕的秒數。
    private let timeout: TimeInterval = 60

    /// 按鈕與鍵位：只有「拒絕」綁定 Esc；沒有任何按鈕綁定 Return，
    /// 避免使用者正在打字時按到 Return 就誤核准。
    static func configure(_ alert: NSAlert) {
        let deny = alert.addButton(withTitle: "拒絕")
        let allow = alert.addButton(withTitle: "允許並記住此裝置")
        deny.keyEquivalent = "\u{1b}"
        allow.keyEquivalent = ""
        alert.window.defaultButtonCell = nil   // NSAlert 預設會把第一個按鈕設為 Return 預設鍵
        deny.setAccessibilityLabel("拒絕此裝置連線")
        allow.setAccessibilityLabel("允許此裝置控制這台 Mac 並記住")
    }

    /// - Returns: true 表示使用者允許。忙碌中、逾時、拒絕皆為 false。
    func request(deviceName: String, clientId: UUID) async -> Bool {
        guard !isPresenting else { return false }
        isPresenting = true
        defer { isPresenting = false }

        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { NSApp.abortModal() }
        }
        defer { timeoutTask.cancel() }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "允許「\(deviceName)」控制這台 Mac？"
        alert.informativeText = """
        這是此裝置第一次連線。允許後，它可以高亮、移動、縮放與最小化你的視窗，之後會自動信任。

        只允許你認得的裝置。裝置識別碼：\(clientId.uuidString.prefix(8))…
        （\(Int(timeout)) 秒內沒有回應會自動拒絕）
        """
        Self.configure(alert)

        // MenuBar App 不是前景 App，對話框可能被其他視窗蓋住；提高層級並強制排到最前面。
        NSApp.activate(ignoringOtherApps: true)
        alert.window.level = .floating
        alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        alert.window.orderFrontRegardless()
        return alert.runModal() == .alertSecondButtonReturn
    }
}
