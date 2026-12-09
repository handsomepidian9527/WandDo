import AppKit
import QuartzCore
import WandDoCore

/// 單一顯示器上的光球與視窗高亮繪製。全部用 Core Animation 圖層，座標為此面板的本地 AppKit 座標。
@MainActor
final class OrbCanvasView: NSView {
    private static let orbBox: CGFloat = 160

    private let highlightLayer = CAShapeLayer()
    private let previewLayer = CAShapeLayer()
    private let orbLayer = CALayer()
    private let glow = CAGradientLayer()
    private let ringOuter = CAShapeLayer()
    private let ringInner = CAShapeLayer()
    private let starRing = CAShapeLayer()
    private let core = CAGradientLayer()
    private let glint = CAShapeLayer()

    private var theme = WandDoTheme.default
    private var style = WandDoTheme.default.effectStyle(reduceMotion: false)
    private var reduceMotion = false
    private var isGrabbed = false
    private var highlightRect: CGRect?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.opacity = 0
        buildLayers()
        apply(theme: theme, reduceMotion: false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightLayer.frame = bounds
        previewLayer.frame = bounds
        if let highlightRect { highlightLayer.path = Self.roundedPath(highlightRect) }
        CATransaction.commit()
    }

    // MARK: 建構

    private func buildLayers() {
        guard let root = layer else { return }
        let box = Self.orbBox

        previewLayer.lineWidth = 2
        previewLayer.isHidden = true
        root.addSublayer(previewLayer)

        highlightLayer.lineWidth = 2.5
        highlightLayer.shadowOpacity = 0.9
        highlightLayer.shadowRadius = 14
        highlightLayer.shadowOffset = .zero
        highlightLayer.isHidden = true
        root.addSublayer(highlightLayer)

        orbLayer.bounds = CGRect(x: 0, y: 0, width: box, height: box)
        orbLayer.isHidden = true
        root.addSublayer(orbLayer)

        func place(_ l: CALayer, diameter: CGFloat) {
            l.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            l.position = CGPoint(x: box / 2, y: box / 2)
        }
        func circlePath(_ d: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: 0, y: 0, width: d, height: d), transform: nil) }

        place(glow, diameter: 128)
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.5, 1]
        orbLayer.addSublayer(glow)

        place(starRing, diameter: 96)
        starRing.path = circlePath(96)
        starRing.fillColor = nil
        starRing.lineWidth = 2
        starRing.lineCap = .round
        starRing.lineDashPattern = [1.5, 8]
        orbLayer.addSublayer(starRing)

        place(ringOuter, diameter: 68)
        ringOuter.path = circlePath(68)
        ringOuter.fillColor = nil
        ringOuter.lineWidth = 1
        orbLayer.addSublayer(ringOuter)

        place(ringInner, diameter: 46)
        ringInner.path = circlePath(46)
        ringInner.fillColor = nil
        ringInner.lineWidth = 1.5
        orbLayer.addSublayer(ringInner)

        place(core, diameter: 22)
        core.type = .radial
        core.startPoint = CGPoint(x: 0.4, y: 0.62)
        core.endPoint = CGPoint(x: 1.0, y: 0.0)
        let mask = CAShapeLayer()
        mask.path = circlePath(22)
        core.mask = mask
        orbLayer.addSublayer(core)

        place(glint, diameter: 8)
        glint.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 8, height: 5), transform: nil)
        glint.position = CGPoint(x: box / 2 - 4, y: box / 2 + 5)
        orbLayer.addSublayer(glint)
    }

    // MARK: 主題

    func apply(theme: WandDoTheme, reduceMotion: Bool) {
        self.theme = theme
        self.reduceMotion = reduceMotion
        style = theme.effectStyle(reduceMotion: reduceMotion)
        let p = theme.palette

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        glow.colors = [
            NSColor(p.accentStart.withAlpha(0.55)).cgColor,
            NSColor(p.accentEnd.withAlpha(0.20)).cgColor,
            NSColor(p.accentEnd.withAlpha(0)).cgColor,
        ]
        ringOuter.strokeColor = NSColor(p.accentEnd.withAlpha(0.6)).cgColor
        ringInner.strokeColor = NSColor(p.accentStart.withAlpha(0.9)).cgColor
        core.colors = [NSColor(p.highlight).cgColor, NSColor(p.accentStart).cgColor]
        glint.fillColor = NSColor(p.highlight.withAlpha(0.85)).cgColor

        starRing.strokeColor = NSColor(p.highlight.withAlpha(0.85)).cgColor
        starRing.isHidden = !style.showsStarRing

        previewLayer.fillColor = NSColor(p.accentStart.withAlpha(0.16)).cgColor
        previewLayer.strokeColor = NSColor(p.accentStart.withAlpha(0.75)).cgColor
        previewLayer.shadowColor = NSColor(p.accentStart).cgColor
        previewLayer.shadowOpacity = 0.5
        previewLayer.shadowRadius = 12
        highlightLayer.strokeColor = NSColor(p.windowBorder.withAlpha(0.95)).cgColor
        highlightLayer.fillColor = NSColor(p.windowBorder.withAlpha(0.07)).cgColor
        highlightLayer.shadowColor = NSColor(p.windowBorder).cgColor
        CATransaction.commit()

        updateAnimations()
    }

    /// 星環旋轉與光暈呼吸。「減少動態效果」開啟時全部停止，只留靜態發光。
    private func updateAnimations() {
        starRing.removeAnimation(forKey: "spin")
        glow.removeAnimation(forKey: "breathe")
        guard !reduceMotion else { return }

        if let period = style.starRingRotationPeriod {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = period
            spin.repeatCount = .infinity
            starRing.add(spin, forKey: "spin")
        }
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.7
        breathe.toValue = 1.0
        breathe.duration = 2.4
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(breathe, forKey: "breathe")
    }

    // MARK: 更新

    /// - Parameters:
    ///   - orbCenter: 光球中心（本地座標）。nil 代表光球不在這個顯示器上。
    ///   - highlight: 目標視窗外框（本地座標）。
    func update(orbCenter: CGPoint?, highlight: CGRect?, grabbed: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let orbCenter {
            orbLayer.position = orbCenter
            orbLayer.isHidden = false
        } else {
            orbLayer.isHidden = true
        }
        highlightRect = highlight
        if let highlight {
            highlightLayer.path = Self.roundedPath(highlight)
            highlightLayer.isHidden = false
        } else {
            highlightLayer.isHidden = true
        }
        CATransaction.commit()

        setGrabbed(grabbed)
    }

    func setSnapPreview(_ frame: CGRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.path = frame.map { Self.roundedPath($0) }
        previewLayer.isHidden = frame == nil
        CATransaction.commit()
    }

    private func setGrabbed(_ grabbed: Bool) {
        guard grabbed != isGrabbed else { return }
        isGrabbed = grabbed
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduceMotion ? 0 : 0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        func scale(_ s: CGFloat) -> CATransform3D { CATransform3DMakeScale(s, s, 1) }
        ringInner.transform = scale(grabbed ? 0.72 : 1)
        ringOuter.transform = scale(grabbed ? 0.86 : 1)
        core.transform = scale(grabbed ? 1.25 : 1)
        core.colors = grabbed ? [NSColor.white.cgColor, NSColor(theme.palette.accentEnd).cgColor] : [NSColor(theme.palette.highlight).cgColor, NSColor(theme.palette.accentStart).cgColor]
        glow.transform = scale(grabbed ? 0.85 : 1)
        CATransaction.commit()
    }

    // MARK: 浮動面板與狀態提示

    struct PaletteCell {
        var rect: CGRect
        var title: String
        var highlighted: Bool
    }

    private let paletteLayer = CALayer()
    private let chipLayer = CATextLayer()
    private var paletteSignature = ""

    /// 畫出浮動面板。`cells` 為 nil 代表收起。座標為本地 AppKit 座標。
    func setPalette(panel: CGRect?, cells: [PaletteCell]) {
        guard let root = layer else { return }
        let signature = panel.map { "\($0)" + cells.map { "\($0.rect)\($0.title)\($0.highlighted)" }.joined() } ?? ""
        guard signature != paletteSignature else { return }
        paletteSignature = signature

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if paletteLayer.superlayer == nil {
            paletteLayer.zPosition = 5
            root.addSublayer(paletteLayer)
            orbLayer.zPosition = 10
            chipLayer.zPosition = 11
        }
        paletteLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard let panel else {
            paletteLayer.isHidden = true
            CATransaction.commit()
            return
        }
        paletteLayer.isHidden = false
        let p = theme.palette
        let scale = window?.backingScaleFactor ?? 2

        let background = CALayer()
        background.frame = panel
        background.cornerRadius = 20
        background.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        background.borderWidth = 1.5
        background.borderColor = NSColor(p.windowBorder.withAlpha(0.9)).cgColor
        background.shadowColor = NSColor(p.windowBorder).cgColor
        background.shadowOpacity = 0.6
        background.shadowRadius = 16
        background.shadowOffset = .zero
        paletteLayer.addSublayer(background)

        for cell in cells {
            let box = CALayer()
            box.frame = cell.rect
            box.cornerRadius = 12
            box.backgroundColor = cell.highlighted
                ? NSColor(p.accentStart.withAlpha(0.55)).cgColor
                : NSColor.white.withAlphaComponent(0.10).cgColor
            box.borderWidth = cell.highlighted ? 2 : 0.5
            box.borderColor = NSColor(p.highlight.withAlpha(cell.highlighted ? 1 : 0.4)).cgColor
            paletteLayer.addSublayer(box)

            let text = CATextLayer()
            text.string = cell.title
            text.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
            text.fontSize = 17
            text.alignmentMode = .center
            text.foregroundColor = NSColor.white.cgColor
            text.contentsScale = scale
            let height: CGFloat = 22
            text.frame = CGRect(x: cell.rect.minX, y: cell.rect.midY - height / 2, width: cell.rect.width, height: height)
            paletteLayer.addSublayer(text)
        }
        CATransaction.commit()
    }

    /// 狀態提示（正在瞄準誰、準備執行什麼）。`text` 為 nil 代表隱藏。座標為本地 AppKit 座標。
    func setChip(_ text: String?, near point: CGPoint?) {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if chipLayer.superlayer == nil {
            chipLayer.zPosition = 11
            chipLayer.fontSize = 15
            chipLayer.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
            chipLayer.alignmentMode = .center
            chipLayer.foregroundColor = NSColor.white.cgColor
            chipLayer.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
            chipLayer.cornerRadius = 12
            root.addSublayer(chipLayer)
        }
        guard let text, let point else {
            chipLayer.isHidden = true
            return
        }
        chipLayer.contentsScale = window?.backingScaleFactor ?? 2
        chipLayer.string = text
        let width = min(max(CGFloat(text.count) * 16 + 28, 90), bounds.width - 20)
        let height: CGFloat = 30
        var origin = CGPoint(x: point.x - width / 2, y: point.y + 64)
        origin.x = min(max(origin.x, 10), max(bounds.width - width - 10, 10))
        origin.y = min(max(origin.y, 10), max(bounds.height - height - 10, 10))
        // 文字垂直置中：CATextLayer 預設靠上，用 frame 高度貼合並以少量位移補償。
        chipLayer.frame = CGRect(x: origin.x, y: origin.y, width: width, height: height)
        chipLayer.isHidden = false
    }

    // MARK: 雙手標記

    struct Marker {
        var center: CGPoint
        var text: String
        var style: MagicOrbOverlayController.HandMarker.Style
    }

    private var markerLayers: [(ring: CAShapeLayer, label: CATextLayer)] = []

    /// 每隻手一個小圓圈＋一行短標籤。座標為本地 AppKit 座標。
    func setHandMarkers(_ markers: [Marker]) {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while markerLayers.count < markers.count {
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -14, y: -14, width: 28, height: 28), transform: nil)
            ring.lineWidth = 3
            ring.zPosition = 9
            let label = CATextLayer()
            label.fontSize = 13
            label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            label.alignmentMode = .center
            label.foregroundColor = NSColor.white.cgColor
            label.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
            label.cornerRadius = 9
            label.zPosition = 9
            root.addSublayer(ring)
            root.addSublayer(label)
            markerLayers.append((ring, label))
        }
        let p = theme.palette
        let scale = window?.backingScaleFactor ?? 2
        for (i, pair) in markerLayers.enumerated() {
            guard i < markers.count else {
                pair.ring.isHidden = true
                pair.label.isHidden = true
                continue
            }
            let m = markers[i]
            let color: NSColor = switch m.style {
            case .primary: NSColor(p.accentStart)
            case .secondary: NSColor(p.accentEnd)
            case .unclear: .systemOrange
            case .ignored: .systemGray
            }
            pair.ring.position = m.center
            pair.ring.strokeColor = color.cgColor
            pair.ring.fillColor = color.withAlphaComponent(m.style == .ignored ? 0.08 : 0.22).cgColor
            pair.ring.lineDashPattern = m.style == .ignored || m.style == .unclear ? [4, 4] : nil
            pair.ring.isHidden = false
            pair.label.string = m.text
            pair.label.contentsScale = scale
            let width = min(CGFloat(m.text.count) * 14 + 20, bounds.width - 20)
            var origin = CGPoint(x: m.center.x - width / 2, y: m.center.y - 46)   // AppKit 座標 y 向上：標籤放在圓圈下方
            origin.x = min(max(origin.x, 10), max(bounds.width - width - 10, 10))
            origin.y = min(max(origin.y, 10), max(bounds.height - 30, 10))
            pair.label.frame = CGRect(x: origin.x, y: origin.y, width: width, height: 20)
            pair.label.isHidden = false
        }
    }

    func setOpacity(_ value: Float, duration: TimeInterval) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduceMotion ? min(duration, 0.1) : duration)
        layer?.opacity = value
        CATransaction.commit()
    }

    private static func roundedPath(_ rect: CGRect) -> CGPath {
        let r = rect.insetBy(dx: -1, dy: -1)
        return CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)
    }

    // MARK: 跨屏拋擲

    /// 沿弧線畫出流光；星辰奇幻（未開啟減少動態）另外灑星塵。
    func playCast(from: CGPoint, to: CGPoint) {
        guard let root = layer else { return }
        let path = Self.arcPath(from: from, to: to)
        let p = theme.palette
        let total: CFTimeInterval = 0.62

        let container = CALayer()
        container.frame = bounds
        root.addSublayer(container)

        func stroke(width: CGFloat, alpha: CGFloat) -> CALayer {
            let gradient = CAGradientLayer()
            gradient.frame = bounds
            gradient.colors = [
                NSColor(p.accentStart.withAlpha(alpha)).cgColor,
                NSColor(p.accentEnd.withAlpha(alpha)).cgColor,
            ]
            let w = max(bounds.width, 1), h = max(bounds.height, 1)
            gradient.startPoint = CGPoint(x: from.x / w, y: from.y / h)
            gradient.endPoint = CGPoint(x: to.x / w, y: to.y / h)

            let mask = CAShapeLayer()
            mask.frame = bounds
            mask.path = path
            mask.fillColor = nil
            mask.strokeColor = NSColor.white.cgColor
            mask.lineWidth = width
            mask.lineCap = .round
            gradient.mask = mask

            if reduceMotion {
                // 不播放繪製動畫：整條弧線直接出現再淡出。
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.duration = total
                fade.fillMode = .forwards
                gradient.add(fade, forKey: "fade")
            } else {
                let head = CABasicAnimation(keyPath: "strokeEnd")
                head.fromValue = 0
                head.toValue = 1
                head.duration = 0.4
                head.timingFunction = CAMediaTimingFunction(name: .easeOut)

                let tail = CABasicAnimation(keyPath: "strokeStart")
                tail.fromValue = 0
                tail.toValue = 1
                tail.beginTime = 0.2
                tail.duration = 0.4
                tail.timingFunction = CAMediaTimingFunction(name: .easeIn)

                let group = CAAnimationGroup()
                group.animations = [head, tail]
                group.duration = total
                group.isRemovedOnCompletion = false
                group.fillMode = .forwards
                mask.add(group, forKey: "draw")
                mask.strokeEnd = 1
                mask.strokeStart = 1
            }
            return gradient
        }
        container.addSublayer(stroke(width: 9, alpha: 0.22))
        container.addSublayer(stroke(width: 3.5, alpha: 0.95))

        var emitter: CAEmitterLayer?
        if style.emitsStardust && !reduceMotion {
            let e = CAEmitterLayer()
            e.frame = bounds
            e.emitterShape = .point
            e.emitterPosition = from
            e.renderMode = .additive
            let cell = CAEmitterCell()
            cell.contents = Self.dotImage
            cell.birthRate = 90
            cell.lifetime = 0.7
            cell.lifetimeRange = 0.3
            cell.velocity = 18
            cell.velocityRange = 10
            cell.emissionRange = 2 * .pi
            cell.scale = 0.5
            cell.scaleRange = 0.3
            cell.scaleSpeed = -0.4
            cell.alphaSpeed = -1.2
            cell.color = NSColor(p.highlight).cgColor
            e.emitterCells = [cell]
            container.addSublayer(e)

            let travel = CAKeyframeAnimation(keyPath: "emitterPosition")
            travel.path = path
            travel.duration = 0.4
            travel.timingFunction = CAMediaTimingFunction(name: .easeOut)
            travel.fillMode = .forwards
            travel.isRemovedOnCompletion = false
            e.add(travel, forKey: "travel")
            emitter = e
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            emitter?.birthRate = 0
            try? await Task.sleep(for: .milliseconds(900))
            container.removeFromSuperlayer()
        }
    }

    private static func arcPath(from: CGPoint, to: CGPoint) -> CGPath {
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let dx = to.x - from.x, dy = to.y - from.y
        let length = max(hypot(dx, dy), 1)
        // 垂直於行進方向偏移 18%，並偏向畫面上方。
        var nx = -dy / length, ny = dx / length
        if ny < 0 { nx = -nx; ny = -ny }
        let control = CGPoint(x: mid.x + nx * length * 0.18, y: mid.y + ny * length * 0.18)
        let path = CGMutablePath()
        path.move(to: from)
        path.addQuadCurve(to: to, control: control)
        return path
    }

    private static let dotImage: CGImage? = {
        let size = 8
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
        return ctx.makeImage()
    }()
}
