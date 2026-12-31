import AppKit
import SwiftUI

// What moves in the list for as long as a session works or waits. Core Animation moves it, outside Juggle's own
// process. Drawn by SwiftUI, every frame is a pass over the whole list: one icon that moves then keeps a quarter of
// a processor core busy, all day.

/// A view whose layers are placed for its size, and move while it is in a window.
class MovingView: NSView {
    private var built = CGSize.zero

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The mouse is the row's.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// (Laid out again at the same size, what moves is not started anew: it would jump.)
    override func layout() {
        super.layout()
        if bounds.size != built { rebuild() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        rebuild()
    }

    /// Puts the layers in place and starts them anew.
    func rebuild() {
        guard window != nil, bounds.width > 0, bounds.height > 0 else { return }
        built = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        build(in: bounds.size)
        CATransaction.commit()
    }

    /// Places the layers for this size (y goes up) and gives them their animations.
    func build(in size: CGSize) {}

    /// Once round, clockwise, every `seconds`.
    static func turn(_ layer: CALayer, seconds: Double) {
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        let motion = endless(turn, seconds: seconds)
        layer.add(seconds > 5 ? calm(motion) : motion, forKey: "turn")
    }

    static func endless(_ animation: CAAnimation, seconds: Double) -> CAAnimation {
        animation.duration = seconds
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// Slow movement needs no more than 30 frames a second.
    static func calm(_ animation: CAAnimation) -> CAAnimation {
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return animation
    }
}

/// The arc round a working session's icon.
struct TurningArc: NSViewRepresentable {
    let colour: NSColor
    let lineWidth: CGFloat

    func makeNSView(context: Context) -> ArcView { ArcView() }

    func updateNSView(_ view: ArcView, context: Context) {
        view.arc.strokeColor = colour.cgColor
        view.arc.lineWidth = lineWidth
    }

    final class ArcView: MovingView {
        let arc = CAShapeLayer()

        override init() {
            super.init()
            arc.fillColor = nil
            arc.lineCap = .round
            arc.strokeEnd = 0.3
            layer?.addSublayer(arc)
        }

        override func build(in size: CGSize) {
            arc.bounds = CGRect(origin: .zero, size: size)
            arc.position = CGPoint(x: size.width / 2, y: size.height / 2)
            arc.path = CGPath(ellipseIn: arc.bounds, transform: nil)
            Self.turn(arc, seconds: 1.6)
        }
    }
}

/// Claude's rays: a wave runs around them, so they stretch and shrink one after another, and the burst slowly turns.
struct MovingRays: NSViewRepresentable {
    func makeNSView(context: Context) -> RaysView { RaysView() }
    func updateNSView(_ view: RaysView, context: Context) {}

    final class RaysView: MovingView {
        private let burst = CALayer()
        private let rays = (0..<10).map { _ in CALayer() }

        override init() {
            super.init()
            layer?.addSublayer(burst)
            for ray in rays {
                ray.backgroundColor = NSColor(Theme.claude).cgColor
                ray.anchorPoint = CGPoint(x: 0, y: 0.5)
                burst.addSublayer(ray)
            }
        }

        override func build(in size: CGSize) {
            let radius = min(size.width, size.height) / 2
            let width = radius * 0.24, inner = radius * 0.14
            burst.bounds = CGRect(origin: .zero, size: size)
            burst.position = CGPoint(x: size.width / 2, y: size.height / 2)
            Self.turn(burst, seconds: 2 * .pi / 0.6)
            for (i, ray) in rays.enumerated() {
                let angle = -CGFloat(i) / CGFloat(rays.count) * 2 * .pi
                // (Its round ends reach half its width past the line it stands for.)
                ray.position = CGPoint(x: size.width / 2 + cos(angle) * (inner - width / 2),
                                       y: size.height / 2 + sin(angle) * (inner - width / 2))
                ray.cornerRadius = width / 2
                ray.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
                let steps = 24
                let lengths: [CGFloat] = (0...steps).map { step in
                    let wave = 0.5 + 0.5 * sin(CGFloat(step) / CGFloat(steps) * 2 * .pi - CGFloat(i) * 1.26)
                    return radius * (0.5 + 0.5 * wave) - inner + width
                }
                ray.bounds = CGRect(x: 0, y: 0, width: lengths[0], height: width)
                let stretch = CAKeyframeAnimation(keyPath: "bounds.size.width")
                stretch.values = lengths
                ray.add(Self.calm(Self.endless(stretch, seconds: 2 * .pi / 5)), forKey: "stretch")
            }
        }
    }
}

/// A picture that slowly turns: OpenAI's knot.
struct TurningPicture: NSViewRepresentable {
    let image: CGImage?

    func makeNSView(context: Context) -> PictureView { PictureView() }
    func updateNSView(_ view: PictureView, context: Context) { view.picture.contents = image }

    final class PictureView: MovingView {
        let picture = CALayer()

        override init() {
            super.init()
            picture.contentsGravity = .resizeAspect
            picture.minificationFilter = .trilinear
            layer?.addSublayer(picture)
        }

        override func build(in size: CGSize) {
            picture.bounds = CGRect(origin: .zero, size: size)
            picture.position = CGPoint(x: size.width / 2, y: size.height / 2)
            Self.turn(picture, seconds: 2 * .pi / 0.6)
        }
    }
}

/// The halo that spreads from an icon that needs you, then rests a moment. Its frame is as large as the halo gets,
/// `reach` times the icon.
struct PulsingHalo: NSViewRepresentable {
    static let reach: CGFloat = 1.4
    let colour: NSColor

    func makeNSView(context: Context) -> HaloView { HaloView() }
    func updateNSView(_ view: HaloView, context: Context) { view.halo.backgroundColor = colour.cgColor }

    final class HaloView: MovingView {
        let halo = CALayer()

        override init() {
            super.init()
            layer?.addSublayer(halo)
        }

        override func build(in size: CGSize) {
            let side = min(size.width, size.height) / PulsingHalo.reach
            halo.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            halo.cornerRadius = side / 2
            halo.position = CGPoint(x: size.width / 2, y: size.height / 2)
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1
            grow.toValue = PulsingHalo.reach
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            for part in [grow, fade] {
                part.beginTime = 1.2
                part.duration = 1.6
                part.timingFunction = CAMediaTimingFunction(name: .easeOut)
            }
            let pulse = CAAnimationGroup()
            pulse.animations = [grow, fade]
            halo.add(Self.endless(pulse, seconds: 2.8), forKey: "pulse")
        }
    }
}

/// The balls of Juggle's mark, each with its tail, going round the knot (which is drawn under them, by `JuggleMark`).
struct JugglingBalls: NSViewRepresentable {
    let count: Int

    func makeNSView(context: Context) -> BallsView { BallsView() }

    func updateNSView(_ view: BallsView, context: Context) {
        guard view.count != count else { return }
        view.count = count
        view.rebuild()
    }

    final class BallsView: MovingView {
        var count = 0

        override func build(in size: CGSize) {
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            // (By the clock, so that a ball stays where it is when another one joins or leaves.)
            let now = Date().timeIntervalSinceReferenceDate * JuggleMark.speed
            for index in 0..<count {
                for step in stride(from: 4, through: 0, by: -1) {
                    let ball = CALayer()
                    ball.contents = Self.pictures[index]
                    ball.minificationFilter = .trilinear
                    ball.opacity = step == 0 ? 1 : Float(0.16 - Double(step) * 0.03)
                    move(ball, index, from: now - Double(step) * 0.07, shrunk: 1 - CGFloat(step) * 0.13, in: size)
                    layer?.addSublayer(ball)
                }
            }
        }

        private func move(_ ball: CALayer, _ index: Int, from start: Double, shrunk: CGFloat, in size: CGSize) {
            let pace = JuggleMark.pace(index), round = 2 * Double.pi / pace
            let least = JuggleMark.radius(of: index, count: count, at: 0, width: size.width)
            let steps = 240
            let places = (0...steps).map { JuggleMark.position(of: index, at: start + Double($0) / Double(steps) * round, pace: pace) }
            let points = places.map { place -> CGPoint in
                let point = JuggleMark.point(place, in: size)
                return CGPoint(x: point.x, y: size.height - point.y)
            }
            let sizes = places.map { JuggleMark.radius(of: index, count: count, at: $0, width: size.width) / least }
            ball.bounds = CGRect(x: 0, y: 0, width: least * shrunk * 2, height: least * shrunk * 2)
            ball.position = points[0]
            let travel = CAKeyframeAnimation(keyPath: "position")
            travel.values = points
            let swell = CAKeyframeAnimation(keyPath: "transform.scale")
            swell.values = sizes
            ball.add(Self.calm(Self.endless(travel, seconds: round / JuggleMark.speed)), forKey: "travel")
            ball.add(Self.calm(Self.endless(swell, seconds: round / JuggleMark.speed)), forKey: "swell")
        }

        /// Each colour's ball, lit from the upper left.
        private static let pictures: [CGImage?] = (0..<JuggleMark.colours).map { index in
            let r: CGFloat = 24
            let colours = JuggleMark.colours(of: index)
            guard let context = CGContext(data: nil, width: Int(r) * 2, height: Int(r) * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let shade = CGGradient(colorsSpace: nil, colors: [colours.light, colours.base].map { NSColor(Color(hex: $0)).cgColor } as CFArray,
                                         locations: nil) else { return nil }
            context.addEllipse(in: CGRect(x: 0, y: 0, width: r * 2, height: r * 2))
            context.clip()
            let light = CGPoint(x: r * 0.65, y: r * 1.35)
            context.drawRadialGradient(shade, startCenter: light, startRadius: 0, endCenter: light, endRadius: r * 1.5, options: .drawsAfterEndLocation)
            return context.makeImage()
        }
    }
}
