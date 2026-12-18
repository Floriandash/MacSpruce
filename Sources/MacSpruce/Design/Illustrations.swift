import SwiftUI

// MARK: - Formes de base

struct RegularPolygon: Shape {
    var sides: Int
    var cornerRadius: CGFloat = 26
    var rotation: Angle = .zero

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let pts = (0..<sides).map { i -> CGPoint in
            let a = rotation.radians + Double(i) * 2 * .pi / Double(sides) - .pi / 2
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
        var p = Path()
        for i in 0..<sides {
            let prev = pts[(i + sides - 1) % sides], cur = pts[i], next = pts[(i + 1) % sides]
            let start = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
            if i == 0 { p.move(to: start) }
            p.addArc(tangent1End: cur, tangent2End: next, radius: cornerRadius)
        }
        p.closeSubpath()
        return p
    }
}

/// Forme « trèfle » douce à quatre lobes.
struct Quatrefoil: Shape {
    var pinch: CGFloat = 0.16
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let k = pinch
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + w * 0.5, y: rect.minY + h * k))
        p.addCurve(to: CGPoint(x: rect.maxX - w * k, y: rect.minY + h * 0.5),
                   control1: CGPoint(x: rect.minX + w * 0.82, y: rect.minY - h * 0.08),
                   control2: CGPoint(x: rect.maxX + w * 0.08, y: rect.minY + h * 0.18))
        p.addCurve(to: CGPoint(x: rect.minX + w * 0.5, y: rect.maxY - h * k),
                   control1: CGPoint(x: rect.maxX + w * 0.08, y: rect.minY + h * 0.82),
                   control2: CGPoint(x: rect.minX + w * 0.82, y: rect.maxY + h * 0.08))
        p.addCurve(to: CGPoint(x: rect.minX + w * k, y: rect.minY + h * 0.5),
                   control1: CGPoint(x: rect.minX + w * 0.18, y: rect.maxY + h * 0.08),
                   control2: CGPoint(x: rect.minX - w * 0.08, y: rect.minY + h * 0.82))
        p.addCurve(to: CGPoint(x: rect.minX + w * 0.5, y: rect.minY + h * k),
                   control1: CGPoint(x: rect.minX - w * 0.08, y: rect.minY + h * 0.18),
                   control2: CGPoint(x: rect.minX + w * 0.18, y: rect.minY - h * 0.08))
        p.closeSubpath()
        return p
    }
}

struct AnyShapeBox: Shape {
    let builder: @Sendable (CGRect) -> Path
    init<S: Shape>(_ s: S) { builder = { s.path(in: $0) } }
    func path(in rect: CGRect) -> Path { builder(rect) }
}

// MARK: - Pictogrammes dessinés (pas de SF Symbols)

enum Glyph {
    static func path(for section: AppSection, in r: CGRect) -> Path {
        switch section {
        case .smartCare: sparkle(r)
        case .cleanup: drop(r)
        case .protection: shield(r)
        case .performance: bolt(r)
        case .applications: appGrid(r)
        case .clutter: folder(r)
        case .telescope: lens(r)
        case .cloud: cloud(r)
        case .tools: layers(r)
        case .activity: chart(r)
        }
    }

