import CoreGraphics
import Foundation
import Observation
import WandDoCore

enum GrabMode: String, CaseIterable, Identifiable {
    /// 捏住期間抓取，放開時判定快甩。
    case hold
    /// 捏一下鎖定，之後快甩立刻觸發；再捏一下取消。
    case toggle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hold: "按住抓取"
        case .toggle: "點一下鎖定"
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
        grabMode = defaults.string(forKey: Keys.grabMode).flatMap(GrabMode.init(rawValue:)) ?? .hold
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
        static let flickSpeed = "wanddo.flickSpeed"
        static let castSpeed = "wanddo.castSpeed"
        static let autoConnect = "wanddo.autoConnect"
        static let lastMac = "wanddo.lastMacName"
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
