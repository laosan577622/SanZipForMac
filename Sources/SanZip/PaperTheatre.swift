import SwiftUI

// All coordinates are relative to the center of the folder. Each vignette is
// evaluated at a normalized time, with no particles or timers left after it ends.
struct PaperTheatre: View {
    let effect: Antic
    let t: Double
    @Environment(\.colorScheme) private var scheme

    private static let colors: [UInt32] = [0xFFBA4A, 0x41DAD3, 0x57B9FF, 0xFA795E, 0xF3FCFF]
    private var line: Color { scheme == .dark ? .white : Color(rgb: 0x1762AD) }
    private var fade: Double { smooth(0, 0.09, t) * (1 - smooth(0.8, 1, t)) }

    var body: some View {
        Canvas { c, size in
            let scale = size.width / 840
            c.translateBy(x: size.width / 2, y: size.height / 2)
            c.scaleBy(x: scale, y: scale)
            c.opacity = fade
            switch effect {
            case .landing, .kitten: twinkles(&c)
            case .plane: flight(&c)
            case .saucer: visitor(&c)
            case .fish: splash(&c)
            case .orbit: planets(&c)
            case .party: streamers(&c)
            }
        }
        .accessibilityHidden(true)
    }

    private func polygon(_ points: [(Double, Double)]) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }

    private func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h))
    }

    static func sheet(_ c: inout GraphicsContext, _ index: Int) {
        let paper = Path(roundedRect: CGRect(x: -7, y: -9, width: 14, height: 18), cornerRadius: 2.7)
        c.fill(paper, with: .color(Color(rgb: colors[index % colors.count])))
        c.stroke(paper, with: .color(.white.opacity(0.88)), lineWidth: 1)
        for index in 0..<3 {
            let box = CGRect(x: -4, y: -4 + index * 4, width: index == 2 ? 5 : 8, height: 1)
            c.fill(Path(roundedRect: box, cornerRadius: 0.5), with: .color(Color(rgb: 0x03458C, opacity: 0.5)))
        }
    }

    private func twinkles(_ c: inout GraphicsContext) {
        for i in 0..<8 {
            let id = Double(i)
            let u = min(1, max(0, (t - id * 0.063) * 2))
            let s = (5 + id.truncatingRemainder(dividingBy: 3) * 3) * sin(.pi * u)
            if s < 0.1 { continue }
            let angle = -2.86 + id * 0.36
            let radius = 127 + 34 * u
            c.drawLayer { layer in
                layer.translateBy(x: radius * cos(angle), y: 0.85 * radius * sin(angle))
                layer.rotate(by: .degrees(45 * u))
                let a = s / 4
                let glint = polygon([(0,-s),(a,-a),(s,0),(a,a),(0,s),(-a,a),(-s,0),(-a,-a)])
                layer.fill(glint, with: .color(i.isMultiple(of: 2) ? Color(rgb: 0xFFB737) : line))
            }
        }
    }

    private func flight(_ c: inout GraphicsContext) {
        func position(_ u: Double) -> CGPoint {
            let arc = 2 * Double.pi * u
            return CGPoint(x: 355 * u - 223 * sin(arc), y: -41 - 95 * sin(.pi * u) - 22 * sin(2 * arc))
        }
        let now = position(t)
        let after = position(t + 0.002)
        var trail = Path()
        let lower = max(0, t - 0.41)
        for i in 0...75 {
            let point = position(lower + (t - lower) * Double(i) / 75)
            if i == 0 { trail.move(to: point) } else { trail.addLine(to: point) }
        }
        c.stroke(trail, with: .color(line.opacity(0.58)), style: .init(lineWidth: 1.7, lineCap: .round, dash: [4, 6], dashPhase: -90 * t))
        c.translateBy(x: now.x, y: now.y)
        c.rotate(by: .radians(atan2(after.y - now.y, after.x - now.x)))
        c.addFilter(.shadow(color: .blue.opacity(0.33), radius: 3, y: 3))
        c.fill(polygon([(-26,-18),(32,0),(-13,14),(-10,2)]), with: .color(.white))
        c.fill(polygon([(-19,17),(-10,2),(32,0)]), with: .color(Color(rgb: 0x71DAFF)))
        c.fill(polygon([(-19,17),(-13,14),(-11,7)]), with: .color(Color(rgb: 0x157BC2)))
    }

    private func visitor(_ c: inout GraphicsContext) {
        let x = -315 * (1 - smooth(0, 0.23, t)) + 323 * smooth(0.76, 1, t) + 12 * sin(17 * t)
        let y = -160 + 7 * cos(t * 16)
        let beam = smooth(0.17, 0.31, t) * (1 - smooth(0.64, 0.77, t))
        c.translateBy(x: x, y: y)
        c.drawLayer { layer in
            layer.opacity = beam
            let light = polygon([(-12,6),(12,6),(57,112),(-57,112)])
            layer.fill(light, with: .linearGradient(Gradient(colors: [.mint, .cyan.opacity(0.05)]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: 112)))
            for i in 0..<4 {
                let u = (t * 4 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1)
                layer.drawLayer { card in
                    card.opacity = sin(.pi * u)
                    card.translateBy(x: 28 * sin(13 * u) * (1 - u), y: 103 - 98 * u)
                    card.rotate(by: .degrees(240 * u))
                    card.scaleBy(x: 1 - u * 0.7, y: 1 - u * 0.7)
                    Self.sheet(&card, i)
                }
            }
        }
        c.rotate(by: .degrees(6 * cos(18 * t)))
        c.fill(oval(0, -10, 48, 39), with: .color(Color(rgb: 0x64DAFF, opacity: 0.76)))
        c.stroke(oval(0, -10, 48, 39), with: .color(.white), lineWidth: 1.4)
        c.fill(oval(0, -10, 24, 23), with: .color(Color(rgb: 0xA2F8BD)))
        for side in [-5.0, 5.0] { c.fill(oval(side, -13, 5, 7), with: .color(Color(rgb: 0x123445))) }
        c.fill(oval(0, 1, 91, 25), with: .linearGradient(Gradient(colors: [.white, .cyan, .blue]),
                                                        startPoint: CGPoint(x: 0, y: -11), endPoint: CGPoint(x: 0, y: 16)))
        for i in -3...3 {
            let pulse = 0.6 + 0.4 * sin(37 * t + Double(i))
            c.fill(oval(Double(i) * 11, 3, 5.5, 5.5), with: .color(.yellow.opacity(pulse)))
        }
    }

    private func splash(_ c: inout GraphicsContext) {
        for i in 0..<3 {
            let u = min(1, max(0, (t - Double(i) * 0.2) / 0.59))
            let dir = i == 1 ? -1.0 : 1.0
            let x = dir * (322 - 171 * u)
            let y = 109 - 4 * u * (1 - u) * (154 - Double(i) * 24)
            let color = Color(rgb: [0xFFAA40, 0x4DE9CA, 0xF97C65][i])
            c.drawLayer { fish in
                fish.opacity = smooth(0, 0.07, u) * (1 - smooth(0.91, 1, u))
                fish.translateBy(x: x, y: y)
                fish.scaleBy(x: -dir, y: 1)
                fish.rotate(by: .radians(atan2((2 * u - 1) * 520, 171)))
                fish.fill(polygon([(-12,0),(-30,-11),(-28,11)]), with: .color(color))
                fish.fill(oval(0, 0, 39, 23), with: .color(color))
                fish.fill(oval(9, -2, 9, 9), with: .color(.white))
                fish.fill(oval(11, -2, 5, 5), with: .color(.black))
                fish.fill(oval(-5, 2, 11, 7), with: .color(.white.opacity(0.5)))
            }
            for j in 0...4 {
                let a = Double(j) - 2
                let v = min(1, max(0, (u - 0.78) * 4.55))
                let dot = oval(dir * 152 + a * 23 * v, 107 - 50 * sin(.pi * v) / (1 + abs(a) * 0.32), 6, 8)
                c.fill(dot, with: .color(.cyan.opacity(sin(.pi * v))))
            }
        }
    }

    private func planets(_ c: inout GraphicsContext) {
        c.rotate(by: .degrees(-16))
        c.stroke(oval(0, 0, 406, 100), with: .color(line.opacity(0.29)), style: .init(lineWidth: 1.4, dash: [5, 8]))
        for i in 0..<6 {
            let angle = t * 3 * .pi + Double(i) * .pi / 3
            let depth = 0.9 + 0.39 * sin(angle)
            c.drawLayer { layer in
                layer.translateBy(x: 203 * cos(angle), y: 50 * sin(angle))
                layer.scaleBy(x: depth, y: depth)
                layer.rotate(by: .radians(angle * 2))
                Self.sheet(&layer, i)
            }
        }
    }

    private func streamers(_ c: inout GraphicsContext) {
        for i in 0..<38 {
            let u = max(0, t - Double(i % 7) * 0.019)
            let side = i.isMultiple(of: 2) ? 1.0 : -1.0
            let vx = 102 + Double(i * 137 % 353)
            let vy = 330 + Double(i * 67 % 317)
            let x = side * vx * u + 12 * sin(u * 10 + Double(i))
            let y = -26 - vy * u + 681 * u * u
            c.drawLayer { layer in
                layer.opacity = 1 - smooth(125, 203, y)
                layer.translateBy(x: x, y: y)
                layer.rotate(by: .radians(Double(i) + 8 * u * side))
                layer.scaleBy(x: 0.3 + 0.7 * abs(cos(15 * u)), y: 1)
                let paper = Path(roundedRect: CGRect(x: -4, y: -7, width: 8, height: 14), cornerRadius: 2)
                layer.fill(paper, with: .color(Color(rgb: Self.colors[i % Self.colors.count])))
            }
        }
    }
}
