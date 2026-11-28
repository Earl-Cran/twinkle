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
        case .star: return length * 0.95
        }
    }

    var glassLength: CGFloat {
        switch style {
        case .classic: return length
        case .fairy, .icicle: return length * 0.42
        case .festoon: return length * 0.78
        case .star: return length * 0.95
        }
    }

    var socketLength: CGFloat {
        switch style {
        case .classic: return length * 0.34
        case .festoon: return length * 0.3
        case .fairy, .icicle: return length * 0.12
        case .star: return length * 0.14
        }
    }

    var socketWidth: CGFloat {
        switch style {
        case .classic: return length * 0.44
        case .festoon: return length * 0.36
        case .fairy, .icicle: return length * 0.16
        case .star: return length * 0.18
        }
    }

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
        let key = "\(color.hexString)-\(geometry.style.rawValue)-\(Int((geometry.length * 10).rounded()))"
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

    private static func highlight(_ ctx: CGContext, _ style: BulbStyle, width w: CGFloat, length l: CGFloat, alpha: CGFloat) {
        ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        switch style {
        case .classic:
            ctx.fillEllipse(in: CGRect(x: w * 0.24, y: l * 0.46, width: w * 0.18, height: l * 0.34))
        case .star:
            ctx.fillEllipse(in: CGRect(x: w * 0.36, y: l * 0.5, width: w * 0.14, height: l * 0.14))
        case .fairy, .icicle, .festoon:
            ctx.fillEllipse(in: CGRect(x: w * 0.24, y: l * 0.52, width: w * 0.24, height: l * 0.24))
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