    static func sparkle(_ r: CGRect) -> Path {
        var p = Path()
        func star(_ c: CGPoint, _ s: CGFloat) {
            p.move(to: CGPoint(x: c.x, y: c.y - s))
            p.addQuadCurve(to: CGPoint(x: c.x + s, y: c.y), control: CGPoint(x: c.x + s * 0.18, y: c.y - s * 0.18))
            p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + s), control: CGPoint(x: c.x + s * 0.18, y: c.y + s * 0.18))
            p.addQuadCurve(to: CGPoint(x: c.x - s, y: c.y), control: CGPoint(x: c.x - s * 0.18, y: c.y + s * 0.18))
            p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - s), control: CGPoint(x: c.x - s * 0.18, y: c.y - s * 0.18))
            p.closeSubpath()
        }
        star(CGPoint(x: r.midX - r.width * 0.08, y: r.midY + r.height * 0.06), r.width * 0.36)
        star(CGPoint(x: r.maxX - r.width * 0.16, y: r.minY + r.height * 0.18), r.width * 0.15)
        p.addEllipse(in: CGRect(x: r.maxX - r.width * 0.26, y: r.maxY - r.height * 0.24, width: r.width * 0.12, height: r.width * 0.12))
        return p
    }

    static func drop(_ r: CGRect) -> Path {
        var p = Path()
        let w = r.width * 0.7, x = r.midX - w / 2
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addCurve(to: CGPoint(x: x + w, y: r.maxY - w * 0.5),
                   control1: CGPoint(x: r.midX + w * 0.18, y: r.minY + r.height * 0.25),
                   control2: CGPoint(x: x + w, y: r.maxY - w * 0.95))
        p.addArc(center: CGPoint(x: r.midX, y: r.maxY - w * 0.5), radius: w / 2,
                 startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY),
                   control1: CGPoint(x: x, y: r.maxY - w * 0.95),
                   control2: CGPoint(x: r.midX - w * 0.18, y: r.minY + r.height * 0.25))
        p.closeSubpath()
        return p
    }

    static func shield(_ r: CGRect) -> Path {
        var p = Path()
        let w = r.width * 0.82, x = r.midX - w / 2
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addCurve(to: CGPoint(x: x + w, y: r.minY + r.height * 0.16),
                   control1: CGPoint(x: r.midX + w * 0.22, y: r.minY + r.height * 0.1),
                   control2: CGPoint(x: x + w * 0.85, y: r.minY + r.height * 0.14))
        p.addCurve(to: CGPoint(x: r.midX, y: r.maxY),
                   control1: CGPoint(x: x + w, y: r.minY + r.height * 0.62),
                   control2: CGPoint(x: r.midX + w * 0.25, y: r.maxY - r.height * 0.1))
        p.addCurve(to: CGPoint(x: x, y: r.minY + r.height * 0.16),
                   control1: CGPoint(x: r.midX - w * 0.25, y: r.maxY - r.height * 0.1),
                   control2: CGPoint(x: x, y: r.minY + r.height * 0.62))
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY),
                   control1: CGPoint(x: x + w * 0.15, y: r.minY + r.height * 0.14),
                   control2: CGPoint(x: r.midX - w * 0.22, y: r.minY + r.height * 0.1))
        p.closeSubpath()
        return p
    }

    static func shieldCheck(_ r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.33, y: r.minY + r.height * 0.5))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.46, y: r.minY + r.height * 0.63))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.68, y: r.minY + r.height * 0.38))
        return p
    }

    static func bolt(_ r: CGRect) -> Path {
        var p = Path()
        let pts: [(CGFloat, CGFloat)] = [(0.62, 0.0), (0.16, 0.56), (0.46, 0.56), (0.36, 1.0), (0.84, 0.40), (0.54, 0.40)]
        p.move(to: CGPoint(x: r.minX + r.width * pts[0].0, y: r.minY + r.height * pts[0].1))
        for pt in pts.dropFirst() { p.addLine(to: CGPoint(x: r.minX + r.width * pt.0, y: r.minY + r.height * pt.1)) }
        p.closeSubpath()
        return p
    }

    static func appGrid(_ r: CGRect) -> Path {
        var p = Path()
        let s = r.width * 0.4, gap = r.width * 0.12
        let origin = CGPoint(x: r.midX - s - gap / 2, y: r.midY - s - gap / 2)
        for (i, j) in [(0, 0), (1, 0), (0, 1)] {
            p.addRoundedRect(in: CGRect(x: origin.x + CGFloat(i) * (s + gap), y: origin.y + CGFloat(j) * (s + gap),
                                        width: s, height: s), cornerSize: CGSize(width: s * 0.28, height: s * 0.28))
        }
        p.addEllipse(in: CGRect(x: origin.x + s + gap, y: origin.y + s + gap, width: s, height: s))
        return p
    }

    static func folder(_ r: CGRect) -> Path {
        var p = Path()
        let h = r.height * 0.72, y = r.midY - h / 2
        p.addRoundedRect(in: CGRect(x: r.minX, y: y + h * 0.16, width: r.width, height: h * 0.84),
                         cornerSize: CGSize(width: r.width * 0.1, height: r.width * 0.1))
        p.addRoundedRect(in: CGRect(x: r.minX, y: y, width: r.width * 0.46, height: h * 0.32),
                         cornerSize: CGSize(width: r.width * 0.08, height: r.width * 0.08))
        return p
    }

    static func lens(_ r: CGRect) -> Path {
        var p = Path()
        let d = r.width * 0.72
        let ring = CGRect(x: r.minX, y: r.minY, width: d, height: d).insetBy(dx: d * 0.1, dy: d * 0.1)
        p.addPath(Path(ellipseIn: ring).strokedPath(StrokeStyle(lineWidth: d * 0.2)))
        var handle = Path()
        handle.addRoundedRect(in: CGRect(x: -r.width * 0.08, y: 0, width: r.width * 0.16, height: r.width * 0.34),
                              cornerSize: CGSize(width: r.width * 0.08, height: r.width * 0.08))
        let t = CGAffineTransform(translationX: r.minX + d * 0.86, y: r.minY + d * 0.86).rotated(by: -.pi / 4)
        p.addPath(handle, transform: t)
        return p
    }

    static func cloud(_ r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        p.addEllipse(in: CGRect(x: r.minX + w * 0.0, y: r.minY + h * 0.42, width: w * 0.42, height: h * 0.42))
        p.addEllipse(in: CGRect(x: r.minX + w * 0.2, y: r.minY + h * 0.14, width: w * 0.52, height: h * 0.52))
        p.addEllipse(in: CGRect(x: r.minX + w * 0.56, y: r.minY + h * 0.34, width: w * 0.44, height: h * 0.44))
        p.addRoundedRect(in: CGRect(x: r.minX + w * 0.18, y: r.minY + h * 0.56, width: w * 0.66, height: h * 0.28),
                         cornerSize: CGSize(width: 4, height: 4))
        return p
    }

    static func layers(_ r: CGRect) -> Path {
        var p = Path()
        for k in 0..<3 {
            let y = r.minY + r.height * (0.12 + CGFloat(k) * 0.2)
            var l = Path()
            l.move(to: CGPoint(x: r.midX, y: y))
            l.addLine(to: CGPoint(x: r.maxX, y: y + r.height * 0.2))
            l.addLine(to: CGPoint(x: r.midX, y: y + r.height * 0.4))
            l.addLine(to: CGPoint(x: r.minX, y: y + r.height * 0.2))
            l.closeSubpath()
            p.addPath(l)
        }
        return p
    }

    static func chart(_ r: CGRect) -> Path {
        var p = Path()
        let bars: [CGFloat] = [0.35, 0.55, 0.45, 0.8]
        let bw = r.width * 0.16, gap = (r.width - bw * 4) / 3
        for (i, v) in bars.enumerated() {
            let x = r.minX + CGFloat(i) * (bw + gap)
            p.addRoundedRect(in: CGRect(x: x, y: r.maxY - r.height * v, width: bw, height: r.height * v),
                             cornerSize: CGSize(width: bw * 0.4, height: bw * 0.4))
        }
        return p
    }

    static func container(for section: AppSection) -> AnyShapeBox {
        switch section {
        case .smartCare, .telescope: AnyShapeBox(RoundedRectangle(cornerRadius: 70, style: .continuous))
        case .cleanup: AnyShapeBox(Circle())
        case .protection: AnyShapeBox(RegularPolygon(sides: 8, cornerRadius: 34, rotation: .degrees(22.5)))
        case .performance: AnyShapeBox(RegularPolygon(sides: 5, cornerRadius: 44, rotation: .degrees(180)))
        case .applications: AnyShapeBox(RegularPolygon(sides: 6, cornerRadius: 40))
        case .clutter, .cloud: AnyShapeBox(Quatrefoil())
        case .tools, .activity: AnyShapeBox(RoundedRectangle(cornerRadius: 56, style: .continuous))
        }
    }
}

