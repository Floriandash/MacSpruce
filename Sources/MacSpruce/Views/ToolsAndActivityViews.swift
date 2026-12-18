import SwiftUI
import MacSpruceCore

struct ToolsView: View {
    @EnvironmentObject var app: AppState
    /// Observé directement : sans cela, l'ouverture d'un outil ne redessinait pas la page.
    @ObservedObject var model: ToolsModel
    @State private var query = ""

    enum Action {
        case section(AppSection)
        case apps(AppsModel.Page)
        case page(String)
        case performance(PerformanceModel.Page)
        case clutter(String)
    }
    struct Tool: Identifiable {
        let id: String
        let section: AppSection
        let title: String
        let detail: String
        let action: Action
    }
    private var openTool: String? { get { app.tools.openTool } nonmutating set { app.tools.openTool = newValue } }

    let tools: [Tool] = [
        .init(id: "large", section: .clutter, title: "Fichiers volumineux", detail: "Retrouvez les fichiers les plus lourds d'un dossier.", action: .clutter("large")),
        .init(id: "dl", section: .clutter, title: "Anciens téléchargements", detail: "Passez en revue les anciens téléchargements.", action: .clutter("oldDownloads")),
        .init(id: "dupes", section: .clutter, title: "Détecteur de doublons", detail: "Fichiers identiques, dans le dossier de votre choix.", action: .page("dupes")),
        .init(id: "similar", section: .clutter, title: "Images similaires", detail: "Gardez la meilleure photo d'une série.", action: .page("similar")),
        .init(id: "mail", section: .cleanup, title: "Pièces jointes Mail", detail: "Pièces jointes téléchargées localement par Mail.", action: .page("mail")),
        .init(id: "privacy", section: .protection, title: "Confidentialité", detail: "Historiques, cookies et documents récents.", action: .page("privacy")),
        .init(id: "launch", section: .protection, title: "Éléments d'arrière-plan", detail: "Inventaire des LaunchAgents et LaunchDaemons.", action: .performance(.items)),
        .init(id: "perf", section: .performance, title: "Moniteur", detail: "Processeur, mémoire, réseau et batterie en direct.", action: .performance(.monitor)),
        .init(id: "uninstall", section: .applications, title: "Désinstallateur", detail: "Supprimez une application et ses fichiers associés.", action: .apps(.manage)),
        .init(id: "leftovers", section: .applications, title: "Résidus d'applications", detail: "Fichiers laissés par des applications supprimées.", action: .apps(.residues)),
        .init(id: "universal", section: .applications, title: "Binaires universels", detail: "Retirez la partie Intel inutile des applications sur puce Apple.", action: .page("universal")),
        .init(id: "dev", section: .cleanup, title: "Docker et simulateurs", detail: "Cache Docker et simulateurs Xcode inutilisables.", action: .page("dev")),
        .init(id: "tm", section: .telescope, title: "Instantanés Time Machine", detail: "Instantanés locaux (sauvegardes conservées).", action: .page("tm"))
    ]

    /// Pictogramme et dégradé propres à chaque outil.
    static let look: [String: (String, UInt32, UInt32)] = [
        "large": ("externaldrive.fill", 0x4DA3FF, 0x6A4DFF), "dl": ("arrow.down.circle.fill", 0x56C2FF, 0x2F6BFF),
        "dupes": ("doc.on.doc.fill", 0xB28BFF, 0x6A4DFF), "similar": ("photo.on.rectangle.angled", 0xFFB454, 0xFF5F6D),
        "mail": ("envelope.fill", 0x56C2FF, 0x2F6BFF), "privacy": ("hand.raised.slash.fill", 0xFF5FA2, 0x8A4DFF),
        "launch": ("bolt.horizontal.fill", 0xFF8A4D, 0xE5484D), "perf": ("gauge.with.dots.needle.67percent", 0x3DDC97, 0x1AA6B7),
        "uninstall": ("trash.fill", 0xFF6B5E, 0xC2379B), "leftovers": ("tray.full.fill", 0xF2D24B, 0xFF8A4D),
        "universal": ("cpu.fill", 0xFF8A4D, 0xE5484D), "dev": ("shippingbox.fill", 0x4DA3FF, 0x6A4DFF),
        "tm": ("clock.arrow.circlepath", 0x3DDC97, 0x1AA6B7)
    ]

    var filtered: [Tool] {
        query.isEmpty ? tools : tools.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        switch openTool {
        case "dupes": DuplicatesPage(m: app.tools) { openTool = nil }
        case "similar": SimilarImagesPage(m: app.tools) { openTool = nil }
        case "privacy": PrivacyPage(m: app.tools) { openTool = nil }
        case "mail": MailAttachmentsPage(m: app.tools) { openTool = nil }
        case "universal": UniversalBinaryPage(m: app.tools) { openTool = nil }
        case "dev": DevToolsPage(m: app.tools) { openTool = nil }
        case "tm": SnapshotsPage(m: app.tools) { openTool = nil }
        default: grid
        }
    }

