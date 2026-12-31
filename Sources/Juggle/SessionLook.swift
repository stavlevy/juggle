import SwiftUI

/// What tells one session from another of the same app when only its icon shows: a colour of its own, which it keeps
/// in every state, and for Grok Bot's bots also the shape they have there. Kept in `Session.look` as "<colour>" or
/// "<colour> <shape>". (No session gets violet from Juggle: that says something needs you. A violet bot is violet.)
struct SessionLook: Equatable {
    let colourName: String
    let shape: String?

    init(_ text: String?) {
        let parts = (text ?? "").split(separator: " ").map(String.init)
        colourName = parts.first ?? "gray"
        shape = parts.count > 1 ? parts[1] : nil
    }

    static let colours: [String: UInt32] = [
        "blue": 0x3B9BFF, "green": 0x22CF7F, "yellow": 0xFFC23D, "magenta": 0xFF66B5, "cyan": 0x25D0C4, "red": 0xFF5160,
        "orange": 0xFF8130, "brown": 0xB5865C, "violet": 0xA97EFE, "gray": 0xA3A3AD, "black": 0x17151C, "lime": 0xB4DD3C,
    ]
    /// The ones Juggle gives out, far from each other first.
    static let given = ["blue", "yellow", "magenta", "green", "red", "cyan", "lime", "brown"]

    var colour: Color { Color(hex: Self.colours[colourName] ?? 0xA3A3AD) }
    /// For what is drawn on the dark list: black would not show there.
    var line: Color { colourName == "black" ? Color(hex: 0xD5D2DE) : colour }

    /// Gives each session that has no look a colour: the one that fewest sessions of its app have. It is saved with
    /// the session, so the colour stays.
    static func give(to list: [Session]) -> [Session] {
        guard list.contains(where: { $0.look == nil }) else { return list }
        var used: [AppMark: [String: Int]] = [:]
        for s in list { if let look = s.look { used[AppMark(s), default: [:]][SessionLook(look).colourName, default: 0] += 1 } }
        return list.map { s in
            guard s.look == nil else { return s }
            let app = AppMark(s)
            let counts = used[app] ?? [:]
            var s = s
            let colour = given.min { (counts[$0] ?? 0, given.firstIndex(of: $0)!) < (counts[$1] ?? 0, given.firstIndex(of: $1)!) }!
            s.look = colour
            used[app, default: [:]][colour, default: 0] += 1
            return s
        }
    }
}

