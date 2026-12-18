import SwiftUI
import MacSpruceCore

/// Fond animé : dégradé profond, lueurs diffuses.
struct SectionBackground: View {
    let section: AppSection
    @Environment(\.colorScheme) private var scheme

    /// Fond statique : l'ancienne animation continue (deux grands halos en mouvement) redessinait toute la fenêtre
    /// en permanence et ralentissait l'application.
    var body: some View {
        let pal = section.palette
        let light = scheme == .light
        ZStack {
            LinearGradient(colors: [light ? pal.base.opacity(0.92) : pal.base, pal.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(RadialGradient(colors: [pal.accent.opacity(light ? 0.34 : 0.42), .clear], center: .center, startRadius: 0, endRadius: 450))
                .frame(width: 900, height: 900).offset(x: 210, y: -160)
            Circle().fill(RadialGradient(colors: [pal.glow.opacity(0.4), .clear], center: .center, startRadius: 0, endRadius: 360))
                .frame(width: 720, height: 720).offset(x: -340, y: 290)
        }
        .drawingGroup()
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: section)
    }
}

private struct SnapshotModeKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Vrai pendant les captures hors écran (ImageRenderer ne sait pas dessiner les ScrollView).
    var snapshotMode: Bool {
        get { self[SnapshotModeKey.self] }
        set { self[SnapshotModeKey.self] = newValue }
    }
}

struct AdaptiveScroll<Content: View>: View {
    @Environment(\.snapshotMode) private var snapshot
    @ViewBuilder var content: Content
    var body: some View {
        if snapshot {
            VStack(spacing: 0) { content; Spacer(minLength: 0) }.frame(maxHeight: .infinity, alignment: .top).clipped()
        } else {
            ScrollView { content }
        }
    }
}

/// Grand bouton circulaire d'action principale.
struct PrimaryOrbButton: View {
    let title: String
    let palette: Palette
    var enabled: Bool = true
    var action: () -> Void
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(palette.glow.opacity(enabled ? 0.45 : 0.1))
                    .frame(width: 150, height: 150)
                    .blur(radius: 26)
                    .scaleEffect(pulse ? 1.08 : 0.92)
                Circle()
                    .fill(LinearGradient(colors: [palette.accent, palette.glow, palette.base],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().stroke(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.15)],
                                                            startPoint: .top, endPoint: .bottom), lineWidth: 3))
                    .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.35), .clear],
                                                          center: UnitPoint(x: 0.5, y: 0.15),
                                                          startRadius: 0, endRadius: 60)))
                    .frame(width: 112, height: 112)
                    .shadow(color: palette.deep.opacity(0.6), radius: 14, y: 10)
                Text(title)
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .frame(width: 100)
            }
            .saturation(enabled ? 1 : 0.2)
            .opacity(enabled ? 1 : 0.6)
        }
        .buttonStyle(PressableStyle())
        .disabled(!enabled)
        .onAppear {
            withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Bouton secondaire « verre ».
struct GlassButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 9)
            .foregroundStyle(prominent ? Color.black.opacity(0.85) : .white)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(prominent ? AnyShapeStyle(Color.white.opacity(configuration.isPressed ? 0.75 : 0.95))
                                    : AnyShapeStyle(Color.white.opacity(configuration.isPressed ? 0.25 : 0.14)))
            )
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 0.8))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Carte translucide arrondie.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.white.opacity(0.09))
                    .background(.ultraThinMaterial.opacity(0.35), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            )
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.05)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

struct FeatureRow: View {
    let icon: String
    let text: String
    let palette: Palette
    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [palette.accent, palette.glow], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.5), lineWidth: 0.8))
                    .shadow(color: palette.deep.opacity(0.5), radius: 4, y: 3)
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            Text(text).font(Typo.feature).foregroundStyle(.white)
        }
    }
}

struct InDevelopmentBadge: View {
    var text = "En développement"
    var body: some View {
        Label(text, systemImage: "hammer.fill")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(.black.opacity(0.25)))
            .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 0.8))
            .foregroundStyle(.white.opacity(0.9))
    }
}

/// Jauge circulaire.
struct RingGauge: View {
    let value: Double
    let color: Color
    var lineWidth: CGFloat = 10
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, value)))
                .stroke(AngularGradient(colors: [color.opacity(0.6), color], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.6), value: value)
        }
    }
}

struct BarGauge: View {
    let value: Double
    var colors: [Color] = [Color(hex: 0x5BE39A), Color(hex: 0x56C2FF)]
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, geo.size.width * min(1, max(0, value))))
                    .animation(.easeInOut(duration: 0.6), value: value)
            }
        }
        .frame(height: 8)
    }
}

