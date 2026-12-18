import SwiftUI
import MacSpruceCore

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 0) {
                Sidebar()
                    .frame(width: 270)
                Rectangle().fill(.white.opacity(0.08)).frame(width: 1).padding(.vertical, 40)
                detail
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 46) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(app.selection)
                    .overlay(alignment: .topLeading) { RestartOverlay(section: app.selection).padding(.top, 8).padding(.leading, 14) }
                    .transition(.opacity)
        }
        .overlay(alignment: .bottom) { BackgroundScanCard(malware: app.malware, smart: app.smartCare).padding(.bottom, 16) }
        .background { SectionBackground(section: app.selection) }
        .animation(.easeInOut(duration: 0.18), value: app.selection)
        .frame(minWidth: 1120, minHeight: 740)
        .preferredColorScheme(nil)
        .modifier(AccessSheet(access: app.access))
    }

    @ViewBuilder
    private var detail: some View {
        switch app.selection {
        case .smartCare: SmartCareView(model: app.smartCare)
        case .cleanup: CleanupView(session: app.cleanup)
        case .protection: ProtectionView(malware: app.malware)
        case .performance: PerformanceView(metrics: app.metrics, model: app.performance)
        case .clutter: ClutterView(session: app.clutter)
        case .applications: AppsView(model: app.apps)
        case .telescope: TelescopeView(model: app.telescope)
        case .cloud: CloudView(model: app.cloud)
        case .tools: ToolsView(model: app.tools)
        case .activity: ActivityView(metrics: app.metrics, activity: app.activity)
        }
    }
}

/// Bouton « Recommencer » (retour à l'écran d'accueil du module) dès qu'une analyse ou un résultat est affiché.
struct RestartOverlay: View {
    @EnvironmentObject var app: AppState
    let section: AppSection
    var body: some View {
        if app.fromTools == section {
            BackChip {
                switch section {
                case .clutter: app.clutter.reset()
                case .performance: app.performance.resetAll()
                case .applications: app.apps.analyzed = false; app.apps.page = .intro
                default: break
                }
                app.fromTools = nil
                app.selection = .tools
            }
        } else { chip }
    }

    @ViewBuilder private var chip: some View {
        switch section {
        case .smartCare: SmartCareRestart(model: app.smartCare)
        case .cleanup: SessionRestart(session: app.cleanup)
        case .clutter: SessionRestart(session: app.clutter)
        case .protection: MalwareRestart(model: app.malware)
        case .performance: PerformanceRestart(model: app.performance)
        case .cloud: CloudRestart(model: app.cloud)
        case .telescope: TelescopeRestart(model: app.telescope)
        case .tools: ToolsRestart(model: app.tools)
        case .applications: AppsRestart(model: app.apps)
        default: EmptyView()
        }
    }
}

/// « Retour » : revient à la page précédente (≠ « Recommencer », qui relance une analyse).
struct BackChip: View {
    let action: () -> Void
    var body: some View { RestartChip(title: "Retour", icon: "chevron.left", action: action) }
}

struct RestartChip: View {
    var title = "Recommencer"
    var icon = "arrow.counterclockwise"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(.white.opacity(0.16)))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

private struct SmartCareRestart: View {
    @ObservedObject var model: SmartCareModel
    var body: some View { if model.phase != .idle { RestartChip { model.reset() } } }
}
private struct SessionRestart: View {
    @ObservedObject var session: ScanSession
    var body: some View { if session.phase != .idle { RestartChip { session.reset() } } }
}
private struct MalwareRestart: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: MalwareModel
    var body: some View {
        if model.phase != .idle {
            RestartChip { model.reset(); app.protectionPage = .intro }
        } else if app.protectionPage != .intro {
            BackChip { app.protectionPage = .intro }
        }
    }
}
private struct PerformanceRestart: View {
    @ObservedObject var model: PerformanceModel
    var body: some View {
        if model.page != .home { BackChip { model.page = .home } }
        else if model.analyzed || model.analyzing { RestartChip { model.resetAll() } }
    }
}
private struct CloudRestart: View {
    @ObservedObject var model: CloudModel
    var body: some View {
        if model.page != .home { BackChip { model.page = .home } }
        else if model.scanned || model.loading { RestartChip { model.reset() } }
    }
}
private struct TelescopeRestart: View {
    @ObservedObject var model: TelescopeModel
    var body: some View { if model.started { RestartChip { model.reset() } } }
}
private struct ToolsRestart: View {
    @ObservedObject var model: ToolsModel
    var body: some View { if model.openTool != nil { BackChip { model.openTool = nil } } }
}
private struct AppsRestart: View {
    @ObservedObject var model: AppsModel
    var body: some View {
        if model.analyzing { EmptyView() }
        else if model.page == .home { RestartChip { model.analyzed = false; model.page = .intro } }
        else if model.page != .intro { BackChip { model.page = model.analyzed ? .home : .intro } }
    }
}

struct Sidebar: View {
    @EnvironmentObject var app: AppState
    @Namespace private var ns

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                MacSpruceLogo(size: 26)
                Text("MacSpruce").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            .padding(.leading, 22).padding(.top, 38).padding(.bottom, 22)

