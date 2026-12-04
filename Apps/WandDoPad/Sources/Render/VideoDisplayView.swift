import AVFoundation
import SwiftUI
import UIKit

/// 全螢幕影像畫布：`AVSampleBufferDisplayLayer` 顯示串流，並掛載 Hover 與 Pencil Squeeze。
final class VideoDisplayView: UIView, UIPencilInteractionDelegate {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        // layerClass 保證型別
        layer as! AVSampleBufferDisplayLayer
    }

    private let engine: PencilEngine

    init(engine: PencilEngine) {
        self.engine = engine
        super.init(frame: .zero)
        backgroundColor = .black
        isOpaque = true
        displayLayer.videoGravity = .resizeAspect   // 黑邊由 PencilCoordinateMapper 處理
        isAccessibilityElement = true
        accessibilityLabel = "Mac 螢幕串流"
        accessibilityHint = "用手指或 Apple Pencil 在玻璃上拖曳瞄準視窗，捏筆身鎖定，移動拖曳視窗，快速揮動排版或移到其他螢幕"

        // 觸碰玻璃（手指或 Apple Pencil 筆尖）拖曳：主要的 iPad 端瞄準方式。
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [UITouch.TouchType.direct, .pencil].map { NSNumber(value: $0.rawValue) }
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)

        // 懸浮（Apple Pencil 約 1 公分內，或指標）：選配，預設關閉，由 PencilEngine 依設定決定是否處理。
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

        // Pencil Pro 的 Squeeze。
        addInteraction(UIPencilInteraction(delegate: self))

        engine.attach(to: self)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        engine.pointer(.hover, state: recognizer.state, location: recognizer.location(in: self), zOffset: recognizer.zOffset)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        engine.pointer(.touch, state: recognizer.state, location: recognizer.location(in: self))
    }

    // MARK: UIPencilInteractionDelegate

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        // hoverPose 的座標在這個 view 的座標系；沒有時引擎會退回最後一次 Hover 位置。
        engine.squeeze(phase: squeeze.phase, location: squeeze.hoverPose?.location, timestamp: squeeze.timestamp)
    }
}

struct VideoCanvas: UIViewRepresentable {
    let session: PadSession
    let settings: PadSettings

    func makeUIView(context: Context) -> VideoDisplayView {
        let engine = PencilEngine(session: session, settings: settings)
        let view = VideoDisplayView(engine: engine)
        session.pipeline.attach(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: VideoDisplayView, context: Context) {}
}