// MARK: - Illustration volumétrique

/// Illustration « verre » en relief : extrusion, reflets, ombre portée et pictogramme sculpté.
struct VolumetricIllustration: View {
    let section: AppSection
    var size: CGFloat = 340
    var animated: Bool = true
    @State private var float = false

    var body: some View {
        let pal = section.palette
        let shape = Glyph.container(for: section)
        let depth = size * 0.045

        ZStack {
            // Halo
            Circle()
                .fill(RadialGradient(colors: [pal.accent.opacity(0.55), .clear], center: .center,
                                     startRadius: 0, endRadius: size * 0.75))
                .frame(width: size * 1.5, height: size * 1.5)

            // Ombre au sol
            Ellipse()
                .fill(RadialGradient(colors: [Color.black.opacity(0.45), .clear], center: .center,
                                     startRadius: 0, endRadius: size * 0.42))
                .frame(width: size * 0.9, height: size * 0.16)
                .offset(y: size * 0.56)

            ZStack {
                // Tranche (extrusion)
                shape
                    .fill(LinearGradient(colors: [pal.base.opacity(0.9), pal.deep], startPoint: .top, endPoint: .bottom))
                    .offset(y: depth)

                // Face principale en verre
                shape
                    .fill(LinearGradient(colors: [pal.accent.opacity(0.95), pal.base, pal.deep.opacity(0.95)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        shape.fill(RadialGradient(colors: [.white.opacity(0.45), .clear],
                                                  center: UnitPoint(x: 0.3, y: 0.15),
                                                  startRadius: 0, endRadius: size * 0.6))
                    )
                    .overlay(
                        shape.stroke(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.05), pal.accent.opacity(0.6)],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing),
                                     lineWidth: size * 0.012)
                    )

                // Cuvette intérieure
                shape
                    .fill(LinearGradient(colors: [pal.deep.opacity(0.55), pal.base.opacity(0.15)],
                                         startPoint: .top, endPoint: .bottom))
                    .scaleEffect(0.8)
                    .blur(radius: 2)

                glyph(pal: pal)
            }
            .frame(width: size, height: size)
            .rotation3DEffect(.degrees(float ? 6 : -4), axis: (x: 1, y: -0.6, z: 0), perspective: 0.6)
            .offset(y: float ? -8 : 8)
        }
        .frame(width: size * 1.2, height: size * 1.25)
        .onAppear {
            guard animated else { return }
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { float = true }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func glyph(pal: Palette) -> some View {
        let g = size * 0.42
        GlyphShape(section: section)
            .fill(LinearGradient(colors: [.white, Color(white: 0.86), pal.accent.opacity(0.7)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: g, height: g)
            .shadow(color: pal.deep.opacity(0.6), radius: 10, y: 8)
            .shadow(color: .white.opacity(0.4), radius: 1, y: -1)
            .overlay {
                if section == .protection {
                    GlyphCheck().stroke(pal.base, style: StrokeStyle(lineWidth: g * 0.08, lineCap: .round, lineJoin: .round))
                        .frame(width: g, height: g)
                }
            }
    }
}

struct GlyphShape: Shape {
    let section: AppSection
    func path(in rect: CGRect) -> Path { Glyph.path(for: section, in: rect) }
}

struct GlyphCheck: Shape {
    func path(in rect: CGRect) -> Path { Glyph.shieldCheck(rect) }
}

/// Petite pastille d'icône (barre latérale, listes).
struct SectionBadge: View {
    let section: AppSection
    var size: CGFloat = 30
    var body: some View {
        let pal = section.palette
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(LinearGradient(colors: [pal.accent, pal.base], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .stroke(.white.opacity(0.45), lineWidth: 0.8))
                .shadow(color: pal.deep.opacity(0.5), radius: 3, y: 2)
            GlyphShape(section: section)
                .fill(.white)
                .frame(width: size * 0.56, height: size * 0.56)
        }
        .frame(width: size, height: size)
    }
}
