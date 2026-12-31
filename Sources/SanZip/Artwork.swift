import SwiftUI

extension Color {
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: opacity)
    }
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

private extension GraphicsContext {
    func paint(_ path: Path, _ colors: [UInt32], from: CGPoint, to: CGPoint) {
        fill(path, with: .linearGradient(Gradient(colors: colors.map { Color(rgb: $0) }),
                                         startPoint: from, endPoint: to))
    }
}

// The window and the bundle icon share the same resolution-independent artwork.
struct FolderArtwork: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 240, size.height / 200)
            context.translateBy(x: (size.width - 240 * scale) / 2, y: (size.height - 200 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            Self.folder(in: &context)
        }
        .aspectRatio(1.2, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static func folder(in c: inout GraphicsContext) {
        var back = Path()
        back.move(to: point(34, 152))
        back.addLine(to: point(15, 48))
        back.addQuadCurve(to: point(30, 31), control: point(14, 32))
        back.addLine(to: point(78, 28))
        back.addCurve(to: point(109, 41), control1: point(92, 27), control2: point(93, 42))
        back.addLine(to: point(201, 36))
        back.addQuadCurve(to: point(218, 51), control: point(217, 35))
        back.addLine(to: point(209, 147))
        back.closeSubpath()
        c.drawLayer { layer in
            layer.addFilter(.shadow(color: Color(rgb: 0x026BDE, opacity: 0.24), radius: 9, y: 8))
            layer.paint(back, [0x60DEFF, 0x148CF9, 0x0344A8], from: point(18, 24), to: point(48, 135))
        }
        c.stroke(back, with: .color(.white.opacity(0.66)), lineWidth: 1.5)
        func page(_ center: CGPoint, _ angle: Double, _ colors: [UInt32], text: Bool = false) {
            c.drawLayer { layer in
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(angle))
                let paper = Path(roundedRect: CGRect(x: -74, y: -54, width: 148, height: 108), cornerRadius: 9)
                layer.addFilter(.shadow(color: Color(rgb: 0x003D90, opacity: 0.18), radius: 3, y: 2))
                layer.paint(paper, colors, from: point(0, -54), to: point(0, 20))
                layer.stroke(paper, with: .color(.white.opacity(0.85)), lineWidth: 1.2)
                if text {
                    for (i, w) in [44, 99, 84].enumerated() {
                        let line = CGRect(x: -56, y: -40 + i * 9, width: w, height: i == 0 ? 4 : 3)
                        layer.fill(Path(roundedRect: line, cornerRadius: 2), with: .color(Color(rgb: i == 0 ? 0x83BDF3 : 0xC2DCED)))
                    }
                }
            }
        }
        page(point(118, 78), -10, [0xC0FCF5, 0x66D6EB])
        page(point(133, 85), 8, [0xF0FCFF, 0x96CEF6])
        page(point(116, 96), -3, [0xFFFFFF, 0xD5EDFF], text: true)

        var front = Path()
        front.move(to: point(17, 91))
        front.addQuadCurve(to: point(32, 75), control: point(15, 76))
        front.addLine(to: point(204, 65))
        front.addQuadCurve(to: point(223, 82), control: point(225, 64))
        front.addLine(to: point(215, 155))
        front.addQuadCurve(to: point(195, 174), control: point(214, 173))
        front.addLine(to: point(48, 180))
        front.addQuadCurve(to: point(28, 163), control: point(30, 181))
        front.closeSubpath()
        c.drawLayer { layer in
            layer.addFilter(.shadow(color: Color(rgb: 0x0158C3, opacity: 0.30), radius: 10, y: 9))
            layer.paint(front, [0xADFAFF, 0x56CEFF, 0x1798FF, 0x0665EC, 0x094AC6],
                        from: point(85, 58), to: point(116, 185))
        }
        c.drawLayer { layer in
            layer.clip(to: front)
            let shine = Path(ellipseIn: CGRect(x: -162, y: -44, width: 339, height: 200))
            layer.fill(shine, with: .linearGradient(Gradient(colors: [.white.opacity(0.35), .white.opacity(0.025)]),
                                                    startPoint: point(38, 68), endPoint: point(136, 129)))
            layer.stroke(front, with: .linearGradient(Gradient(colors: [.white, .cyan.opacity(0.28), .white.opacity(0.3)]),
                                                      startPoint: point(106, 69), endPoint: point(115, 177)), lineWidth: 4)
        }
        c.stroke(front, with: .color(Color(rgb: 0x0072D3, opacity: 0.19)), lineWidth: 0.8)
        c.translateBy(x: 120, y: 70)
        c.rotate(by: .degrees(-2.7))
        zipper(in: &c)
    }

    private static func zipper(in c: inout GraphicsContext) {
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
        }
        c.paint(box(-11, 0, 22, 107, 1), [0x54ACEE, 0x0562BF, 0x0344A1], from: .zero, to: point(0, 107))
        for i in 0..<19 {
            let y = CGFloat(i) * 5.65 + 1
            let x: CGFloat = i.isMultiple(of: 2) ? -10 : -1
            c.paint(box(x, y, 11, 4.9, 1.3), [0xF4FFFF, 0xA8DEF9, 0x6AADE5], from: point(0, y), to: point(0, y + 5))
        }
        let metal: [UInt32] = [0xADCEE1, 0xFFFFFF, 0xDBF0F8, 0xFFFFFF, 0x85ADC9]
        c.drawLayer { layer in
            layer.addFilter(.shadow(color: Color(rgb: 0x002C70, opacity: 0.52), radius: 3, y: 4))
            let slider = box(-16, 30, 32, 29, 9)
            layer.paint(slider, metal, from: point(-16, 34), to: point(16, 52))
            layer.stroke(slider, with: .color(.white), lineWidth: 1)
            layer.fill(box(-11, 36, 22, 16, 6), with: .color(Color(rgb: 0x598DB1)))
            var pull = Path()
            pull.move(to: point(-10, 45))
            pull.addQuadCurve(to: point(-6, 42), control: point(-10, 42))
            pull.addLine(to: point(6, 42))
            pull.addQuadCurve(to: point(10, 45), control: point(10, 42))
            pull.addLine(to: point(15, 77))
            pull.addQuadCurve(to: point(9, 85), control: point(16, 85))
            pull.addLine(to: point(-9, 85))
            pull.addQuadCurve(to: point(-15, 77), control: point(-16, 85))
            pull.closeSubpath()
            pull.addPath(box(-7.5, 63, 15, 15, 4))
            let shine = Gradient(colors: metal.map { Color(rgb: $0) })
            layer.fill(pull, with: .linearGradient(shine, startPoint: point(-13, 52), endPoint: point(14, 70)),
                       style: FillStyle(eoFill: true))
            layer.stroke(pull, with: .color(.white.opacity(0.9)), lineWidth: 1.2)
            layer.paint(box(-4.5, 34, 9, 19, 4), [0x6289A8, 0xEDF8FF, 0xA7C1D4], from: point(-5, 45), to: point(5, 45))
        }
    }
}

