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
        accessibilityHint = "使用 Apple Pencil 懸浮瞄準視窗，捏筆身抓取，快速甩動排版或移到其他螢幕"

        // 支援 iPad 懸浮：Apple Pencil 懸浮與指標（觸控板／滑鼠）都走這個。
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

        // Pencil Pro 的 Squeeze。
        addInteraction(UIPencilInteraction(delegate: self))

        engine.attach(to: self)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        engine.hover(state: recognizer.state, location: recognizer.location(in: self), zOffset: recognizer.zOffset)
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
