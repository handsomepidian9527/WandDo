import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

private func display(_ id: DisplayID, _ frame: CGRect, primary: Bool = false) -> DisplayInfo {
    DisplayInfo(id: id, name: "D\(id)", bounds: frame, visibleBounds: frame.insetBy(dx: 0, dy: 0), backingScale: 2, isPrimary: primary)
}

private func state(_ id: DisplayID, primary: Bool = false, mirrored: Bool = false) -> WorkspaceDisplayState {
    WorkspaceDisplayState(id: id, name: "D\(id)", isPrimary: primary, isMirrored: mirrored)
}

@Suite("WorkspaceAssessment：真正的延伸桌面")
struct WorkspaceAssessmentTests {
    @Test func aSingleDisplayCannotBeASecondDesktop() {
        let a = WorkspaceAssessment.assess(displays: [state(1, primary: true)], streamedID: 1)
        #expect(a.status == .singleDisplay)
        #expect(!a.isReady)
        // 白話交代：WandDo 不會自己建立桌面；需要延伸顯示器；不建議 Sidecar
        let text = a.guidance.joined()
        #expect(text.contains("不會自己建立"))
        #expect(text.contains("延伸顯示器"))
        #expect(text.contains("Sidecar"))
    }

    @Test func mirroringIsNotTwoDesktops() {
        let a = WorkspaceAssessment.assess(displays: [state(1, primary: true, mirrored: true), state(2, mirrored: true)], streamedID: 2)
        #expect(a.status == .mirrored)
        #expect(!a.isReady)
    }

    @Test func streamingThePrimaryDisplayIsNotAnIndependentSecondScreen() {
        let a = WorkspaceAssessment.assess(displays: [state(1, primary: true), state(2)], streamedID: 1)
        #expect(a.status == .streamingPrimary)
        #expect(!a.isReady)
    }

    @Test func anExtendedSecondaryDisplayIsReady() {
        let a = WorkspaceAssessment.assess(displays: [state(1, primary: true), state(2)], streamedID: 2)
        #expect(a.status == .extended(streamedName: "D2"))
        #expect(a.isReady)
    }

    @Test func degenerateInputs() {
        #expect(WorkspaceAssessment.assess(displays: [], streamedID: nil).status == .noDisplays)
        #expect(WorkspaceAssessment.assess(displays: [state(1, primary: true), state(2)], streamedID: 99).status == .noDisplays)
    }
}

@Suite("QuartzGeometry.clamp：拖過兩塊螢幕不會掉進空隙")
struct PointerClampTests {
    // 主螢幕 1920×1080；副螢幕在右邊，但比較矮（0...800），所以右下角有一塊空隙。
    private let main = display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), primary: true)
    private let side = display(2, CGRect(x: 1920, y: 0, width: 1180, height: 800))

    @Test func pointsInsideAnyDisplayAreUntouched() {
        for p in [CGPoint(x: 10, y: 10), CGPoint(x: 1919, y: 500), CGPoint(x: 1920, y: 500), CGPoint(x: 3000, y: 799)] {
            #expect(QuartzGeometry.clamp(p, to: [main, side]) == p)
        }
    }

    @Test func aPointInTheEmptyCornerIsPulledOntoTheNearestDisplay() {
        let p = QuartzGeometry.clamp(CGPoint(x: 2500, y: 1000), to: [main, side])   // 副螢幕下方的空隙
        #expect(side.bounds.contains(p))
        #expect(p.x == 2500 && p.y == 799)
    }

    @Test func pointsFarOutsideLandOnTheEdgeOfTheNearestDisplay() {
        let p = QuartzGeometry.clamp(CGPoint(x: -500, y: -300), to: [main, side])
        #expect(p == CGPoint(x: 0, y: 0))
        let q = QuartzGeometry.clamp(CGPoint(x: 9999, y: 400), to: [main, side])
        #expect(q == CGPoint(x: 3099, y: 400))                                       // 右邊界是開區間，往內縮 1 點
    }

    @Test func negativeCoordinateDisplaysWork() {
        let left = display(3, CGRect(x: -1280, y: 100, width: 1280, height: 800))
        let p = QuartzGeometry.clamp(CGPoint(x: -1500, y: 50), to: [main, left])
        #expect(left.bounds.contains(p))
        #expect(p == CGPoint(x: -1280, y: 100))
    }

    @Test func noDisplaysLeavesThePointAlone() {
        #expect(QuartzGeometry.clamp(CGPoint(x: 5, y: 5), to: []) == CGPoint(x: 5, y: 5))
    }
}