            ForEach(AppSection.primary) { row($0) }
            Spacer(minLength: 20)
            ForEach(AppSection.secondary) { row($0) }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 22)
    }

    private func row(_ s: AppSection) -> some View {
        let selected = app.selection == s
        return Button {
            app.selection = s
        } label: {
            HStack(spacing: 14) {
                SectionBadge(section: s, size: 28)
                    .saturation(selected ? 1 : 0.35)
                Text(s.title)
                    .font(.system(size: 15, weight: selected ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.88))
                Spacer()
                SectionBusyDot(section: s)
                if !s.isAvailable {
                    Circle().fill(.white.opacity(0.35)).frame(width: 5, height: 5).help("En développement")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.white.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.22), lineWidth: 1))
                        .matchedGeometryEffect(id: "sel", in: ns)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: app.selection)
    }
}

struct MacSpruceLogo: View {
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x6FF0DA), Color(hex: 0x5B1FC0)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Glyph.sparkle(CGRect(x: 0, y: 0, width: size * 0.62, height: size * 0.62))
                .fill(.white)
                .frame(width: size * 0.62, height: size * 0.62)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
    }
}

/// Modules prévus mais pas encore opérationnels : présentés honnêtement, bouton désactivé.
struct UpcomingModuleView: View {
    let section: AppSection
    var body: some View {
        ModuleIntroLayout(section: section, buttonTitle: "Bientôt", buttonEnabled: false, action: {}) {
            Text("Ce module est en cours de développement. Aucune action n'est disponible pour le moment.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 4)
        }
    }
}


/// Point blanc dans la barre latérale quand un module a une action en cours (analyse, nettoyage, mise à jour…).
struct SectionBusyDot: View {
    @EnvironmentObject var app: AppState
    let section: AppSection
    var body: some View {
        switch section {
        case .smartCare: SmartCareBusy(model: app.smartCare)
        case .cleanup: SessionBusy(session: app.cleanup)
        case .clutter: SessionBusy(session: app.clutter)
        case .protection: MalwareBusy(model: app.malware)
        case .performance: PerformanceBusy(model: app.performance)
        case .applications: AppsBusy(model: app.apps)
        case .telescope: TelescopeBusy(model: app.telescope)
        case .cloud: CloudBusy(model: app.cloud)
        case .tools: ToolsBusy(model: app.tools)
        case .activity: EmptyView()
        }
    }
}
private struct SmartCareBusy: View {
    @ObservedObject var model: SmartCareModel
    var body: some View {
        switch model.phase {
        case .scanning, .executing: StatusRing(fraction: model.fraction)
        case .ready: BusyDot()
        case .done: StatusCheck()
        case .idle: EmptyView()
        }
    }
}
private struct SessionBusy: View {
    @ObservedObject var session: ScanSession
    var body: some View { if session.phase == .scanning || session.phase == .cleaning { StatusRing(fraction: session.fraction) } else if session.phase == .results { BusyDot() } else if session.phase == .finished { StatusCheck() } }
}
private struct MalwareBusy: View {
    @ObservedObject var model: MalwareModel
    var body: some View { if model.phase == .scanning || model.updating { StatusRing(fraction: model.phase == .scanning ? model.fraction : nil) } else if model.phase == .done { StatusCheck() } }
}
private struct PerformanceBusy: View {
    @ObservedObject var model: PerformanceModel
    var body: some View { if model.running { StatusRing(fraction: nil) } }
}
private struct AppsBusy: View {
    @ObservedObject var model: AppsModel
    var body: some View { if model.analyzing || model.updating || model.loading { StatusRing(fraction: nil) } }
}
private struct TelescopeBusy: View {
    @ObservedObject var model: TelescopeModel
    var body: some View { if model.loading { StatusRing(fraction: nil) } }
}
private struct CloudBusy: View {
    @ObservedObject var model: CloudModel
    var body: some View { if model.loading { StatusRing(fraction: nil) } }
}
private struct ToolsBusy: View {
    @ObservedObject var model: ToolsModel
    var body: some View { if model.dupBusy || model.simBusy || model.mailBusy || model.tmBusy { StatusRing(fraction: nil) } }
}


/// Carte flottante : une analyse antivirus continue en arrière-plan quand on quitte la page Protection.
struct BackgroundScanCard: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var malware: MalwareModel
    @ObservedObject var smart: SmartCareModel

    var body: some View {
        if malware.phase == .scanning, app.selection != .protection {
            HStack(spacing: 14) {
                StatusRing(fraction: malware.fraction)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recherche de menaces…").font(.system(size: 14, weight: .semibold))
                    Text(malware.total > 0 ? "\(malware.scanned) / \(malware.total) fichiers" : "\(malware.scanned) fichier(s)")
                        .font(.system(size: 12)).opacity(0.75).monospacedDigit()
                }
                Button("Afficher") { app.selection = .protection }.buttonStyle(GlassButtonStyle())
                Button("Arrêter") { malware.cancel() }.buttonStyle(GlassButtonStyle())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Capsule().fill(.black.opacity(0.45)))
            .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
