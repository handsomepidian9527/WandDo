import CoreGraphics
import Foundation
import Observation
import WandDoCore

enum GrabMode: String, CaseIterable, Identifiable {
    /// 捏一下鎖定，之後可以拖曳或快揮；快揮完成會自動解鎖，也可以再捏一下放開。（預設）
    case toggle
    /// 捏住期間抓取，放開時判定快甩。
    case hold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hold: "按住抓取"
        case .toggle: "捏一下鎖定"
        }
    }
}

/// 手感設定。全部即時生效並持久化。
@MainActor
@Observable
final class PadSettings {
    static let flickSpeedRange: ClosedRange<Double> = 200...2000
    static let castSpeedRange: ClosedRange<Double> = 600...5000
    /// Cast 門檻至少要比 Flick 門檻高這麼多，否則兩者分不開。
    static let minimumCastMargin = 200.0

    @ObservationIgnored private let defaults: UserDefaults

    var grabMode: GrabMode {
        didSet { defaults.set(grabMode.rawValue, forKey: Keys.grabMode) }
    }

    /// iPad 前鏡頭協作追蹤：用 iPad 前鏡頭在本機偵測手，只把關鍵點摘要傳給 Mac（不傳影像）。預設關閉。
    var cameraAssist: Bool {
        didSet { defaults.set(cameraAssist, forKey: Keys.cameraAssist) }
    }

    /// 以 Apple Pencil 懸浮（約 1 公分內）瞄準。預設關閉：觸碰玻璃與 Mac 鏡頭魔杖是主要的瞄準方式。
    var hoverEnabled: Bool {
        didSet { defaults.set(hoverEnabled, forKey: Keys.hoverEnabled) }
    }

    var flickSpeed: Double {
        didSet {
            let clamped = flickSpeed.clamped(to: Self.flickSpeedRange)
            if clamped != flickSpeed { flickSpeed = clamped; return }
            defaults.set(flickSpeed, forKey: Keys.flickSpeed)
            if castSpeed < flickSpeed + Self.minimumCastMargin { castSpeed = flickSpeed + Self.minimumCastMargin }
        }
    }

    var castSpeed: Double {
        didSet {
            let clamped = castSpeed.clamped(to: max(Self.castSpeedRange.lowerBound, flickSpeed + Self.minimumCastMargin)...Self.castSpeedRange.upperBound)
            if clamped != castSpeed { castSpeed = clamped; return }
            defaults.set(castSpeed, forKey: Keys.castSpeed)
        }
    }

    /// 使用者主動按「中斷」後為 false，不會在下次啟動時自動連回。
    var autoConnect: Bool {
        didSet { defaults.set(autoConnect, forKey: Keys.autoConnect) }
    }

    var lastMacName: String? {
        didSet { defaults.set(lastMacName, forKey: Keys.lastMac) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let defaultConfig = FlickConfiguration()
        grabMode = defaults.string(forKey: Keys.grabMode).flatMap(GrabMode.init(rawValue:)) ?? .toggle
        hoverEnabled = defaults.object(forKey: Keys.hoverEnabled) as? Bool ?? false
        cameraAssist = defaults.object(forKey: Keys.cameraAssist) as? Bool ?? false
        let flick = defaults.object(forKey: Keys.flickSpeed) as? Double ?? Double(defaultConfig.flickSpeed)
        let cast = defaults.object(forKey: Keys.castSpeed) as? Double ?? Double(defaultConfig.castSpeed)
        let flickValue = flick.clamped(to: Self.flickSpeedRange)
        flickSpeed = flickValue
        castSpeed = max(cast, flickValue + Self.minimumCastMargin).clamped(to: Self.castSpeedRange)
        autoConnect = defaults.object(forKey: Keys.autoConnect) as? Bool ?? true
        lastMacName = defaults.string(forKey: Keys.lastMac)
    }

    func resetSpeeds() {
        let d = FlickConfiguration()
        flickSpeed = Double(d.flickSpeed)
        castSpeed = Double(d.castSpeed)
    }

    var flickConfiguration: FlickConfiguration {
        var c = FlickConfiguration()
        c.flickSpeed = CGFloat(flickSpeed)
        c.castSpeed = CGFloat(castSpeed)
        return c
    }

    private enum Keys {
        static let grabMode = "wanddo.grabMode"
        static let hoverEnabled = "wanddo.hoverEnabled"
        static let cameraAssist = "wanddo.cameraAssist"
        static let flickSpeed = "wanddo.flickSpeed"
        static let castSpeed = "wanddo.castSpeed"
        static let autoConnect = "wanddo.autoConnect"
        static let lastMac = "wanddo.lastMacName"
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
