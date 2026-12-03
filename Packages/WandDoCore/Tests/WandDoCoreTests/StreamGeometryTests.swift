import CoreGraphics
import Testing
@testable import WandDoCore

@Suite("StreamGeometry")
struct StreamGeometryTests {
    @Test func padNativeSizeIsKept() {
        let s = StreamGeometry.outputSize(pointSize: CGSize(width: 1180, height: 820), backingScale: 2)
        #expect(s.width == 2360 && s.height == 1640)
    }

    @Test func largeDisplaysAreCappedKeepingAspect() {
        let s = StreamGeometry.outputSize(pointSize: CGSize(width: 1920, height: 1080), backingScale: 2)   // 3840x2160
        #expect(s.width == 2880 && s.height == 1620)
    }

    @Test func resultsAreAlwaysEven() {
        let s = StreamGeometry.outputSize(pointSize: CGSize(width: 1470, height: 956), backingScale: 2)    // 2940x1912 → 2880x1873.2
        #expect(s.width == 2880 && s.height == 1872)
        let odd = StreamGeometry.outputSize(pointSize: CGSize(width: 1001, height: 601), backingScale: 1)
        #expect(odd.width % 2 == 0 && odd.height % 2 == 0)
    }

    @Test func invalidInputFallsBackToMinimum() {
        let s = StreamGeometry.outputSize(pointSize: .zero, backingScale: 2)
        #expect(s.width == 2 && s.height == 2)
    }
}