    private func run(_ a: Action) {
        switch a {
        case .section(let s): app.selection = s
        case .apps(let p): app.fromTools = .applications; app.selection = .applications; app.apps.open(p)
        case .page(let id): openTool = id
        case .performance(let p): app.fromTools = .performance; app.selection = .performance; app.performance.page = p
        case .clutter(let mode):
            UserDefaults.standard.set(mode, forKey: "clutter.mode")
            app.clutter.reset()
            app.fromTools = .clutter
            app.selection = .clutter
        }
    }

    private var grid: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Mes outils").font(Typo.hero(50)).foregroundStyle(.white)
                        Text(AppSection.tools.subtitle).foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    TextField("Rechercher…", text: $query)
                        .textFieldStyle(.plain)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.12)))
                        .foregroundStyle(.white)
                        .frame(width: 260)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                    ForEach(filtered) { t in
                        GlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                let look = Self.look[t.id] ?? ("wrench.and.screwdriver.fill", 0x9B7BFF, 0x6A4DFF)
                                Image(systemName: look.0).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 56, height: 56)
                                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(LinearGradient(colors: [Color(hex: look.1), Color(hex: look.2)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                                    .shadow(color: Color(hex: look.1).opacity(0.4), radius: 10, y: 4)
                                Text(t.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                                Text(t.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72))
                                    .frame(height: 36, alignment: .top)
                                HStack {
                                    Spacer()
                                    Button("Ouvrir") { run(t.action) }.buttonStyle(GlassButtonStyle(prominent: true))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
    }
}

struct ActivityView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var metrics: LiveMetrics
    @ObservedObject var activity: ActivityModel
    @State private var showFactors = false
    @State private var showAllReco = false
    @State private var showHistory = false

    private let levels: [(label: String, color: Color)] = [
        ("Excellent", Color(hex: 0x6FF0DA)), ("Satisfaisant", Color(hex: 0x56E39F)),
        ("À surveiller", Color(hex: 0xF2D24B)), ("Critique", Color(hex: 0xFF6B5E))
    ]

    private var protectionEntry: ActivityEntry? { activity.entries.first { $0.kind == .scan && $0.module == "Protection" && !$0.summary.hasPrefix("Surveillance") } }
    private var cloudEntry: ActivityEntry? { activity.entries.first { $0.kind == .scan && $0.module == "Nettoyage cloud" } }

    var body: some View {
        let health = app.health
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Mon activité").font(Typo.hero(50)).foregroundStyle(.white)
                    Spacer()
                    if let first = activity.entries.last {
                        Text("Depuis le \(Fmt.date(first.date))").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 16) {
                        healthCard(health)
                        recommendations(health)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 16) {
                        HStack(spacing: 16) { storageCard; protectionCard }
                        HStack(spacing: 16) { cloudCard; historyCard }
                    }
                    .frame(width: 520)
                }
                Text("Le journal est stocké uniquement sur ce Mac (\(app.activity.store.fileURL.path)).")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
        .task { await activity.reload() }
        .sheet(isPresented: $showHistory) { historySheet }
    }

    // MARK: Santé

    private func color(for label: String) -> Color { levels.first { $0.label == label }?.color ?? .white }

    private func healthCard(_ h: HealthReport) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Santé du Mac :").foregroundStyle(.white.opacity(0.75))
                HStack(spacing: 8) {
                    Text(h.label).font(.system(size: 32, weight: .semibold, design: .rounded)).foregroundStyle(color(for: h.label))
                    Button { showFactors.toggle() } label: { Image(systemName: "info.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
                        .popover(isPresented: $showFactors, arrowEdge: .bottom) { factorsPopover(h) }
                }
                Text(SystemMetrics.modelName).foregroundStyle(.white.opacity(0.75))
                if h.factors.isEmpty {
                    Label("Aucun point d'attention détecté", systemImage: "checkmark.seal")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).padding(.top, 4)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(h.factors.prefix(3), id: \.self) { f in
                            Label(f.label, systemImage: "exclamationmark.triangle")
                                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                        }
                    }.padding(.top, 4)
                }
                Spacer(minLength: 14)
                if let d = metrics.disk {
                    HStack {
                        Text(d.volumeName).fontWeight(.semibold)
                        Spacer()
                        Text("\(Fmt.bytes(d.used)) utilisé(s) sur \(Fmt.bytes(d.total))").monospacedDigit()
                    }
                    .foregroundStyle(.white).font(.system(size: 14))
                    BarGauge(value: d.usedFraction, colors: [Color(hex: 0x9B7BFF), Color(hex: 0x56C2FF)])
                }
            }
            .frame(minHeight: 200)
        }
    }

    private func factorsPopover(_ h: HealthReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Score de santé du Mac").font(.headline)
            Text("Nous évaluons la santé de votre Mac à partir de l'espace disque, de la mémoire, des fichiers inutiles détectés à la dernière analyse, de Gatekeeper et SIP, et des éléments de lancement cassés. Rien n'est envoyé hors du Mac.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 9) {
                ForEach(levels, id: \.label) { l in
                    HStack(spacing: 10) {
                        Circle().fill(l.color).frame(width: l.label == h.label ? 14 : 8, height: l.label == h.label ? 14 : 8)
                        Text(l.label).font(.system(size: l.label == h.label ? 14 : 13, weight: l.label == h.label ? .semibold : .regular))
                            .foregroundStyle(l.label == h.label ? l.color : .secondary)
                        Spacer()
                        Text(range(l.label)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            Text("Score : \(h.score)/100").font(.callout.weight(.semibold))
            if h.factors.isEmpty { Text("Aucun point d'attention.").font(.callout) }
            ForEach(h.factors, id: \.self) { f in Text("−\(f.penalty) · \(f.label)").font(.callout) }
            Text("Les fichiers inutiles ne comptent qu'après une analyse du Nettoyage.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(16).frame(width: 360)
    }

    private func range(_ label: String) -> String {
        switch label {
        case "Excellent": return "85–100"
        case "Satisfaisant": return "70–84"
        case "À surveiller": return "50–69"
        default: return "0–49"
        }
    }

    // MARK: Recommandations (calculées à partir de mesures réelles)

    private struct Reco: Identifiable {
        let id: String, icon: String, color: Color, title: String, text: String, button: String, target: AppSection
    }

    private func recos(_ h: HealthReport) -> [Reco] {
        var r: [Reco] = []
        if protectionEntry == nil {
            r.append(.init(id: "prot", icon: "hand.raised.fill", color: Color(hex: 0xFF5FA2), title: "Analysez votre Mac contre les menaces",
                           text: "Aucune analyse de protection n'a encore été réalisée sur ce Mac.", button: "Ouvrir Protection", target: .protection))
        }
        if app.cleanup.lastScanDate == nil {
            r.append(.init(id: "clean", icon: "sparkles", color: Color(hex: 0x56C2FF), title: "Cherchez des fichiers inutiles",
                           text: "Aucune analyse du Nettoyage n'a été faite pour l'instant.", button: "Ouvrir Nettoyage", target: .cleanup))
        }
        if let d = metrics.disk, 1 - d.usedFraction < 0.2 {
            r.append(.init(id: "disk", icon: "internaldrive", color: Color(hex: 0xF2D24B), title: "Libérez de l'espace disque",
                           text: "Il reste \(Fmt.bytes(d.available)) libres sur \(d.volumeName).", button: "Ouvrir Télescope", target: .telescope))
        }
        let days = Int(SystemMetrics.uptime / 86_400)
        if days >= 14 {
            r.append(.init(id: "reboot", icon: "power", color: Color(hex: 0x9B7BFF), title: "Redémarrez votre Mac de temps en temps",
                           text: "Votre Mac n'a pas redémarré depuis \(days) jours. Un redémarrage libère la mémoire et applique les mises à jour.", button: "Ouvrir Performances", target: .performance))
        }
        if cloudEntry == nil {
            r.append(.init(id: "cloud", icon: "cloud.fill", color: Color(hex: 0x4DA3FF), title: "Allégez votre iCloud Drive",
                           text: "Voyez quels fichiers iCloud occupent de la place sur ce Mac.", button: "Ouvrir Nettoyage cloud", target: .cloud))
        }
        if !app.brokenLaunchItems.isEmpty {
            r.append(.init(id: "login", icon: "bolt.slash", color: Color(hex: 0xFF8A4D), title: "Éléments de lancement cassés",
                           text: "\(app.brokenLaunchItems.count) élément(s) pointent vers un programme absent.", button: "Ouvrir Performances", target: .performance))
        }
        return r
    }

    @ViewBuilder private func recommendations(_ h: HealthReport) -> some View {
        let all = recos(h)
        HStack {
            Text(all.isEmpty ? "Aucune recommandation" : "\(all.count) recommandation(s)").foregroundStyle(.white.opacity(0.8))
            Spacer()
            if all.count > 1 {
                Button(showAllReco ? "Tout masquer" : "Tout afficher") { withAnimation { showAllReco.toggle() } }
                    .buttonStyle(.plain).foregroundStyle(.white).fontWeight(.semibold)
            }
        }
        .font(.system(size: 14)).padding(.top, 6)
        if all.isEmpty {
            GlassCard { Label("Tout est en ordre d'après les mesures actuelles.", systemImage: "checkmark.circle").foregroundStyle(.white.opacity(0.85)) }
        }
        ForEach(showAllReco ? all : Array(all.prefix(1))) { r in
            GlassCard {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: r.icon).font(.system(size: 22)).foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(r.color.gradient))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        Text(r.text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                        Button(r.button) { app.selection = r.target }.buttonStyle(GlassButtonStyle(prominent: true)).padding(.top, 4)
                    }
                }
            }
        }
    }

    // MARK: Cartes de droite (grand pictogramme, titre, valeur, action)

    private func tile(_ symbol: String, _ colors: [Color], _ title: String, _ value: String, _ detail: String,
                      _ button: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol).font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 66, height: 66)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .shadow(color: colors[0].opacity(0.45), radius: 14, y: 6)
                Text(title).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).padding(.top, 6)
                Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button(button, action: action).buttonStyle(GlassButtonStyle(prominent: prominent))
            }
            .frame(maxWidth: .infinity, minHeight: 270, alignment: .topLeading)
        }
    }

    private func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "fr_FR"); f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }

    private var storageCard: some View {
        let cleans = activity.entries.filter { $0.kind == .clean }.count
        let scans = activity.entries.filter { $0.kind == .scan }.count
        return tile("internaldrive.fill", [Color(hex: 0x3DDC97), Color(hex: 0x1AA6B7)], "Stockage local nettoyé",
                    Fmt.bytes(activity.totalCleaned),
                    "\(cleans) nettoyage(s) · \(scans) analyse(s). Restaurations déduites.",
                    "Voir l'historique") { showHistory = true }
    }

    private var protectionCard: some View {
        if let e = protectionEntry {
            let n = app.malware.history.count
            return tile("hand.raised.fill", [Color(hex: 0xFF5FA2), Color(hex: 0xC2379B)], "Protection · dernière analyse",
                        e.summary, "Réalisée \(relative(e.date))" + (n > 0 ? " · \(n) détection(s) enregistrée(s)" : ""),
                        "Ouvrir Protection") { app.selection = .protection }
        }
        return tile("hand.raised.fill", [Color(hex: 0xFF5FA2), Color(hex: 0xC2379B)], "Protection",
                    "Pas encore d'analyse", "Lancez une première analyse pour vérifier votre Mac.",
                    "Lancer une analyse", prominent: true) { app.selection = .protection }
    }

    private var cloudCard: some View {
        if let e = cloudEntry {
            return tile("cloud.fill", [Color(hex: 0x56C2FF), Color(hex: 0x2F6BFF)], "Nettoyage cloud · dernière analyse",
                        e.summary, (e.bytes > 0 ? "\(Fmt.bytes(e.bytes)) retirables de ce Mac · " : "") + "Réalisée \(relative(e.date))",
                        "Ouvrir Nettoyage cloud") { app.selection = .cloud }
        }
        return tile("cloud.fill", [Color(hex: 0x56C2FF), Color(hex: 0x2F6BFF)], "Nettoyage cloud",
                    "Pas encore d'analyse", "Voyez ce qu'iCloud Drive occupe sur ce Mac.",
                    "Lancer une analyse", prominent: true) { app.selection = .cloud }
    }

    private var historyCard: some View {
        let last = activity.entries.first
        return tile("clock.arrow.circlepath", [Color(hex: 0xB28BFF), Color(hex: 0x6A4DFF)], "Historique",
                    "\(activity.entries.count) opération(s)",
                    last.map { "Dernière : \($0.module), \(relative($0.date))" } ?? "Aucune opération pour le moment.",
                    "Consulter l'historique") { showHistory = true }
    }

    // MARK: Historique (feuille)

    private var historySheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Historique").font(.title2.bold())
                Spacer()
                Button("Fermer") { showHistory = false }.keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if activity.entries.isEmpty {
                        Text("Aucune opération pour le moment.").foregroundStyle(.secondary).padding(20)
                    }
                    ForEach(activity.entries.prefix(200)) { e in
                        HStack(spacing: 12) {
                            Image(systemName: e.kind == .clean ? "trash" : e.kind == .restore ? "arrow.uturn.backward" : "magnifyingglass")
                                .frame(width: 22).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(e.module) — \(e.summary)").font(.system(size: 13, weight: .medium))
                                Text(Fmt.date(e.date)).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Fmt.bytes(e.bytes)).monospacedDigit().font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 9)
                        Divider()
                    }
                }
            }
        }
        .frame(width: 640, height: 520)
    }
}