@Suite("Palette：浮動控制面板")
struct PaletteTests {
    @Test func onlyUsableItemsAreOffered() {
        let bare = PaletteItems.make(hasTargetWindow: false, hasOtherDisplay: false, targetIsSafari: false, otherSafariWindowExists: false)
        #expect(bare.map(\.id) == ["overview", "spaceLeft", "spaceRight", "close"])           // 沒有目標視窗：只剩全域操作

        let single = PaletteItems.make(hasTargetWindow: true, hasOtherDisplay: false, targetIsSafari: false, otherSafariWindowExists: false)
        #expect(!single.contains { $0.action == .sendToOtherDisplay })                         // 單螢幕：不出現「送到另一個螢幕」
        #expect(!single.contains { $0.action == .tabToNewWindow })

        let dual = PaletteItems.make(hasTargetWindow: true, hasOtherDisplay: true, targetIsSafari: false, otherSafariWindowExists: true)
        #expect(dual.contains { $0.action == .sendToOtherDisplay })
        #expect(!dual.contains { $0.action == .tabToOtherWindow })                             // 不是 Safari：沒有分頁項目

        let safari = PaletteItems.make(hasTargetWindow: true, hasOtherDisplay: true, targetIsSafari: true, otherSafariWindowExists: false)
        #expect(safari.contains { $0.action == .tabToNewWindow })
        #expect(!safari.contains { $0.action == .tabToOtherWindow })                           // 沒有另一個 Safari 視窗可放
        let two = PaletteItems.make(hasTargetWindow: true, hasOtherDisplay: true, targetIsSafari: true, otherSafariWindowExists: true)
        #expect(two.contains { $0.action == .tabToOtherWindow })
        #expect(two.last?.action == .close)                                                    // 永遠有關閉
    }

    private var items: [PaletteItem] {
        PaletteItems.make(hasTargetWindow: true, hasOtherDisplay: true, targetIsSafari: true, otherSafariWindowExists: true)
    }

