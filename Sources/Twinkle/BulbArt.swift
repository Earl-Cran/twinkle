import AppKit

/// Proportions of a bulb, derived from the bulb size and style.
/// Local coordinates: the socket's top sits at (0, 0) on the cable and the bulb
/// extends down the negative y axis (before rotation).
struct BulbGeometry {
    let length: CGFloat
    var style: BulbStyle = .classic

    var glassWidth: CGFloat {
        switch style {
        case .classic: return length * 0.64
        case .fairy, .icicle: return length * 0.42
        case .festoon: return length * 0.78
        case .star, .starOfDavid, .snowflake: return length * 0.95
        case .heart: return length * 0.9
        case .pumpkin: return length * 0.98
        case .year: return length * 1.9
        case .clover: return length * 0.95
        case .egg: return length * 0.7
        case .ghost: return length * 0.78
        case .cocktail: return length * 0.86
        }
    }

    var glassLength: CGFloat {
        switch style {
        case .classic: return length
        case .fairy, .icicle: return length * 0.42
        case .festoon: return length * 0.78
        case .star, .starOfDavid, .snowflake: return length * 0.95
        case .heart: return length * 0.84
        case .pumpkin: return length * 0.8
        case .year: return length * 0.8
        case .clover: return length * 0.95
        case .egg: return length * 0.92
        case .ghost: return length * 0.95
        case .cocktail: return length * 1.0
        }
    }

    var socketLength: CGFloat {
        switch style {
        case .classic: return length * 0.34
        case .festoon: return length * 0.3
        case .fairy, .icicle: return length * 0.12
        case .star, .starOfDavid, .snowflake, .heart, .year, .clover, .ghost: return length * 0.14
        case .pumpkin: return length * 0.18
        case .egg: return length * 0.18
        case .cocktail: return length * 0.1
        }
    }

    var socketWidth: CGFloat {
        switch style {
        case .classic: return length * 0.44
        case .festoon: return length * 0.36
        case .fairy, .icicle: return length * 0.16
        case .star, .starOfDavid, .snowflake, .heart, .year, .clover, .ghost: return length * 0.18
        case .pumpkin: return length * 0.14
        case .egg: return length * 0.24
        case .cocktail: return length * 0.14
        }
    }

    /// Wide bulbs need a little more room between them.
    var minSpacing: CGFloat { style == .year ? glassWidth + 4 : 6 }

    var glowSize: CGFloat {
        switch style {
        case .fairy, .icicle: return length * 2.6
        default: return length * 3.4
        }
    }

    /// Icicle bulbs dangle on their own short wires below the cable.
    var maxDrop: CGFloat { style == .icicle ? 34 : 0 }

    /// Distance from the hook point to the middle of the glass.
    var glassCentreOffset: CGFloat { socketLength + glassLength * 0.5 }
    /// How far the bulb plus its glow reaches from the cable.
    var reach: CGFloat { maxDrop + glassCentreOffset + glowSize / 2 }
}

/// Renders and caches bulb artwork. Everything is drawn in code, so there are no image assets.
@MainActor
final class BulbArt {
    struct Images {
        let lit: CGImage
        let dim: CGImage
        let glow: CGImage
    }

    static let shared = BulbArt()

    private var cache: [String: Images] = [:]
    private let scale: CGFloat = 2
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    func images(for color: NSColor, geometry: BulbGeometry) -> Images {
        let year = geometry.style == .year ? "-\(BulbStyle.yearText)" : ""
        let key = "\(color.hexString)-\(geometry.style.rawValue)\(year)-\(Int((geometry.length * 10).rounded()))"
        if let hit = cache[key] { return hit }

        let style = geometry.style
        let w = geometry.glassWidth
        let l = geometry.glassLength
        let base = color.usingColorSpace(.sRGB) ?? color
        // Tiny bulbs read better with a hotter, whiter centre.
        let hot: CGFloat = (style == .fairy || style == .icicle) ? 0.8 : 0.65

        let lit = render(CGSize(width: w, height: l)) { ctx in
            ctx.addPath(Self.glassPath(style, width: w, length: l))
            ctx.clip()
            let centre = CGPoint(x: w * 0.42, y: l * 0.52)
            self.radial(ctx, centre: centre, radius: max(w, l) * 0.78, colors: [
                base.mixed(with: .white, hot),
                base.mixed(with: .white, 0.12),
                base.mixed(with: .black, 0.28),
            ], locations: [0, 0.45, 1])
            Self.highlight(ctx, style, width: w, length: l, alpha: 0.55)
        }

        let dim = render(CGSize(width: w, height: l)) { ctx in
            ctx.addPath(Self.glassPath(style, width: w, length: l))
            ctx.clip()
            let centre = CGPoint(x: w * 0.42, y: l * 0.52)
            self.radial(ctx, centre: centre, radius: max(w, l) * 0.78, colors: [
                base.mixed(with: .black, 0.45),
                base.mixed(with: .black, 0.62),
                base.mixed(with: .black, 0.78),
            ], locations: [0, 0.5, 1])
            Self.highlight(ctx, style, width: w, length: l, alpha: 0.22)
        }

        let g = geometry.glowSize
        let glow = render(CGSize(width: g, height: g)) { ctx in
            let c = CGPoint(x: g / 2, y: g / 2)
            self.radial(ctx, centre: c, radius: g / 2, colors: [
                base.withAlphaComponent(0.62),
                base.withAlphaComponent(0.22),
                base.withAlphaComponent(0.0),
            ], locations: [0, 0.38, 1])
        }

        let images = Images(lit: lit, dim: dim, glow: glow)
        cache[key] = images
        return images
    }

