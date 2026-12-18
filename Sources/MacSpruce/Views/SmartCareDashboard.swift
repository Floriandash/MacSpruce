import SwiftUI
import MacSpruceCore

/// Tableau de bord d'Entretien intelligent : une carte par module, la carte active s'agrandit et montre son avancement.
struct SmartCareDashboard: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: SmartCareModel
    private let rows: [[SmartCareModel.Kind]] = [[.cleanup, .protection, .performance], [.applications, .clutter]]
    private let gap: CGFloat = 14

    private var title: String {
        switch model.phase {
        case .idle, .scanning: return "Analyse de votre Mac…"
        case .ready: return "Vos tâches sont prêtes. Voici ce que nous avons trouvé :"
        case .executing: return "Exécution de vos tâches…"
        case .done: return "Bravo, votre Mac est en pleine forme !"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(Typo.hero(32)).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.top, 16).padding(.horizontal, 30)
            GeometryReader { geo in
                let rowH = (geo.size.height - gap) / 2
                VStack(spacing: gap) {
                    ForEach(rows.indices, id: \.self) { r in
                        HStack(spacing: gap) {
                            let weights = rows[r].map { weight($0) }
                            let total = weights.reduce(0, +)
                            ForEach(Array(rows[r].enumerated()), id: \.element) { i, kind in
                                let w = (geo.size.width - gap * CGFloat(rows[r].count - 1)) * weights[i] / total
                                SmartCareCard(kind: kind, card: model.cards[kind] ?? .init(), expanded: model.current == kind && (model.phase == .scanning || model.phase == .executing),
                                              phase: model.phase,
                                              toggle: { model.toggle(kind) }, open: { model.open(kind) })
                                    .frame(width: w, height: rowH)
                            }
                        }
                    }
                }
                .animation(.spring(response: 0.5, dampingFraction: 0.85), value: model.current)
            }
            .padding(.horizontal, 28)
            footer.frame(height: 130)
        }
    }

    private func weight(_ k: SmartCareModel.Kind) -> CGFloat {
        (model.current == k && (model.phase == .scanning || model.phase == .executing)) ? 2.4 : 1
    }

    @ViewBuilder private var footer: some View {
        switch model.phase {
        case .scanning:
            VStack(spacing: 10) {
                ModernProgressBar(fraction: model.fraction, startedAt: model.startedAt)
                Button("Arrêter") { model.stop() }.buttonStyle(GlassButtonStyle())
            }
        case .executing:
            ModernProgressBar(fraction: model.fraction, startedAt: model.startedAt).padding(.top, 20)
        case .ready:
            ActionOrb(title: model.canExecute ? "Exécuter" : "Terminer") { model.execute() }
        case .done:
            Button { app.selection = .activity } label: { Label("Afficher l'historique", systemImage: "clock.arrow.circlepath") }
                .buttonStyle(GlassButtonStyle()).padding(.top, 30)
        case .idle: EmptyView()
        }
    }
}

struct SmartCareCard: View {
    let kind: SmartCareModel.Kind
    let card: SmartCareModel.Card
    let expanded: Bool
    let phase: SmartCareModel.Phase
    var toggle: () -> Void
    var open: () -> Void

    var body: some View {
        let pal = kind.section.palette
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [pal.base.opacity(expanded ? 0.95 : 0.55), pal.deep.opacity(0.9)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VolumetricIllustration(section: kind.section, size: expanded ? 200 : 130, animated: false)
                .offset(x: expanded ? 40 : 30, y: -20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .opacity(card.status == .pending && phase == .scanning ? 0.5 : 1)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if phase == .ready, kind.runnable, card.included || card.status == .ready, card.headline != "" {
                        Button(action: toggle) {
                            Image(systemName: card.included ? "checkmark.square.fill" : "square").font(.system(size: 18))
                        }.buttonStyle(.plain)
                    }
                    Text(kind.title).font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 0)
                content
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 1))
    }

    @ViewBuilder private var content: some View {
        if expanded, !card.steps.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(card.steps.prefix(6)) { s in
                    HStack(spacing: 8) {
                        Text(s.title).lineLimit(1).font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 6)
                        if s.bytes > 0 { Text(Fmt.bytes(s.bytes)).font(.system(size: 12)).monospacedDigit().opacity(0.8) }
                        if s.done { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                        else if card.steps.first(where: { !$0.done })?.id == s.id { ProgressView().controlSize(.mini) }
                        else { Circle().fill(.white.opacity(0.35)).frame(width: 7, height: 7) }
                    }
                    .foregroundStyle(.white)
                }
            }
            .padding(.bottom, 4)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                switch card.status {
                case .pending:
                    Text(phase == .scanning ? "en attente…" : "").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
                case .working:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(card.detail.isEmpty ? "Analyse…" : card.detail).font(.system(size: 13)) }
                        .foregroundStyle(.white.opacity(0.85))
                default:
                    Text(card.headline).font(.system(size: expanded ? 30 : 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.7)
                    HStack {
                        if card.status == .done {
                            Label(card.detail.isEmpty ? "Terminé" : card.detail, systemImage: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color(hex: 0x7CF0A8))
                        } else if card.status == .unavailable {
                            Label(card.detail, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12)).foregroundStyle(.yellow.opacity(0.9))
                        } else {
                            Text(card.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
                        }
                        Spacer(minLength: 4)
                        if (phase == .ready || phase == .done), card.status != .unavailable || kind == .protection {
                            Button("Examiner", action: open).buttonStyle(GlassButtonStyle())
                        }
                    }
                }
            }
        }
    }
}

/// Grand bouton circulaire d'action (« Exécuter »).
struct ActionOrb: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 104, height: 104)
                .background(Circle().fill(LinearGradient(colors: [Color(hex: 0xE24BF0), Color(hex: 0x8A1FC8)], startPoint: .top, endPoint: .bottom)))
                .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 2))
                .shadow(color: Color(hex: 0xD04BEA).opacity(0.6), radius: 18)
        }
        .buttonStyle(.plain)
    }
}