    @Test func thePanelStaysInsideTheScreenItAppearsOn() {
        let bounds = CGRect(x: 0, y: 25, width: 1920, height: 1055)
        for point in [CGPoint(x: 5, y: 30), CGPoint(x: 1915, y: 1075), CGPoint(x: 960, y: 500), CGPoint(x: -400, y: 5000)] {
            let layout = PaletteLayout.place(items: items, near: point, in: bounds)
            #expect(bounds.contains(CGPoint(x: layout.frame.minX, y: layout.frame.minY)))
            #expect(layout.frame.maxX <= bounds.maxX && layout.frame.maxY <= bounds.maxY)
            for i in layout.items.indices { #expect(layout.frame.contains(layout.itemFrame(at: i))) }
        }
    }

    @Test func itemsAreArrangedInAGridWithoutOverlap() {
        let layout = PaletteLayout.place(items: items, near: CGPoint(x: 900, y: 500), in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let frames = layout.items.indices.map(layout.itemFrame(at:))
        for i in frames.indices { for j in frames.indices where j > i { #expect(!frames[i].intersects(frames[j])) } }
        #expect(frames[0].minY == frames[1].minY && frames[0].minX < frames[1].minX)         // 同一列由左到右
        #expect(frames[3].minY > frames[0].minY)                                              // 第四個換到下一列
    }

    @Test func hitTestingFindsTheItemUnderThePointer() {
        let layout = PaletteLayout.place(items: items, near: CGPoint(x: 900, y: 500), in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let target = layout.itemFrame(at: 4)
        #expect(layout.index(at: CGPoint(x: target.midX, y: target.midY)) == 4)
        #expect(layout.index(at: CGPoint(x: layout.frame.minX - 50, y: layout.frame.minY - 50)) == nil)
        #expect(layout.index(at: CGPoint(x: target.maxX + 3, y: target.midY)) == nil)         // 項目之間的縫隙不算
    }

    @Test func highlightNeedsADwellAndResistsJitterAtTheEdge() {
        let layout = PaletteLayout.place(items: items, near: CGPoint(x: 900, y: 500), in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        var s = PaletteSelector()
        let a = layout.itemFrame(at: 0), b = layout.itemFrame(at: 1)
        #expect(s.update(pointer: CGPoint(x: a.midX, y: a.midY), layout: layout, now: 0) == nil)       // 剛到：還不高亮
        #expect(s.update(pointer: CGPoint(x: a.midX, y: a.midY), layout: layout, now: 0.1) == 0)       // 停留夠了
        // 在 A 的右緣外 4 點（縫隙裡）抖動：仍維持 A
        #expect(s.update(pointer: CGPoint(x: a.maxX + 4, y: a.midY), layout: layout, now: 0.12) == 0)
        // 真的移到 B 並停留：換成 B
        #expect(s.update(pointer: CGPoint(x: b.midX, y: b.midY), layout: layout, now: 0.2) == 0)
        #expect(s.update(pointer: CGPoint(x: b.midX, y: b.midY), layout: layout, now: 0.3) == 1)
    }
}

@Suite("SafariTabs：分頁操作（純邏輯）")
struct SafariTabTests {
    private let main = display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), primary: true)
    private let ipad = display(2, CGRect(x: 1920, y: 0, width: 1180, height: 820))

    // 由前到後：B 在最前面。
    private let b = SafariWindow(id: 20, frame: CGRect(x: 1000, y: 100, width: 700, height: 600), tabCount: 3, currentTabIndex: 1)
    private let a = SafariWindow(id: 10, frame: CGRect(x: 100, y: 100, width: 800, height: 600), tabCount: 4, currentTabIndex: 2)

    @Test func scriptsContainOnlyIntegersAndOrderTheCloseAfterTheCreate() {
        let detach = SafariScript.detachTab(windowID: 10, tabIndex: 3, frame: CGRect(x: 1950, y: 40, width: 800, height: 600))
        #expect(detach.contains("first window whose id is 10"))
        #expect(detach.contains("{1950, 40, 2750, 640}"))
        let create = try! #require(detach.range(of: "make new document"))
        let close = try! #require(detach.range(of: "close tab 3"))
        #expect(create.lowerBound < close.lowerBound)                      // 先建立，成功了才關原分頁

        let move = SafariScript.moveTab(fromWindowID: 10, tabIndex: 2, toWindowID: 20)
        let makeTab = try! #require(move.range(of: "make new tab"))
        let closeSrc = try! #require(move.range(of: "close tab 2"))
        #expect(makeTab.lowerBound < closeSrc.lowerBound)
    }

    @Test func unsafeCasesAreGuardedInsideTheScripts() {
        let detach = SafariScript.detachTab(windowID: 1, tabIndex: 1, frame: .zero)
        #expect(detach.contains("number \(SafariScript.noURLErrorNumber)"))       // 沒網址的分頁不動
        #expect(detach.contains("number \(SafariScript.singleTabErrorNumber)"))   // 只有一個分頁不動
        #expect(SafariScript.moveTab(fromWindowID: 1, tabIndex: 1, toWindowID: 2).contains("number \(SafariScript.noURLErrorNumber)"))
    }

    @Test func parsingToleratesGarbageLines() {
        let output = """
        10|100|100|900|700|4|2
        broken line
        20|1000|100|1700|700|3|1
        30|0|0|0|0|1|1
        40|a|b|c|d|1|1

        """
        let windows = SafariScript.parseWindows(output)
        #expect(windows.map(\.id) == [10, 20])                          // 壞行與零大小視窗被略過
        #expect(windows[0].frame == CGRect(x: 100, y: 100, width: 800, height: 600))
        #expect(windows[0].tabCount == 4 && windows[0].currentTabIndex == 2)
    }

    @Test func matchesACGWindowFrameToASafariWindow() {
        #expect(SafariScript.match(frame: CGRect(x: 102, y: 99, width: 801, height: 599), in: [b, a])?.id == 10)
        #expect(SafariScript.match(frame: CGRect(x: 500, y: 500, width: 300, height: 300), in: [b, a]) == nil)
    }

    @Test func droppingOnAnotherWindowsTabStripMovesTheTabInto() {
        let plan = TabDropPlanner.plan(sourceWindowID: 10, drop: CGPoint(x: 1300, y: 140), windows: [b, a], displays: [main, ipad])
        #expect(plan == .moveInto(windowID: 20))
    }

    @Test func droppingOnAnotherWindowsContentDetachesInsteadOfBuryingTheTab() {
        let plan = TabDropPlanner.plan(sourceWindowID: 10, drop: CGPoint(x: 1300, y: 500), windows: [b, a], displays: [main, ipad])
        if case .detach = plan {} else { Issue.record("應拆成新視窗：\(plan)") }
    }

    @Test func droppingBackOnTheSourceTabStripChangesNothing() {
        let plan = TabDropPlanner.plan(sourceWindowID: 10, drop: CGPoint(x: 300, y: 130), windows: [b, a], displays: [main, ipad])
        if case .cancel = plan {} else { Issue.record("應取消：\(plan)") }
    }

    @Test func detachingOntoTheOtherDisplayLandsInsideItsVisibleArea() throws {
        let plan = TabDropPlanner.plan(sourceWindowID: 10, drop: CGPoint(x: 3050, y: 790), windows: [a], displays: [main, ipad])
        guard case .detach(let frame) = plan else { Issue.record("應拆成新視窗：\(plan)"); return }
        #expect(ipad.visibleBounds.contains(frame.origin))
        #expect(frame.maxX <= ipad.visibleBounds.maxX && frame.maxY <= ipad.visibleBounds.maxY)
        #expect(frame.width <= ipad.visibleBounds.width && frame.height <= ipad.visibleBounds.height)   // 尺寸縮到放得下
    }

    @Test func aSingleTabWindowIsNeverTornApart() {
        let lonely = SafariWindow(id: 10, frame: a.frame, tabCount: 1, currentTabIndex: 1)
        let plan = TabDropPlanner.plan(sourceWindowID: 10, drop: CGPoint(x: 1300, y: 140), windows: [b, lonely], displays: [main, ipad])
        if case .cancel(let reason) = plan { #expect(reason.contains("拖曳視窗")) } else { Issue.record("應取消：\(plan)") }
    }

    @Test func aMissingSourceWindowCancels() {
        let plan = TabDropPlanner.plan(sourceWindowID: 999, drop: .zero, windows: [a, b], displays: [main])
        if case .cancel = plan {} else { Issue.record("應取消：\(plan)") }
    }
}