/// A bot, as a shape with two eyes: drawn here, after the shape it has in Grok Bot.
struct BotFigure: View {
    let look: SessionLook

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let black = look.colourName == "black" // it needs a light edge, and the room for it
            let scale = side * (black ? 0.86 : 1), inset = (side - scale) / 2
            let body = Self.outline(look.shape ?? "").applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: inset, ty: inset))
            let round = StrokeStyle(lineWidth: side * 0.12, lineCap: .round, lineJoin: .round)
            if black {
                context.stroke(body, with: .color(look.line), style: StrokeStyle(lineWidth: side * 0.22, lineCap: .round, lineJoin: .round))
            }
            context.fill(body, with: .color(look.colour))
            context.stroke(body, with: .color(look.colour), style: round) // (which rounds its corners)
            for x in [0.40, 0.57] {
                let eye = CGRect(x: (x - 0.04) * side, y: 0.43 * side, width: 0.085 * side, height: 0.23 * side)
                context.fill(Path(roundedRect: eye, cornerRadius: 0.05 * side), with: .color(.white))
            }
        }
    }

    /// In a square of 1 by 1, a little inside it: the stroke adds to it. A shape not known here is a disc.
    static func outline(_ shape: String) -> Path {
        func polygon(_ points: [(Double, Double)]) -> Path {
            Path { path in
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                path.closeSubpath()
            }
        }
        /// Points round the middle, at the two distances in turn.
        func star(_ points: Int, _ outer: Double, _ inner: Double) -> Path {
            polygon((0..<points * 2).map { i in
                let angle = Double(i) / Double(points * 2) * 2 * .pi - .pi / 2
                let r = i % 2 == 0 ? outer : inner
                return (0.5 + cos(angle) * r, 0.5 + sin(angle) * r)
            })
        }
        /// Six points round the middle, at one distance.
        func ring(_ distance: Double) -> [(Double, Double)] {
            (0..<6).map { i in
                let angle: Double = Double(i) * .pi / 3
                return (0.5 + cos(angle) * distance, 0.5 + sin(angle) * distance)
            }
        }
        func discs(_ list: [(Double, Double, Double)]) -> Path {
            Path { path in for d in list { path.addEllipse(in: CGRect(x: d.0 - d.2, y: d.1 - d.2, width: d.2 * 2, height: d.2 * 2)) } }
        }
        func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ corner: Double) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: corner)
        }
        switch shape {
        case "wedge": return polygon([(0.5, 0.14), (0.88, 0.82), (0.12, 0.82)])
        case "square": return box(0.13, 0.13, 0.74, 0.74, 0.1)
        case "tablet": return box(0.2, 0.08, 0.6, 0.84, 0.12)
        case "cylinder": return box(0.18, 0.1, 0.64, 0.8, 0.3)
        case "pebble": return Path(ellipseIn: CGRect(x: 0.07, y: 0.2, width: 0.86, height: 0.62))
        case "hex": return polygon(ring(0.43))
        case "crystal": return polygon([(0.5, 0.06), (0.84, 0.5), (0.5, 0.94), (0.16, 0.5)])
        case "star": return star(5, 0.46, 0.25)
        case "sparkle": return star(4, 0.48, 0.2)
        case "house": return polygon([(0.5, 0.1), (0.9, 0.46), (0.8, 0.46), (0.8, 0.88), (0.2, 0.88), (0.2, 0.46), (0.1, 0.46)])
        case "clover": return discs([(0.32, 0.32, 0.22), (0.68, 0.32, 0.22), (0.32, 0.68, 0.22), (0.68, 0.68, 0.22), (0.5, 0.5, 0.22)])
        case "flower": return discs(ring(0.27).map { ($0.0, $0.1, 0.17) } + [(0.5, 0.5, 0.24)])
        case "cloud": return discs([(0.27, 0.62, 0.21), (0.73, 0.62, 0.21), (0.42, 0.38, 0.23), (0.64, 0.42, 0.2), (0.5, 0.6, 0.23)])
        case "shield": return polygon([(0.14, 0.16), (0.86, 0.16), (0.82, 0.58), (0.5, 0.92), (0.18, 0.58)])
        case "dome", "arch":
            return Path { path in
                path.move(to: CGPoint(x: 0.12, y: 0.86))
                path.addLine(to: CGPoint(x: 0.12, y: 0.5))
                path.addArc(center: CGPoint(x: 0.5, y: 0.5), radius: 0.38, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                path.addLine(to: CGPoint(x: 0.88, y: 0.86))
                path.closeSubpath()
            }
        case "heart":
            return Path { path in
                path.move(to: CGPoint(x: 0.5, y: 0.9))
                path.addCurve(to: CGPoint(x: 0.5, y: 0.26), control1: CGPoint(x: -0.12, y: 0.5), control2: CGPoint(x: 0.16, y: -0.06))
                path.addCurve(to: CGPoint(x: 0.5, y: 0.9), control1: CGPoint(x: 0.84, y: -0.06), control2: CGPoint(x: 1.12, y: 0.5))
            }
        case "teardrop", "leaf":
            return Path { path in
                path.move(to: CGPoint(x: 0.5, y: 0.05))
                path.addCurve(to: CGPoint(x: 0.5, y: 0.93), control1: CGPoint(x: 0.62, y: 0.3), control2: CGPoint(x: 1.2, y: 0.93))
                path.addCurve(to: CGPoint(x: 0.5, y: 0.05), control1: CGPoint(x: -0.2, y: 0.93), control2: CGPoint(x: 0.38, y: 0.3))
            }
        default: return discs([(0.5, 0.5, 0.41)])
        }
    }
}
