import Foundation
import Testing
@testable import WandDoCore

@Suite("WandDoTheme")
struct ThemeTests {

    @Test func hexParsingAndFormatting() throws {
        let c = try #require(WandDoColor(hexString: "#38BDF8"))
        #expect(c == WandDoColor(hex: 0x38BDF8))
        #expect(c.hexString == "#38BDF8")
        #expect(WandDoColor(hexString: "8b5cf6")?.hexString == "#8B5CF6")
        #expect(WandDoColor(hexString: "#12345") == nil)
        #expect(WandDoColor(hexString: "#GGGGGG") == nil)
    }

    @Test func arcaneDarkPaletteMatchesSpec() {
        let p = WandDoTheme.arcaneDark.palette
        #expect(p.accentStart.hexString == "#38BDF8")
        #expect(p.accentEnd.hexString == "#8B5CF6")
        #expect(p.highlight.hexString == "#E0F7FF")
        #expect(p.windowBorder.hexString == "#38BDF8")
    }

    @Test func starlightFantasyPaletteMatchesSpec() {
        let p = WandDoTheme.starlightFantasy.palette
        #expect(p.accentStart.hexString == "#FBBF24")
        #expect(p.highlight.hexString == "#FDE68A")
        #expect(p.accentEnd.hexString == "#A855F7")
        #expect(p.windowBorder.hexString == "#FBBF24")
    }

    @Test func defaultThemeIsArcaneDark() {
        #expect(WandDoTheme.default == .arcaneDark)
        #expect(WandDoTheme.allCases.count == 2)
    }

    @Test func rawValuesAreStableWireFormat() throws {
        #expect(WandDoTheme.arcaneDark.rawValue == "arcaneDark")
        #expect(WandDoTheme.starlightFantasy.rawValue == "starlightFantasy")
        let data = try JSONEncoder().encode(WandDoTheme.starlightFantasy)
        #expect(String(decoding: data, as: UTF8.self) == "\"starlightFantasy\"")
    }

    @Test func starlightAnimatesOnlyWithoutReduceMotion() {
        let full = WandDoTheme.starlightFantasy.effectStyle(reduceMotion: false)
        #expect(full.showsStarRing)
        #expect(full.starRingRotationPeriod != nil)
        #expect(full.emitsStardust)

        let reduced = WandDoTheme.starlightFantasy.effectStyle(reduceMotion: true)
        #expect(reduced.showsStarRing)                     // 靜態發光提示保留
        #expect(reduced.starRingRotationPeriod == nil)     // 不旋轉
        #expect(!reduced.emitsStardust)                    // 無粒子
        #expect(reduced.concentricRingCount == full.concentricRingCount)
    }

    @Test func arcaneHasNoStarRingOrDust() {
        for reduce in [false, true] {
            let s = WandDoTheme.arcaneDark.effectStyle(reduceMotion: reduce)
            #expect(!s.showsStarRing)
            #expect(s.starRingRotationPeriod == nil)
            #expect(!s.emitsStardust)
            #expect(s.concentricRingCount == 2)
        }
    }

    @Test func persistenceRoundTripAndFallback() throws {
        let suite = "wanddo.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(WandDoTheme.load(from: defaults) == .arcaneDark)
        WandDoTheme.starlightFantasy.save(to: defaults)
        #expect(WandDoTheme.load(from: defaults) == .starlightFantasy)

        defaults.set("unknownTheme", forKey: WandDoTheme.userDefaultsKey)
        #expect(WandDoTheme.load(from: defaults) == .arcaneDark)
    }

    @Test func settingsColorsMeetWCAGAA() {
        let bg = WandDoSettingsColors.background
        let min = WandDoSettingsColors.minimumTextContrast
        #expect(WandDoSettingsColors.primaryText.contrastRatio(with: bg) >= min)
        #expect(WandDoSettingsColors.secondaryText.contrastRatio(with: bg) >= min)
        // 主題強調色在深色設定背景上作為文字／圖示時也需達標
        for theme in WandDoTheme.allCases {
            #expect(theme.palette.accentStart.contrastRatio(with: bg) >= min)
            #expect(theme.palette.highlight.contrastRatio(with: bg) >= min)
        }
    }

    @Test func contrastRatioReferenceValues() {
        let black = WandDoColor(hex: 0x000000)
        let white = WandDoColor(hex: 0xFFFFFF)
        #expect(abs(black.contrastRatio(with: white) - 21) < 0.001)
        #expect(abs(white.contrastRatio(with: white) - 1) < 0.001)
    }
}