    // MARK: Drawing

    /// Glass outline in a w × l box. The socket end is at the top (y = l).
    static func glassPath(_ style: BulbStyle, width w: CGFloat, length l: CGFloat) -> CGPath {
        switch style {
        case .classic:
            // Tapered bulb: narrow neck at the top, belly, rounded tip at y = 0.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: w * 0.24, y: l))
            p.addCurve(to: CGPoint(x: w * 0.5, y: 0),
                       control1: CGPoint(x: 0, y: l * 0.62),
                       control2: CGPoint(x: w * 0.30, y: l * 0.04))
            p.addCurve(to: CGPoint(x: w * 0.76, y: l),
                       control1: CGPoint(x: w * 0.70, y: l * 0.04),
                       control2: CGPoint(x: w, y: l * 0.62))
            p.closeSubpath()
            return p
        case .fairy, .icicle, .festoon:
            return CGPath(ellipseIn: CGRect(x: 0, y: 0, width: w, height: l), transform: nil)
        case .heart:
            // Point at the bottom, lobes either side of the socket.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: w / 2, y: 0))
            p.addCurve(to: CGPoint(x: 0, y: l * 0.66),
                       control1: CGPoint(x: w * 0.36, y: l * 0.16), control2: CGPoint(x: 0, y: l * 0.38))
            p.addCurve(to: CGPoint(x: w / 2, y: l * 0.8),
                       control1: CGPoint(x: 0, y: l * 0.98), control2: CGPoint(x: w * 0.42, y: l * 0.99))
            p.addCurve(to: CGPoint(x: w, y: l * 0.66),
                       control1: CGPoint(x: w * 0.58, y: l * 0.99), control2: CGPoint(x: w, y: l * 0.98))
            p.addCurve(to: CGPoint(x: w / 2, y: 0),
                       control1: CGPoint(x: w, y: l * 0.38), control2: CGPoint(x: w * 0.64, y: l * 0.16))
            p.closeSubpath()
            return p
        case .snowflake:
            // Six arms, each with a pair of side branches, drawn as one solid shape.
            let c = CGPoint(x: w / 2, y: l / 2)
            let r = min(w, l) / 2 * 0.9
            let arms = CGMutablePath()
            for i in 0..<6 {
                let a = CGFloat(i) * .pi / 3 + .pi / 2
                arms.move(to: c)
                arms.addLine(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
                let b = CGPoint(x: c.x + cos(a) * r * 0.56, y: c.y + sin(a) * r * 0.56)
                for side in [-1.0, 1.0] as [CGFloat] {
                    let ba = a + side * .pi / 4
                    arms.move(to: b)
                    arms.addLine(to: CGPoint(x: b.x + cos(ba) * r * 0.32, y: b.y + sin(ba) * r * 0.32))
                }
            }
            return arms.copy(strokingWithWidth: r * 0.22, lineCap: .round, lineJoin: .round, miterLimit: 4)
                .normalized(using: .winding)
        case .pumpkin:
            // Three overlapping lobes.
            let p = CGMutablePath()
            p.addEllipse(in: CGRect(x: 0, y: l * 0.04, width: w * 0.56, height: l * 0.88))
            p.addEllipse(in: CGRect(x: w * 0.44, y: l * 0.04, width: w * 0.56, height: l * 0.88))
            p.addEllipse(in: CGRect(x: w * 0.2, y: 0, width: w * 0.6, height: l))
            return p.normalized(using: .winding)
        case .starOfDavid:
            // Two interlocking triangles.
            let p = CGMutablePath()
            let c = CGPoint(x: w / 2, y: l / 2)
            let r = min(w, l) / 2
            for start in [CGFloat.pi / 2, -CGFloat.pi / 2] {
                for k in 0..<3 {
                    let a = start + CGFloat(k) * 2 * .pi / 3
                    let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                p.closeSubpath()
            }
            return p.normalized(using: .winding)
        case .year:
            return yearPath(width: w, length: l)
        case .clover:
            // Four round leaves about the middle, and a little curling stem below.
            let p = CGMutablePath()
            let c = CGPoint(x: w / 2, y: l * 0.56)
            let r = min(w, l) * 0.22
            for (dx, dy) in [(0.0, 1.0), (1.0, 0.0), (0.0, -1.0), (-1.0, 0.0)] as [(CGFloat, CGFloat)] {
                let centre = CGPoint(x: c.x + dx * r * 0.95, y: c.y + dy * r * 0.95)
                p.addEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
            }
            let stem = CGMutablePath()
            stem.move(to: CGPoint(x: c.x, y: c.y - r))
            stem.addQuadCurve(to: CGPoint(x: c.x + r * 0.9, y: l * 0.03), control: CGPoint(x: c.x - r * 0.1, y: l * 0.08))
            p.addPath(stem.copy(strokingWithWidth: r * 0.38, lineCap: .round, lineJoin: .round, miterLimit: 4))
            return p.normalized(using: .winding)
        case .egg:
            // Narrow end up by the socket, fuller below.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: w / 2, y: l))
            p.addCurve(to: CGPoint(x: 0, y: l * 0.36), control1: CGPoint(x: w * 0.14, y: l), control2: CGPoint(x: 0, y: l * 0.66))
            p.addCurve(to: CGPoint(x: w / 2, y: 0), control1: CGPoint(x: 0, y: l * 0.12), control2: CGPoint(x: w * 0.22, y: 0))
            p.addCurve(to: CGPoint(x: w, y: l * 0.36), control1: CGPoint(x: w * 0.78, y: 0), control2: CGPoint(x: w, y: l * 0.12))
            p.addCurve(to: CGPoint(x: w / 2, y: l), control1: CGPoint(x: w, y: l * 0.66), control2: CGPoint(x: w * 0.86, y: l))
            p.closeSubpath()
            return p
        case .ghost:
            // A rounded head by the socket, a wavy hem below, and two eyes to see through.
            let p = CGMutablePath()
            let hem = l * 0.2
            p.move(to: CGPoint(x: 0, y: hem))
            p.addLine(to: CGPoint(x: 0, y: l - w / 2))
            p.addArc(center: CGPoint(x: w / 2, y: l - w / 2), radius: w / 2, startAngle: .pi, endAngle: 0, clockwise: true)
            p.addLine(to: CGPoint(x: w, y: hem))
            for k in 0..<3 {
                let x0 = w - CGFloat(k) * w / 3
                p.addQuadCurve(to: CGPoint(x: x0 - w / 3, y: hem), control: CGPoint(x: x0 - w / 6, y: -hem * 0.6))
            }
            p.closeSubpath()
            p.addEllipse(in: CGRect(x: w * 0.24, y: l * 0.52, width: w * 0.16, height: l * 0.17))
            p.addEllipse(in: CGRect(x: w * 0.6, y: l * 0.52, width: w * 0.16, height: l * 0.17))
            return p.normalized(using: .evenOdd)
        case .cocktail:
            // A cocktail glass hanging by its rim: the bowl, a stem and a round foot.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0, y: l))
            p.addLine(to: CGPoint(x: w, y: l))
            p.addLine(to: CGPoint(x: w * 0.56, y: l * 0.46))
            p.addLine(to: CGPoint(x: w * 0.44, y: l * 0.46))
            p.closeSubpath()
            p.addRect(CGRect(x: w * 0.455, y: l * 0.1, width: w * 0.09, height: l * 0.4))
            p.addEllipse(in: CGRect(x: w * 0.2, y: 0, width: w * 0.6, height: l * 0.13))
            return p.normalized(using: .winding)
        case .star:
            // Five points, one pointing down (away from the socket).
            let p = CGMutablePath()
            let c = CGPoint(x: w / 2, y: l / 2)
            let outer = min(w, l) / 2
            let inner = outer * 0.46
            for i in 0..<10 {
                let r = i.isMultiple(of: 2) ? outer : inner
                let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        }
    }

    /// The year in heavy rounded digits, centred in a w × l box.
    private static func yearPath(width w: CGFloat, length l: CGFloat) -> CGPath {
        var font = NSFont.systemFont(ofSize: 100, weight: .black)
        if let rounded = font.fontDescriptor.withDesign(.rounded) {
            font = NSFont(descriptor: rounded, size: 100) ?? font
        }
        let ctFont = font as CTFont
        let chars = Array(BulbStyle.yearText.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        CTFontGetGlyphsForCharacters(ctFont, chars, &glyphs, chars.count)
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, glyphs, &advances, glyphs.count)
        let text = CGMutablePath()
        var x: CGFloat = 0
        for (glyph, advance) in zip(glyphs, advances) {
            if let outline = CTFontCreatePathForGlyph(ctFont, glyph, nil) {
                text.addPath(outline, transform: CGAffineTransform(translationX: x, y: 0))
            }
            x += advance.width
        }
        let box = text.boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return CGPath(rect: CGRect(x: 0, y: 0, width: w, height: l), transform: nil) }
        let s = min(w / box.width, l / box.height)
        var t = CGAffineTransform(translationX: (w - box.width * s) / 2, y: (l - box.height * s) / 2)
            .scaledBy(x: s, y: s)
            .translatedBy(x: -box.minX, y: -box.minY)
        return text.copy(using: &t) ?? text
    }

    private static func highlight(_ ctx: CGContext, _ style: BulbStyle, width w: CGFloat, length l: CGFloat, alpha: CGFloat) {
        ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        switch style {
        case .classic:
            ctx.fillEllipse(in: CGRect(x: w * 0.24, y: l * 0.46, width: w * 0.18, height: l * 0.34))
        case .star, .starOfDavid, .snowflake:
            ctx.fillEllipse(in: CGRect(x: w * 0.36, y: l * 0.5, width: w * 0.14, height: l * 0.14))
        case .fairy, .icicle, .festoon:
            ctx.fillEllipse(in: CGRect(x: w * 0.24, y: l * 0.52, width: w * 0.24, height: l * 0.24))
        case .heart:
            ctx.fillEllipse(in: CGRect(x: w * 0.18, y: l * 0.5, width: w * 0.18, height: l * 0.18))
        case .pumpkin:
            ctx.fillEllipse(in: CGRect(x: w * 0.3, y: l * 0.5, width: w * 0.14, height: l * 0.26))
        case .year:
            break   // the digits are too thin for a highlight
        case .clover:
            ctx.fillEllipse(in: CGRect(x: w * 0.4, y: l * 0.74, width: w * 0.1, height: l * 0.1))
        case .egg:
            // A painted zigzag band, and a shine.
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(alpha * 0.9).cgColor)
            ctx.setLineWidth(max(1, w * 0.07))
            ctx.setLineJoin(.round)
            let y = l * 0.42, h = l * 0.07
            ctx.move(to: CGPoint(x: w * 0.04, y: y))
            for k in 1...6 {
                ctx.addLine(to: CGPoint(x: w * 0.04 + w * 0.92 * CGFloat(k) / 6, y: k.isMultiple(of: 2) ? y : y + h))
            }
            ctx.strokePath()
            ctx.fillEllipse(in: CGRect(x: w * 0.24, y: l * 0.6, width: w * 0.16, height: l * 0.2))
        case .ghost:
            ctx.fillEllipse(in: CGRect(x: w * 0.2, y: l * 0.76, width: w * 0.16, height: l * 0.1))
        case .cocktail:
            // An olive in the glass.
            ctx.fillEllipse(in: CGRect(x: w * 0.42, y: l * 0.68, width: w * 0.16, height: w * 0.16))
        }
    }

    private func radial(_ ctx: CGContext, centre: CGPoint, radius: CGFloat, colors: [NSColor], locations: [CGFloat]) {
        let cg = colors.map { $0.cgColor } as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: cg, locations: locations) else { return }
        ctx.drawRadialGradient(gradient, startCenter: centre, startRadius: 0,
                               endCenter: centre, endRadius: radius,
                               options: [.drawsAfterEndLocation])
    }

    private func render(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage {
        let pw = max(1, Int((size.width * scale).rounded(.up)))
        let ph = max(1, Int((size.height * scale).rounded(.up)))
        let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        ctx.setShouldAntialias(true)
        draw(ctx)
        return ctx.makeImage()!
    }
}
