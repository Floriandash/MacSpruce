import SwiftUI
import MacSpruceCore

/// Mesures réelles, en direct. Aucun processus n'est arrêté par MacSpruce.
struct PerformanceView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var metrics: LiveMetrics
    @ObservedObject var model: PerformanceModel
    @State private var quitTarget: NSRunningApplication?

    var body: some View {
        switch model.page {
        case .home:
            if model.analyzing {
                ScanningView(section: .performance, status: "Analyse des tâches et des éléments d'ouverture…") { model.analyzing = false }
            } else if !model.analyzed {
                ModuleIntroLayout(section: .performance, action: { model.analyze { await app.refreshSecurity() } }) {
                    Button("Moniteur en direct") { model.page = .monitor }.buttonStyle(GlassButtonStyle()).fixedSize()
                }
            } else { results }
        case .tasks: MaintenanceTasksPage(model: model, metrics: metrics)
        case .login: LoginItemsPage(model: model)
        case .items: BackgroundItemsView(model: model, back: { model.page = .home }, showTabs: true)
        case .monitor: monitor
        }
    }

    private var results: some View {
        let rec = model.recommended(pressure: metrics.memory?.pressure)
        return VStack(spacing: 18) {
            VolumetricIllustration(section: .performance, size: 190, animated: false).frame(height: 200).padding(.top, 40)
            Text("Suivez nos recommandations\nou exécutez manuellement des tâches d'optimisation des performances.")
                .font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center).foregroundStyle(.white)
            Button("Voir toutes les tâches") { model.page = .tasks }.buttonStyle(GlassButtonStyle())
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 16) {
                recoCard(title: "\(rec.count) tâche(s) d'entretien recommandée(s)",
                         text: rec.isEmpty ? "Aucune tâche recommandée pour le moment." : "Votre cocktail d'entretien est prêt : " + rec.map(\.title).joined(separator: ", ") + ".",
                         color: .orange,
                         primary: rec.isEmpty ? nil : ("Exécuter les tâches", { model.selectRecommended(pressure: metrics.memory?.pressure); model.runSelected(); model.page = .tasks }),
                         secondary: ("Examiner", { model.selectRecommended(pressure: metrics.memory?.pressure); model.page = .tasks }))
                recoCard(title: "\(model.loginItems.count) élément(s) d'ouverture",
                         text: model.loginMessage ?? "Applications lancées à l'ouverture de votre session.",
                         color: .yellow, primary: nil, secondary: ("Examiner", { model.page = .login }))
                recoCard(title: "\(app.persistence.count) élément(s) d'arrière-plan détecté(s)",
                         text: "\(app.persistence.filter { model.isManageable($0) }.count) peuvent être désactivés ici, sans ouvrir Réglages Système.",
                         color: .blue, primary: nil, secondary: ("Examiner", { model.page = .items }))
            }
            .padding(.horizontal, 28).padding(.bottom, 28)
        }
    }

    private var monitor: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 24) {
                    VolumetricIllustration(section: .performance, size: 130, animated: false)
                        .frame(width: 160, height: 160)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Performances").font(Typo.hero(46)).foregroundStyle(.white)
                        Text(AppSection.performance.subtitle).foregroundStyle(.white.opacity(0.75))
                    }
                }

                AccessBanner(access: app.access)

                HStack(alignment: .top, spacing: 16) {
                    let rec = model.recommended(pressure: metrics.memory?.pressure)
                    recoCard(title: "\(rec.count) tâche(s) d'entretien recommandée(s)",
                             text: rec.map(\.title).joined(separator: ", "),
                             color: Color(hex: 0xFFB547),
                             primary: ("Exécuter les tâches", {
                                 model.selectRecommended(pressure: metrics.memory?.pressure); model.runSelected(); model.page = .tasks }),
                             secondary: ("Examiner", {
                                 model.selectRecommended(pressure: metrics.memory?.pressure); model.page = .tasks }))
                    recoCard(title: "\(app.persistence.count) élément(s) d'arrière-plan détecté(s)",
                             text: "\(app.persistence.filter { model.isManageable($0) }.count) peuvent être désactivés ici, sans ouvrir Réglages Système.",
                             color: Color(hex: 0x56C2FF), primary: nil,
                             secondary: ("Examiner", { model.page = .items }))
                }
                Button("Voir toutes les tâches") { model.page = .tasks }.buttonStyle(GlassButtonStyle())

                HStack(spacing: 16) {
                    gaugeCard("Processeur", value: metrics.cpu, detail: "Charge globale", color: Color(hex: 0xFFB547))
                    gaugeCard("Mémoire", value: metrics.memory?.pressure ?? 0,
                              detail: metrics.memory.map { "\(Fmt.bytes($0.used)) sur \(Fmt.bytes($0.total))" } ?? "—",
                              color: Color(hex: 0x56C2FF))
                    networkCard
                    batteryCard
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Activité du processeur (2 dernières minutes)").foregroundStyle(.white.opacity(0.75))
                        Sparkline(values: metrics.cpuHistory).stroke(Color(hex: 0xFFB547), lineWidth: 2)
                            .frame(height: 70)
                    }
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Processus les plus actifs").font(Typo.sectionTitle).foregroundStyle(.white)
                        Text("Vous pouvez quitter une application ouverte. Les processus système et d'arrière-plan ne sont pas proposés.")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        if metrics.processes.isEmpty {
                            ProgressView().controlSize(.small).padding(.vertical, 8)
                        }
                        ForEach(metrics.processes) { p in
                            HStack {
                                Text(p.name).foregroundStyle(.white).lineLimit(1)
                                Spacer()
                                Text(Fmt.percent(p.cpuFraction)).frame(width: 70, alignment: .trailing)
                                Text(Fmt.bytes(p.residentBytes)).frame(width: 90, alignment: .trailing)
                                if let r = QuitableApp.find(pid: p.pid) {
                                    Button("Quitter") { quitTarget = r }.buttonStyle(GlassButtonStyle())
                                } else { Color.clear.frame(width: 70, height: 1) }
                            }
                            .font(.system(size: 13)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }

            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
        .alert("Quitter « \(quitTarget?.localizedName ?? "") » ?", isPresented: Binding(get: { quitTarget != nil }, set: { if !$0 { quitTarget = nil } })) {
            Button("Annuler", role: .cancel) { quitTarget = nil }
            Button("Quitter") { quitTarget?.terminate(); quitTarget = nil }
            Button("Forcer à quitter", role: .destructive) { quitTarget?.forceTerminate(); quitTarget = nil }
        } message: { Text("« Quitter » demande à l'application de se fermer proprement. « Forcer » l'arrête tout de suite : les modifications non enregistrées seraient perdues.") }
        .onAppear { metrics.wantsProcesses = true; metrics.refresh() }
        .onDisappear { metrics.wantsProcesses = false }
    }

    private func recoCard(title: String, text: String, color: Color,
                          primary: (String, () -> Void)?, secondary: (String, () -> Void)) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(Typo.sectionTitle).foregroundStyle(.white)
                Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(3)
                HStack {
                    Button(secondary.0, action: secondary.1).buttonStyle(GlassButtonStyle())
                    if let primary { Button(primary.0, action: primary.1).buttonStyle(GlassButtonStyle(prominent: true)) }
                }
            }
        }
    }

    private func gaugeCard(_ title: String, value: Double, detail: String, color: Color) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).foregroundStyle(.white.opacity(0.75))
                ZStack {
                    RingGauge(value: value, color: color, lineWidth: 12)
                    Text(Fmt.percent(value)).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        .monospacedDigit()
                }
                .frame(width: 100, height: 100).frame(maxWidth: .infinity)
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
        }
    }

    private var networkCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Réseau").foregroundStyle(.white.opacity(0.75))
                Label(rate(metrics.downRate), systemImage: "arrow.down").font(.system(size: 20, weight: .semibold, design: .rounded))
                Label(rate(metrics.upRate), systemImage: "arrow.up").font(.system(size: 20, weight: .semibold, design: .rounded))
                Text("Toutes interfaces").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white).monospacedDigit()
        }
    }

    private var batteryCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Batterie").foregroundStyle(.white.opacity(0.75))
                if let b = metrics.battery {
                    Text("\(b.percent) %").font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    BarGauge(value: Double(b.percent) / 100)
                    Text(b.isCharging ? "En charge" : b.isPluggedIn ? "Sur secteur" :
                            b.timeRemainingMinutes.map { "Environ \($0 / 60) h \($0 % 60) min restantes" } ?? "Sur batterie")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                } else {
                    Text("Aucune batterie détectée").foregroundStyle(.white.opacity(0.8))
                }
            }
        }
    }

    private func rate(_ bps: Double) -> String { Fmt.bytes(Int64(max(0, bps))) + "/s" }
}