struct TideBackground: View {
    @Environment(\.colorScheme) private var scheme
    var muted = false

    var body: some View {
        let dark = scheme == .dark
        Canvas { c, size in
            c.scaleBy(x: size.width / 800, y: size.height / 560)
            let field = Path(CGRect(x: 0, y: 0, width: 800, height: 560))
            c.paint(field, dark ? [0x101E30, 0x112A41, 0x0A4462] : [0xF3F9FF, 0xE7F5FF, 0xB7E7FF],
                    from: point(310, 0), to: point(490, 560))
            let glow = Gradient(colors: [dark ? Color(rgb: 0x0775AB, opacity: 0.29) : .white.opacity(0.95), .clear])
            c.fill(field, with: .radialGradient(glow, center: point(387, 178), startRadius: 32, endRadius: 396))
            func ribbon(_ y: CGFloat, _ p: CGPoint, _ q: CGPoint, _ end: CGFloat,
                        _ colors: [UInt32], _ opacity: Double, reverse: Bool = false) {
                var wave = Path()
                wave.move(to: point(-5, y))
                wave.addCurve(to: point(805, end), control1: p, control2: q)
                wave.addLine(to: point(805, 565))
                wave.addLine(to: point(-5, 565))
                wave.closeSubpath()
                c.drawLayer { layer in
                    layer.opacity = opacity * (dark ? 0.55 : 1) * (muted ? 0.38 : 1)
                    layer.paint(wave, colors, from: point(reverse ? 771 : 0, min(y, end)),
                                to: point(reverse ? 94 : 799, 625))
                    layer.stroke(wave, with: .color(.white.opacity(dark ? 0.24 : 0.8)), lineWidth: 1.5)
                }
            }
            ribbon(277, point(212, 477), point(568, 465), 210, [0xDEF6FF, 0xFCFFFF, 0x83E8F7], 0.43)
            ribbon(460, point(264, 360), point(565, 524), 164, [0x6DE1EB, 0xF7FFFF, 0xB2DEFF], 0.43, reverse: true)
            ribbon(230, point(181, 487), point(446, 553), 424, [0x80D4FF, 0xE2F9FF, 0x81DDFD], 0.57)
            ribbon(301, point(245, 594), point(554, 493), 319, [0x479EFD, 0xAEECFF, 0x4BD8E8], 0.55)
            ribbon(562, point(289, 420), point(536, 637), 253, [0x41BADF, 0x85EEFA, 0x4999FC], 0.64, reverse: true)
            ribbon(393, point(227, 594), point(508, 449), 540, [0x308AF6, 0x7CD6FE, 0xE2FFFF], 0.7)
            ribbon(617, point(259, 518), point(508, 623), 376, [0x108BEE, 0x81D7FC, 0x37E8DA], 0.61, reverse: true)
            if muted { c.fill(field, with: .color((dark ? Color(rgb: 0x151D28) : .white).opacity(0.43))) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