/// Mise en page d'un écran d'introduction : illustration à gauche, texte à droite, bouton en bas.
struct ModuleIntroLayout<Accessory: View>: View {
    let section: AppSection
    var buttonTitle = "Analyser"
    var buttonEnabled = true
    var action: () -> Void
    @ViewBuilder var accessory: Accessory

    var body: some View {
        let pal = section.palette
        VStack(spacing: 0) {
            HStack(spacing: 40) {
                VolumetricIllustration(section: section, size: 300)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 22) {
                    if !section.isAvailable { InDevelopmentBadge() }
                    Text(section.headline)
                        .font(Typo.hero())
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(section.subtitle)
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 440, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(section.features, id: \.1) { f in FeatureRow(icon: f.0, text: f.1, palette: pal) }
                    }
                    .padding(.top, 6)
                    accessory
                }
                .frame(maxWidth: 480, alignment: .leading)
                .padding(.trailing, 40)
            }
            .frame(maxHeight: .infinity)
            PrimaryOrbButton(title: buttonTitle, palette: pal, enabled: buttonEnabled, action: action)
                .padding(.bottom, 24)
        }
    }
}

extension View {
    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

enum Fmt {
    static func bytes(_ b: Int64) -> String { ByteFormat.string(b) }
    static func bytes(_ b: UInt64) -> String { ByteFormat.string(Int64(clamping: b)) }
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    static func date(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }
    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        return f.localizedString(for: d, relativeTo: Date())
    }
}


// MARK: - Progression

/// Barre de progression moderne : déterminée (avec pourcentage et temps restant estimé) ou indéterminée.
struct ModernProgressBar: View {
    var fraction: Double?
    var startedAt: Date?
    @State private var sweep: CGFloat = 0

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    if let f = fraction {
                        Capsule()
                            .fill(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(12, geo.size.width * min(1, max(0, f))))
                            .shadow(color: .white.opacity(0.45), radius: 6)
                            .animation(.easeOut(duration: 0.4), value: f)
                    } else {
                        Capsule()
                            .fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.9), .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * 0.4)
                            .offset(x: sweep * geo.size.width * 0.6)
                    }
                }
            }
            .frame(height: 8)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack {
                    Text(fraction.map { "\(Int(min(1, max(0, $0)) * 100)) %" } ?? "En cours…").monospacedDigit()
                    Spacer()
                    Text(Self.etaText(fraction: fraction, startedAt: startedAt, now: ctx.date))
                }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(maxWidth: 460)
        .onAppear { withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { sweep = 1 } }
    }

    static func eta(fraction: Double?, startedAt: Date?, now: Date = Date()) -> TimeInterval? {
        guard let f = fraction, let s = startedAt, f >= 0.02, f < 1 else { return nil }
        let elapsed = now.timeIntervalSince(s)
        guard elapsed >= 4 else { return nil }
        return elapsed * (1 - f) / f
    }

    static func etaText(fraction: Double?, startedAt: Date?, now: Date) -> String {
        guard let t = eta(fraction: fraction, startedAt: startedAt, now: now) else {
            return fraction == nil ? "" : "Estimation du temps restant…"
        }
        if t < 60 { return "moins d'une minute restante" }
        let m = Int((t / 60).rounded())
        if m < 60 { return "environ \(m) min restante\(m > 1 ? "s" : "")" }
        return "environ \(m / 60) h \(String(format: "%02d", m % 60)) restantes"
    }
}

/// Point blanc pulsant : une action est en cours dans ce module.
struct BusyDot: View {
    @State private var pulse = false
    var body: some View {
        Circle().fill(.white).frame(width: 8, height: 8)
            .shadow(color: .white.opacity(0.8), radius: 4)
            .opacity(pulse ? 1 : 0.3)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
            .help("Action en cours")
    }
}

/// Anneau de progression (ou rotation si la durée est inconnue) affiché dans la barre latérale.
struct StatusRing: View {
    let fraction: Double?
    @State private var spin = false
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.28), lineWidth: 2.5)
            if let f = fraction {
                Circle().trim(from: 0, to: max(0.04, min(1, f))).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Circle().trim(from: 0, to: 0.28).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .onAppear { withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true } }
            }
        }
        .frame(width: 16, height: 16).help("Action en cours")
    }
}

/// Coche : le module a terminé son travail.
struct StatusCheck: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white).help("Terminé")
    }
}