struct Sparkline: Shape {
    let values: [Double]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard values.count > 1 else { return p }
        let step = rect.width / CGFloat(max(1, 59))
        let start = rect.maxX - step * CGFloat(values.count - 1)
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: start + CGFloat(i) * step, y: rect.maxY - rect.height * CGFloat(min(1, max(0, v))))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

// MARK: - Tâches d'entretien

struct MaintenanceTasksPage: View {
    enum Filter: String, CaseIterable { case all = "Toutes", recommended = "Recommandées", admin = "Administrateur" }
    @EnvironmentObject var app: AppState
    @ObservedObject var model: PerformanceModel
    @ObservedObject var metrics: LiveMetrics
    @State private var search = ""
    @State private var filter = Filter.all

    private var rec: Set<String> { Set(model.recommended(pressure: metrics.memory?.pressure).map(\.id)) }
    private var shown: [MaintenanceTask] {
        MaintenanceTask.catalog.filter { t in
            switch filter { case .all: true; case .recommended: rec.contains(t.id); case .admin: t.requiresAdmin }
        }.filter {
            let q = search.lowercased()
            return q.isEmpty || $0.title.lowercased().contains(q) || $0.detail.lowercased().contains(q)
        }
    }

    var body: some View {
        ManagerScaffold(
            title: "Tâches d'entretien",
            subtitle: "Celles qui demandent des droits administrateur affichent la fenêtre d'authentification de macOS.",
            search: $search, palette: AppSection.performance.palette,
            summary: "\(model.selectedTasks.count) tâche(s) sélectionnée(s)",
            actionTitle: model.running ? "…" : "Exécuter",
            actionEnabled: !model.selectedTasks.isEmpty && !model.running,
            action: { model.runSelected() },
            menus: {
                Menu("Sélectionner") {
                    Button("Recommandées") { model.selectRecommended(pressure: metrics.memory?.pressure) }
                    Button("Toutes") { model.selectedTasks = Set(MaintenanceTask.catalog.map(\.id)) }
                    Button("Aucune") { model.selectedTasks = [] }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
            },
            side: {
                PerformanceTabs(model: model, current: .tasks)
                ForEach(Filter.allCases, id: \.self) { f in
                    ManagerSideRow(title: f.rawValue, detail: "", selected: filter == f) { filter = f }
                }
            },
            content: {
                AdaptiveScroll {
                    GlassCard(padding: 0) {
                        LazyVStack(spacing: 0) {
                            if shown.isEmpty { Text("Aucune tâche.").foregroundStyle(.white.opacity(0.8)).padding(16) }
                            ForEach(shown) { t in
                                HStack(alignment: .top, spacing: 12) {
                                    Toggle("", isOn: Binding(get: { model.selectedTasks.contains(t.id) },
                                                             set: { if $0 { model.selectedTasks.insert(t.id) } else { model.selectedTasks.remove(t.id) } }))
                                        .labelsHidden().toggleStyle(.checkbox)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 8) {
                                            Text(t.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                            if rec.contains(t.id) { tag("Recommandé", .green) }
                                            if t.requiresAdmin { tag("Administrateur", .orange) }
                                        }
                                        Text(t.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                                        if let o = model.outcomes[t.id] {
                                            Label(o.message, systemImage: o.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                                .font(.system(size: 12, weight: .medium)).foregroundStyle(o.success ? .green : .red)
                                        }
                                    }
                                    Spacer()
                                    TaskInfoButton(task: t)
                                }
                                .padding(14)
                                Divider().overlay(.white.opacity(0.08))
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
    }

    private func tag(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(c.opacity(0.25))).foregroundStyle(c)
    }
}

// MARK: - Éléments d'arrière-plan

struct BackgroundItemsView: View {
    enum Filter: String, CaseIterable { case all = "Tous", manageable = "Modifiables", broken = "Programme absent", protected = "Protégés par Apple" }
    @EnvironmentObject var app: AppState
    @ObservedObject var model: PerformanceModel
    var back: () -> Void
    var showTabs = false
    @State private var confirm = false
    @State private var search = ""
    @State private var filter = Filter.all

    private var manageable: [PersistenceItem] { app.persistence.filter { model.isManageable($0) } }
    private func count(_ f: Filter) -> Int { apply(f, to: app.persistence).count }
    private func apply(_ f: Filter, to list: [PersistenceItem]) -> [PersistenceItem] {
        list.filter { i in
            switch f {
            case .all: true
            case .manageable: model.isManageable(i)
            case .broken: i.program != nil && !i.programExists
            case .protected: !model.isManageable(i)
            }
        }
    }
    private var shown: [PersistenceItem] {
        let q = search.lowercased()
        return apply(filter, to: app.persistence).filter { q.isEmpty || $0.label.lowercased().contains(q) || ($0.program ?? "").lowercased().contains(q) }
    }

    var body: some View {
        ManagerScaffold(
            title: "Éléments d'arrière-plan",
            subtitle: model.itemMessage ?? (app.brokenLaunchItems.isEmpty
                ? "Désactiver un élément l'arrête et place son fichier dans la Corbeille : il reste restaurable."
                : "\(app.brokenLaunchItems.count) élément(s) pointent vers un programme absent (résidu probable)."),
            search: $search, palette: AppSection.performance.palette,
            summary: "\(model.selectedItems.count) sélectionné(s) sur \(manageable.count) modifiable(s)",
            actionTitle: "Désactiver", actionEnabled: !model.selectedItems.isEmpty,
            action: { confirm = true },
            menus: {
                Menu("Sélectionner") {
                    Button("Aucun") { model.selectedItems = [] }
                    Button("Tous les éléments modifiables") { model.selectedItems = Set(manageable.map(\.id)) }
                    Button("Programme absent") {
                        model.selectedItems = Set(manageable.filter { $0.program != nil && !$0.programExists }.map(\.id))
                    }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
            },
            side: {
                if showTabs { PerformanceTabs(model: model, current: .items) }
                ForEach(Filter.allCases, id: \.self) { f in
                    ManagerSideRow(title: f.rawValue, detail: "\(count(f))", selected: filter == f) { filter = f }
                }
            },
            content: {
                AdaptiveScroll {
                    VStack(alignment: .leading, spacing: 14) {
                        GlassCard(padding: 0) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if shown.isEmpty { Text("Tout est en ordre : aucun élément.").foregroundStyle(.white).padding(16) }
                                ForEach(shown) { item in itemRow(item) }
                            }
                        }
                        if !model.disabled.isEmpty {
                            Text("Désactivés pendant cette session").font(Typo.sectionTitle).foregroundStyle(.white)
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(model.disabled, id: \.originalPath) { r in
                                        HStack {
                                            Text((r.originalPath as NSString).lastPathComponent).foregroundStyle(.white)
                                            Spacer()
                                            Button("Restaurer") { model.restore(r) { await app.refreshSecurity() } }.buttonStyle(GlassButtonStyle())
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
        .task { await app.refreshSecurity() }
        .alert("Désactiver \(model.selectedItems.count) élément(s) ?", isPresented: $confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Désactiver") { model.disableSelected(from: app.persistence) { await app.refreshSecurity() } }
        } message: {
            Text("Les éléments sont arrêtés puis mis de côté (Corbeille, ou sauvegarde pour les éléments système, avec autorisation administrateur). Vous pouvez les restaurer.")
        }
    }

    private func itemRow(_ item: PersistenceItem) -> some View {
        let can = model.isManageable(item)
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Toggle("", isOn: Binding(get: { model.selectedItems.contains(item.id) },
                                         set: { if $0 { model.selectedItems.insert(item.id) } else { model.selectedItems.remove(item.id) } }))
                    .labelsHidden().toggleStyle(.checkbox).disabled(!can)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Text(item.program ?? "Programme non indiqué").font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                    Text(!can ? item.scope + " · protégé par Apple" : model.requiresAdmin(item) ? item.scope + " · autorisation administrateur requise" : item.scope)
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                if item.program != nil && !item.programExists {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                }
                ExplainButton(label: item.label, program: item.program, scope: item.scope)
                Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                    .buttonStyle(GlassButtonStyle())
            }
            .padding(14)
            Divider().overlay(.white.opacity(0.08))
        }
    }
}


// MARK: - Onglets du gestionnaire Performances

struct PerformanceTabs: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: PerformanceModel
    let current: PerformanceModel.Page
    var body: some View {
        ManagerSideRow(title: "Tâches d'entretien", detail: "\(MaintenanceTask.catalog.count)", selected: current == .tasks) { model.page = .tasks }
        ManagerSideRow(title: "Éléments d'ouverture", detail: "\(model.loginItems.count)", selected: current == .login) { model.page = .login }
        ManagerSideRow(title: "Éléments d'arrière-plan", detail: "\(app.persistence.count)", selected: current == .items) { model.page = .items }
        Divider().overlay(.white.opacity(0.15)).padding(.vertical, 6)
    }
}

// MARK: - Éléments d'ouverture

struct LoginItemsPage: View {
    @ObservedObject var model: PerformanceModel
    @State private var search = ""

    private var shown: [LoginItem] {
        let q = search.lowercased()
        return model.loginItems.filter { q.isEmpty || $0.name.lowercased().contains(q) }
    }

    var body: some View {
        ManagerScaffold(
            title: "Éléments d'ouverture",
            subtitle: model.loginMessage ?? "Applications lancées automatiquement à l'ouverture de votre session. Les retirer accélère le démarrage ; vous pouvez les rétablir.",
            search: $search, palette: AppSection.performance.palette,
            summary: "\(model.loginSelection.count) sélectionné(s) sur \(model.loginItems.count)",
            actionTitle: "Retirer", actionEnabled: !model.loginSelection.isEmpty,
            action: { model.removeLoginSelected() },
            menus: {
                Menu("Sélectionner") {
                    Button("Tous") { model.loginSelection = Set(model.loginItems.map(\.id)) }
                    Button("Aucun") { model.loginSelection = [] }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
            },
            side: { PerformanceTabs(model: model, current: .login) },
            content: {
                AdaptiveScroll {
                    VStack(alignment: .leading, spacing: 14) {
                        GlassCard(padding: 0) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if shown.isEmpty { Text("Tout est en ordre : aucun élément d'ouverture.").foregroundStyle(.white).padding(16) }
                                ForEach(shown) { i in
                                    HStack(spacing: 12) {
                                        Toggle("", isOn: Binding(get: { model.loginSelection.contains(i.id) },
                                                                 set: { if $0 { model.loginSelection.insert(i.id) } else { model.loginSelection.remove(i.id) } }))
                                            .labelsHidden().toggleStyle(.checkbox)
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: i.path)).resizable().frame(width: 28, height: 28)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(i.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                            Text(i.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                                        }
                                        Spacer()
                                        Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.path)]) }.buttonStyle(GlassButtonStyle())
                                    }
                                    .padding(14)
                                    Divider().overlay(.white.opacity(0.08))
                                }
                            }
                        }
                        if !model.loginRemoved.isEmpty {
                            Text("Retirés pendant cette session").font(Typo.sectionTitle).foregroundStyle(.white)
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(model.loginRemoved) { r in
                                        HStack {
                                            Text(r.name).foregroundStyle(.white)
                                            Spacer()
                                            Button("Rétablir") { model.restoreLogin(r) }.buttonStyle(GlassButtonStyle())
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
    }
}


/// Bouton « i » : explication détaillée d'une tâche d'entretien.
struct TaskInfoButton: View {
    let task: MaintenanceTask
    @State private var shown = false
    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 16)).foregroundStyle(.white.opacity(0.85))
        }
        .buttonStyle(.plain).help("Plus d'informations")
        .popover(isPresented: $shown) {
            VStack(alignment: .leading, spacing: 8) {
                Text(task.title).font(.headline)
                Text(task.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                if task.requiresAdmin {
                    Label("Demande l'autorisation d'un administrateur (fenêtre macOS).", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(14).frame(width: 320)
        }
    }
}
