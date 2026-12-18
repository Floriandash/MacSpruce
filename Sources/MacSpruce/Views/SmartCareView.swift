import SwiftUI
import MacSpruceCore

/// Entretien intelligent : accueil, puis tableau de bord (analyse de tous les modules, exécution, bilan).
struct SmartCareView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: SmartCareModel

    var body: some View {
        Group {
            if model.phase == .idle {
                ModuleIntroLayout(section: .smartCare, action: { model.run() }) { StatusStrip() }
            } else {
                SmartCareDashboard(model: model)
            }
        }
    }
}

/// Résumé en direct sous l'introduction (données réelles).
struct StatusStrip: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        StatusStripContent(metrics: app.metrics, activity: app.activity)
    }
}

private struct StatusStripContent: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var metrics: LiveMetrics
    @ObservedObject var activity: ActivityModel

    var body: some View {
        HStack(spacing: 10) {
            chip("internaldrive", metrics.disk.map { "\(Fmt.bytes($0.available)) libres" } ?? "—")
            chip("memorychip", metrics.memory.map { "Mémoire \(Fmt.percent($0.pressure))" } ?? "—")
            chip(app.native?.gatekeeperEnabled == false ? "exclamationmark.shield" : "checkmark.shield",
                 app.native == nil ? "Protection…" : (app.native?.gatekeeperEnabled == false ? "Gatekeeper inactif" : "macOS protégé"))
        }
        .padding(.top, 8)
        if let last = activity.lastScan {
            Text("Dernière analyse \(Fmt.relative(last.date)) — \(last.module)")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        }
    }

    private func chip(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(0.12)))
            .foregroundStyle(.white)
    }
}

struct ScanningView: View {
    let section: AppSection
    let status: String
    var fraction: Double? = nil
    var startedAt: Date? = nil
    var onCancel: () -> Void
    @State private var spin = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                VolumetricIllustration(section: section, size: 240)
                Circle()
                    .trim(from: 0, to: 0.25)
                    .stroke(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: 330, height: 330)
                    .rotationEffect(.degrees(spin ? 360 : 0))
            }
            Text("Analyse en cours…").font(Typo.hero(36)).foregroundStyle(.white)
            Text(status).font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
            ModernProgressBar(fraction: fraction, startedAt: startedAt)
            Spacer()
            StopOrb(section: section, onStop: onCancel).padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
        .onAppear { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { spin = true } }
    }
}
