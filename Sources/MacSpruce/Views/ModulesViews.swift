import SwiftUI
import MacSpruceCore

private struct PageHeader: View {
    let section: AppSection
    let subtitle: String
    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            VolumetricIllustration(section: section, size: 100, animated: false).frame(width: 130, height: 130)
            VStack(alignment: .leading, spacing: 6) {
                Text(section.title).font(Typo.hero(42)).foregroundStyle(.white)
                Text(subtitle).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }
}

private func check(_ isOn: Binding<Bool>) -> some View { Toggle("", isOn: isOn).labelsHidden().toggleStyle(.checkbox) }
private func setBinding(_ set: Binding<Set<String>>, _ id: String) -> Binding<Bool> {
    Binding(get: { set.wrappedValue.contains(id) }, set: { if $0 { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) } })
}
private func icon(_ url: URL) -> some View { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32) }

// MARK: - Applications

struct AppsView: View {
    @ObservedObject var model: AppsModel
    @State private var cleanSearch = ""

    var body: some View {
        Group {
            switch model.page {
            case .intro: intro
            case .home: home
            case .updates: updatesPage
            case .unused: unusedPage
            case .residues: cleanPage(.residues, title: "Restes d'applications désinstallées",
                                      note: "Données laissées dans la Bibliothèque par des applications qui ne sont plus installées. Les caches, préférences et données non essentielles sont supprimés après confirmation ; le reste va dans la Corbeille. Les données d'applications à bac à sable (Containers) peuvent contenir vos documents : vérifiez-les avant de cocher.")
            case .installers: cleanPage(.installers, title: "Programmes d'installation",
                                        note: "Fichiers .dmg, .pkg et .iso trouvés dans Téléchargements et sur le Bureau. Vous les avez probablement déjà utilisés. Ils vont dans la Corbeille (restaurables).")
            case .manage: managePage
            }
        }
        .alert("Désinstaller \(model.selected?.name ?? "") ?", isPresented: $model.confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Désinstaller") { model.uninstall() }
        } message: {
            Text(ScanSession.disposalText(model.chosen))
        }
    }

    // MARK: Introduction et analyse

    private var intro: some View {
        ModuleIntroLayout(section: .applications, buttonTitle: model.analyzing ? "Analyse…" : "Analyser", buttonEnabled: !model.analyzing,
                          action: { model.analyze() }) {
            if model.analyzing {
                HStack { ProgressView().controlSize(.small); Text("Analyse des applications, des mises à jour et des restes…").foregroundStyle(.white.opacity(0.8)) }
            }
        }
    }

    // MARK: Accueil des résultats

    private var home: some View {
        AdaptiveScroll {
            VStack(spacing: 24) {
                Text("Nous avons trouvé \(model.apps.count) applications sur votre Mac.")
                    .font(Typo.hero(30)).foregroundStyle(.white).multilineTextAlignment(.center)
                HStack {
                    Button("Gérer mes applications") { model.page = .manage; if model.apps.isEmpty { model.reloadApps() } }
                        .buttonStyle(GlassButtonStyle(prominent: true))
                    Button("Analyser à nouveau") { model.analyze() }.buttonStyle(GlassButtonStyle()).disabled(model.analyzing)
                    if model.analyzing { ProgressView().controlSize(.small) }
                }
                HStack(alignment: .top, spacing: 16) {
                    card(title: "\(model.visibleUpdates.count) mise(s) à jour d'application disponible(s)",
                         detail: (model.visibleUpdates.isEmpty ? "Toutes les applications vérifiables sont à jour." : "Mettez à jour vos logiciels pour profiter des dernières fonctions et corrections.")
                            + (model.ignoredUpdates.isEmpty ? "" : " \(model.ignoredUpdates.count) mise(s) à jour ignorée(s) : « Examiner » permet de les rétablir."),
                         icons: model.visibleUpdates.prefix(3).map(\.app.url)) {
                        Button("Examiner") { model.page = .updates }.buttonStyle(GlassButtonStyle()).disabled(model.visibleUpdates.isEmpty && model.ignoredUpdates.isEmpty)
                        Button("Mettre à jour") { model.page = .updates; model.updateChosen() }
                            .buttonStyle(GlassButtonStyle(prominent: true)).disabled(model.visibleUpdates.isEmpty || model.updating)
                    }
                    VStack(spacing: 16) {
                        card(title: "\(model.unused.count) application(s) inutilisée(s) détectée(s)",
                             detail: "Pas ouvertes depuis plus de 6 mois : elles occupent \(Fmt.bytes(model.unused.reduce(0) { $0 + $1.size })) sur votre Mac.",
                             icons: model.unused.prefix(3).map(\.url)) {
                            Button("Examiner") { model.page = .unused }.buttonStyle(GlassButtonStyle()).disabled(model.unused.isEmpty)
                        }
                        HStack(alignment: .top, spacing: 16) {
                            card(title: "\(Fmt.bytes(model.orphanBytes)) de résidus d'applications détecté(s)",
                                 detail: "\(model.orphans.count) élément(s) d'applications désinstallées.", icons: []) {
                                Button("Examiner") { model.page = .residues }.buttonStyle(GlassButtonStyle()).disabled(model.orphans.isEmpty)
                            }
                            card(title: "\(Fmt.bytes(model.installerBytes)) de fichiers d'installation détecté(s)",
                                 detail: "\(model.installers.count) fichier(s) .dmg, .pkg ou .iso.", icons: []) {
                                Button("Examiner") { model.page = .installers }.buttonStyle(GlassButtonStyle()).disabled(model.installers.isEmpty)
                            }
                        }
                    }
                }
                if let r = model.report {
                    Text("\(r.upToDate.count) application(s) à jour · \(r.unknown.count) non vérifiable(s) (aucun flux de mise à jour déclaré) · \(r.failed.count) échec(s) réseau")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
    }

    private func card<Buttons: View>(title: String, detail: String, icons: [URL], @ViewBuilder buttons: () -> Buttons) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) { ForEach(icons, id: \.self) { icon($0) } }
                }
                Text(detail).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                HStack { Spacer(); buttons() }
            }
            .frame(minHeight: 130)
        }
    }

    private func back(_ title: String, to page: AppsModel.Page = .home) -> some View {
        HStack {
            Text(title).font(Typo.sectionTitle).foregroundStyle(.white)
            Spacer()
        }
    }

    // MARK: Mises à jour

    private var updatesPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            back("Outil de mise à jour")
            HStack(alignment: .top, spacing: 16) {
                AdaptiveScroll {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Sélectionner :").foregroundStyle(.white.opacity(0.8))
                            Button("Tout") { model.updateSelection = Set(model.visibleUpdates.map(\.id)) }.buttonStyle(.link)
                            Button("Aucun") { model.updateSelection = [] }.buttonStyle(.link)
                        }
                        GlassCard(padding: 0) {
                            LazyVStack(spacing: 0) {
                                ForEach(model.visibleUpdates) { u in
                                    HStack(spacing: 10) {
                                        check(setBinding($model.updateSelection, u.id))
                                        icon(u.app.url)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(u.app.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                            Text(model.status[u.id] ?? "Version \(u.app.version ?? "?")")
                                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                                        }
                                        Spacer()
                                        Button("Ignorer") { model.ignore(u) }.buttonStyle(GlassButtonStyle())
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 9)
                                    .background(model.focusedUpdate == u.id ? Color.white.opacity(0.12) : .clear)
                                    .contentShape(Rectangle())
                                    .onTapGesture { model.focusedUpdate = u.id }
                                    Divider().overlay(.white.opacity(0.07))
                                }
                                if model.visibleUpdates.isEmpty {
                                    Label("Aucune mise à jour en attente.", systemImage: "checkmark.circle.fill").foregroundStyle(.green).padding(16)
                                }
                            }
                        }
                        if !model.ignoredUpdates.isEmpty {
                            Text("Ignorées").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).padding(.top, 6)
                            ForEach(model.ignoredUpdates) { u in
                                HStack {
                                    icon(u.app.url)
                                    Text("\(u.app.name) \(u.latestVersion)").foregroundStyle(.white.opacity(0.8))
                                    Spacer()
                                    Button("Rétablir") { model.restore(u) }.buttonStyle(GlassButtonStyle())
                                }
                            }
                            Text("Une version plus récente que celle ignorée réapparaîtra.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                }
                .frame(minWidth: 380)
                updateDetail.frame(minWidth: 380)
            }
            if model.needsMas {
                GlassCard(padding: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mises à jour App Store sans ouvrir l'App Store").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            Text(model.brewPath != nil
                                 ? "L'outil libre « mas » est installé automatiquement par MacSpruce (via Homebrew) pour mettre à jour les applications App Store sans ouvrir l'App Store. En attendant, l'App Store s'ouvre sur l'application."
                                 : "Apple ne permet pas à une application d'installer elle-même une mise à jour App Store. Sans l'outil libre « mas » (via Homebrew, non installé ici), l'App Store s'ouvre sur l'application.")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                            if let m = model.toolMessage { Text(m).font(.system(size: 11)).foregroundStyle(.green) }
                        }
                        Spacer()
                    }
                }
            }
            HStack {
                Text("\(model.chosenUpdates.count) mise(s) à jour sélectionnée(s)").foregroundStyle(.white.opacity(0.85))
                Spacer()
                if model.updating { ProgressView().controlSize(.small) }
                Button("Mettre à jour") { model.updateChosen() }
                    .buttonStyle(GlassButtonStyle(prominent: true)).disabled(model.chosenUpdates.isEmpty || model.updating)
            }
        }
        .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
    }

    @ViewBuilder private var updateDetail: some View {
        if let u = model.visibleUpdates.first(where: { $0.id == model.focusedUpdate }) ?? model.visibleUpdates.first {
            AdaptiveScroll {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            icon(u.app.url)
                            Text(u.app.name).font(Typo.sectionTitle).foregroundStyle(.white)
                        }
                        Text("Source : \(u.source.label == "App Store" ? "App Store" : "Éditeur")").foregroundStyle(.white.opacity(0.85))
                        Text("Version : \(u.app.version ?? "?")  →  \(u.latestVersion)").foregroundStyle(.white.opacity(0.85))
                        if case .sparkle(let url) = u.source, url == nil {
                            Text("Pas de téléchargement direct proposé : l'application sera ouverte pour qu'elle se mette à jour elle-même.")
                                .font(.system(size: 11)).foregroundStyle(.yellow)
                        }
                        if let n = u.notes, !n.isEmpty {
                            Text("Nouveautés :").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(.top, 6)
                            Text(n).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        } else {
            GlassCard { Text("Aucune mise à jour à afficher.").foregroundStyle(.white.opacity(0.8)) }
        }
    }

    // MARK: Applications inutilisées

    private var unusedPage: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 14) {
                back("Applications inutilisées")
                Text("Applications non ouvertes depuis plus de 6 mois (date connue de Spotlight). « Désinstaller » ouvre le gestionnaire avec l'application et ses données associées.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                GlassCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(model.unused) { a in
                            HStack(spacing: 12) {
                                icon(a.url)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                    Text(a.lastUsed.map { "Ouverte \(Fmt.relative($0))" } ?? "").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                                }
                                Spacer()
                                Text(Fmt.bytes(a.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                                Button("Désinstaller…") { model.select(a); model.page = .manage }.buttonStyle(GlassButtonStyle())
                            }
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            Divider().overlay(.white.opacity(0.07))
                        }
                        if model.unused.isEmpty { Text("Aucune application inutilisée.").foregroundStyle(.white).padding(16) }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
    }

    // MARK: Restes et installeurs

    private func cleanPage(_ page: AppsModel.Page, title: String, note: String) -> some View {
        let all = model.items(for: page)
        let q = cleanSearch.lowercased()
        let items = q.isEmpty ? all : all.filter { $0.url.lastPathComponent.lowercased().contains(q) || $0.reason.lowercased().contains(q) }
        let selection = page == .residues ? $model.orphanSelection : $model.installerSelection
        let chosen = model.chosenItems(for: page)
        return ManagerScaffold(
            title: title, subtitle: note, search: $cleanSearch, palette: AppSection.applications.palette,
            summary: "\(chosen.count) sélectionné(s) · \(Fmt.bytes(chosen.reduce(0) { $0 + $1.size }))",
            footnote: model.cleanMessage ?? "Le non essentiel est supprimé après confirmation ; les fichiers personnels vont à la Corbeille.",
            actionTitle: "Supprimer", actionEnabled: !chosen.isEmpty,
            action: { model.confirmClean = page },
            menus: {
                Menu("Sélectionner") {
                    Button("Tout") { selection.wrappedValue = Set(all.map(\.id)) }
                    Button("Recommandés") { selection.wrappedValue = Set(all.filter(\.isRecommended).map(\.id)) }
                    Button("Aucun") { selection.wrappedValue = [] }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
            },
            side: {
                ManagerSideRow(title: "Tout", detail: Fmt.bytes(all.reduce(0) { $0 + $1.size }), selected: true) {}
                Text("\(all.count) élément(s)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 12)
            },
            content: {
                AdaptiveScroll {
                    GlassCard(padding: 0) {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { it in
                                HStack(alignment: .top, spacing: 10) {
                                    check(setBinding(selection, it.id))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(it.url.lastPathComponent).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                                        Text(it.reason).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(Fmt.bytes(it.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                                    Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([it.url]) }.buttonStyle(GlassButtonStyle())
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                Divider().overlay(.white.opacity(0.07))
                            }
                            if items.isEmpty { Text("Tout est en ordre : rien à afficher.").foregroundStyle(.white).padding(16) }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
        .alert("Supprimer \(chosen.count) élément(s) ?", isPresented: Binding(get: { model.confirmClean == page }, set: { if !$0 { model.confirmClean = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button("Confirmer") { model.trashChosen(page) }
        } message: {
            Text(ScanSession.disposalText(chosen))
        }
    }

    // MARK: Gestionnaire d'applications (désinstallation)

    private var managePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            back("Gestionnaire d'applications", to: model.analyzed ? .home : .intro)
            HStack(spacing: 10) {
                TextField("Rechercher une application", text: $model.query).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
                Picker("", selection: $model.sort) { ForEach(AppsModel.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 190)
                if model.loading { ProgressView().controlSize(.small) }
                Spacer()
                Text("\(model.apps.count) application(s) · \(ByteFormat.string(model.apps.reduce(0) { $0 + $1.size }))")
                    .foregroundStyle(.white.opacity(0.7)).font(.system(size: 12))
            }
            HStack(alignment: .top, spacing: 16) {
                AdaptiveScroll {
                    GlassCard(padding: 0) {
                        LazyVStack(spacing: 0) {
                            ForEach(model.visible) { a in
                                Button { model.select(a) } label: {
                                    HStack(spacing: 12) {
                                        icon(a.url)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                            Text((a.version.map { "v\($0) · " } ?? "") + (a.lastUsed.map { "ouverte \(Fmt.relative($0))" } ?? "ouverture inconnue"))
                                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                                        }
                                        Spacer()
                                        Text(Fmt.bytes(a.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .background(model.selected == a ? Color.white.opacity(0.14) : .clear)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider().overlay(.white.opacity(0.07))
                            }
                            if model.visible.isEmpty && !model.loading { Text("Aucune application.").foregroundStyle(.white).padding(16) }
                        }
                    }
                }
                .frame(minWidth: 380)
                detail.frame(minWidth: 380)
            }
        }
        .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
    }

    @ViewBuilder private var detail: some View {
        if let a = model.selected {
            AdaptiveScroll {
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            icon(a.url)
                            VStack(alignment: .leading) {
                                Text(a.name).font(Typo.sectionTitle).foregroundStyle(.white)
                                Text(a.bundleID).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.6))
                            }
                            Spacer()
                            Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([a.url]) }.buttonStyle(GlassButtonStyle())
                        }
                        row(check(setBinding($model.selection, a.url.path)), "L'application", a.url.path, a.size)
                        Divider().overlay(.white.opacity(0.1))
                        HStack {
                            Text("Données associées").foregroundStyle(.white.opacity(0.8))
                            if model.loadingLeftovers { ProgressView().controlSize(.small) }
                        }
                        if model.leftovers.isEmpty && !model.loadingLeftovers {
                            Text("Aucune donnée associée trouvée.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        }
                        ForEach(model.leftovers) { l in
                            row(check(setBinding($model.selection, l.id)), l.url.lastPathComponent,
                                l.isRecommended ? l.reason : l.reason + " · à vérifier", l.size)
                        }
                        if let m = model.message { Text(m).font(.system(size: 12)).foregroundStyle(.green) }
                        if model.isRunning(a) {
                            Label("Cette application est ouverte : quittez-la d'abord.", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12)).foregroundStyle(.yellow)
                        }
                        HStack {
                            Text("\(model.chosen.count) sélectionné(s) · \(ByteFormat.string(model.chosenBytes))").foregroundStyle(.white.opacity(0.8))
                            Spacer()
                            Button("Désinstaller") { model.confirm = true }
                                .buttonStyle(GlassButtonStyle(prominent: true)).disabled(model.chosen.isEmpty || model.isRunning(a))
                        }
                    }
                }
            }
        } else {
            GlassCard { Text("Choisissez une application pour voir ce qui peut être supprimé avec elle.").foregroundStyle(.white.opacity(0.8)) }
        }
    }

    private func row(_ box: some View, _ title: String, _ sub: String, _ size: Int64) -> some View {
        HStack(alignment: .top, spacing: 10) {
            box
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                Text(sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.bytes(size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
        }
    }
}

// MARK: - Télescope

struct TelescopeView: View {
    @ObservedObject var model: TelescopeModel
    @State private var hovered: DiskNode?

    private var volume: (total: Int64, free: Int64)? {
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let t = v.volumeTotalCapacity, let f = v.volumeAvailableCapacityForImportantUsage, t > 0 else { return nil }
        return (Int64(t), f)
    }

    var body: some View {
        if !model.started {
            ModuleIntroLayout(section: .telescope, action: { model.start() }) { EmptyView() }
        } else {
            content
        }
    }

    private var content: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(section: .telescope, subtitle: "Visualisez ce qui occupe votre disque, dossier par dossier. Cliquez sur un bloc pour y entrer ; rien n'est supprimé sans votre confirmation (Corbeille).")
                HStack(spacing: 8) {
                    Button("Dossier personnel") { model.setRoot(FileManager.default.homeDirectoryForCurrentUser) }.buttonStyle(GlassButtonStyle())
                    Button("Choisir un dossier…") {
                        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
                        if p.runModal() == .OK, let u = p.url { model.setRoot(u) }
                    }.buttonStyle(GlassButtonStyle())
                    Button("Disque entier (lecture seule)") { model.setRoot(URL(fileURLWithPath: "/")) }.buttonStyle(GlassButtonStyle())
                }
                if let v = volume {
                    GlassCard(padding: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Espace du disque").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                Spacer()
                                Text("\(Fmt.bytes(v.total - v.free)) utilisés · \(Fmt.bytes(v.free)) disponibles sur \(Fmt.bytes(v.total))")
                                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
                            }
                            BarGauge(value: Double(v.total - v.free) / Double(v.total))
                        }
                    }
                }
                breadcrumb
                GlassCard(padding: 8) {
                    ZStack {
                        TreemapView(nodes: model.nodes, open: { model.open($0) }, selection: model.selection, hovered: $hovered)
                        if model.loading { ProgressView("Calcul des tailles…").padding().background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10)).foregroundStyle(.white) }
                    }.frame(height: 380)
                }
                Text(hovered.map { "\($0.name) · \(Fmt.bytes($0.size))" + (model.total > 0 ? " · \(Fmt.percent(Double($0.size) / Double(model.total))) du dossier" : "") + ($0.isDirectory ? " · cliquez pour ouvrir" : "") }
                     ?? "Survolez un bloc pour voir son poids ; cliquez pour entrer dans un dossier.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).frame(height: 16)
                HStack {
                    Text("\(model.nodes.count) élément(s) · \(Fmt.bytes(model.total))").foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    if let m = model.message { Text(m).foregroundStyle(.green).font(.system(size: 12)) }
                    Text("\(model.chosen.count) sélectionné(s) · \(Fmt.bytes(model.chosenBytes))").foregroundStyle(.white.opacity(0.8))
                    Button("Placer dans la Corbeille") { model.confirm = true }
                        .buttonStyle(GlassButtonStyle(prominent: true)).disabled(model.chosen.isEmpty)
                }
                GlassCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(model.nodes.prefix(200)) { n in
                            let can = model.canTrash(n)
                            HStack(spacing: 12) {
                                check(setBinding($model.selection, n.id)).disabled(!can)
                                icon(n.url)
                                Button { model.open(n) } label: {
                                    Text(n.name).foregroundStyle(.white).lineLimit(1)
                                }.buttonStyle(.plain).disabled(!n.isDirectory)
                                if !can { Text("protégé").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)) }
                                Spacer()
                                BarGauge(value: model.total > 0 ? Double(n.size) / Double(model.total) : 0).frame(width: 120)
                                Text(Fmt.bytes(n.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85)).frame(width: 80, alignment: .trailing)
                                Button { NSWorkspace.shared.activateFileViewerSelecting([n.url]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                            }
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            Divider().overlay(.white.opacity(0.07))
                        }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
        .alert("Placer \(model.chosen.count) élément(s) dans la Corbeille ?", isPresented: $model.confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Placer dans la Corbeille") { model.trashChosen() }
        } message: { Text("\(Fmt.bytes(model.chosenBytes)) seront déplacés vers la Corbeille, jamais supprimés définitivement.") }
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.stack.enumerated()), id: \.offset) { i, u in
                if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)) }
                Button(u.path == "/" ? "Disque" : u.lastPathComponent) { model.go(to: i) }.buttonStyle(.plain)
                    .foregroundStyle(i == model.stack.count - 1 ? .white : .white.opacity(0.7))
                    .font(.system(size: 13, weight: i == model.stack.count - 1 ? .bold : .regular))
            }
        }
    }
}

struct TreemapView: View {
    let nodes: [DiskNode]
    let open: (DiskNode) -> Void
    let selection: Set<String>
    @Binding var hovered: DiskNode?

    var body: some View {
        GeometryReader { geo in
            let top = Array(nodes.prefix(40))
            let rects = Treemap.layout(top.map { Double($0.size) }, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(top.enumerated()), id: \.element.id) { i, n in
                    let r = rects[i].insetBy(dx: 1.5, dy: 1.5)
                    if r.width > 2 && r.height > 2 {
                        Button { open(n) } label: {
                            ZStack(alignment: .topLeading) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(LinearGradient(colors: [color(i).opacity(0.95), color(i).opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                if selection.contains(n.id) { RoundedRectangle(cornerRadius: 6).stroke(.white, lineWidth: 2) }
                                if r.width > 70 && r.height > 36 {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(n.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                        Text(Fmt.bytes(n.size)).font(.system(size: 10)).opacity(0.85)
                                    }.foregroundStyle(.white).padding(6)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .onHover { inside in if inside { hovered = n } else if hovered?.id == n.id { hovered = nil } }
                    }
                }
            }
        }
    }

    private func color(_ i: Int) -> Color { Color(hue: (0.55 + Double(i) * 0.037).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.85) }
}

// MARK: - Nettoyage cloud

struct CloudView: View {
    typealias Page = CloudPage
    @EnvironmentObject var app: AppState
    @ObservedObject var model: CloudModel
    private var page: Page { get { model.page } nonmutating set { model.page = newValue } }
    @State private var cloudSearch = ""

    private var inv: ICloudInventory { model.inventory ?? ICloudInventory() }
    private var macCapacity: Int64 {
        Int64((try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity) ?? 0)
    }

    var body: some View {
        Group {
            if !model.scanned && !model.loading {
                ModuleIntroLayout(section: .cloud, action: { model.scan() }) { EmptyView() }
            } else {
                pages
            }
        }
    }

    @ViewBuilder private var pages: some View {
        Group {
            switch page {
            case .home: home
            case .local: localPage
            case .large: largePage
            }
        }
        .alert("Retirer \(model.chosen.count) fichier(s) de ce Mac ?", isPresented: $model.confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Retirer") { model.evict() }
        } message: {
            Text("\(Fmt.bytes(model.chosenBytes)) seront libérés. Les fichiers restent dans iCloud ; seuls ceux déjà synchronisés sont retirés.")
        }
    }

    private var home: some View {
        AdaptiveScroll {
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 18) {
                    if let n = NSFullUserName().split(separator: " ").first {
                        Label(String(n), systemImage: "icloud.fill").foregroundStyle(.white.opacity(0.9))
                    }
                    Text("\(Fmt.bytes(inv.totalBytes)) de fichiers iCloud détecté(s)")
                        .font(Typo.hero(38)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Examiner tous les fichiers") { page = .large }
                            .buttonStyle(GlassButtonStyle(prominent: true)).disabled(inv.largest.isEmpty)
                        if model.loading { ProgressView().controlSize(.small) }
                    }
                    usageRow("iCloud Drive", detail: "\(Fmt.bytes(inv.totalBytes)) au total", value: inv.totalBytes > 0 ? 1 : 0)
                    usageRow("Macintosh HD", detail: "\(Fmt.bytes(inv.onMacBytes)) utilisés par iCloud",
                             value: inv.totalBytes > 0 ? Double(inv.onMacBytes) / Double(inv.totalBytes) : 0)
                    if let r = model.icloudRemaining {
                        HStack {
                            Text("Compte iCloud").foregroundStyle(.white.opacity(0.9))
                            Spacer()
                            Text("\(Fmt.bytes(r)) disponibles").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                    Text("Analyse en lecture seule des fichiers d'iCloud Drive connus de ce Mac, y compris ceux qui ne sont que dans iCloud. MacSpruce ne se connecte à aucun service et ne supprime rien dans iCloud.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: 420, alignment: .leading)
                VStack(spacing: 14) {
                    bigCard(title: "\(Fmt.bytes(inv.onMacBytes)) de fichiers synchronisés en local détecté(s)",
                            detail: macCapacity > 0 ? "Cela représente \(percent(inv.onMacBytes, macCapacity)) des \(Fmt.bytes(macCapacity)) d'espace de stockage de votre Mac." : "",
                            button: "Examiner", enabled: !model.files.isEmpty) { page = .local }
                    bigCard(title: "\(Fmt.bytes(inv.largest.reduce(0) { $0 + $1.size })) de fichiers iCloud volumineux détecté(s)",
                            detail: "Les plus gros fichiers d'iCloud Drive, sur ce Mac ou seulement dans iCloud.",
                            button: "Examiner", enabled: !inv.largest.isEmpty) { page = .large }
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
            if let e = model.error {
                GlassCard(padding: 14) {
                    HStack {
                        Label(e, systemImage: "lock.shield").foregroundStyle(.yellow).font(.system(size: 13))
                        Spacer()
                        Button("Autoriser") { app.access.showGuide = true }.buttonStyle(GlassButtonStyle(prominent: true))
                    }
                }.padding(.horizontal, 36)
            }
        }
    }

    private func percent(_ a: Int64, _ b: Int64) -> String {
        let p = Double(a) / Double(max(b, 1)) * 100
        return p < 1 ? "< 1 %" : "\(Int(p.rounded())) %"
    }

    private func usageRow(_ name: String, detail: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(detail).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            }
            BarGauge(value: value)
        }
    }

    private func bigCard(title: String, detail: String, button: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty { Text(detail).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true) }
                HStack { Spacer(); Button(button, action: action).buttonStyle(GlassButtonStyle()).disabled(!enabled) }
            }
        }
    }

    private func back(_ title: String) -> some View {
        HStack {
            Text(title).font(Typo.sectionTitle).foregroundStyle(.white)
            Spacer()
        }
    }

    private var localPage: some View {
        let all = model.files
        let q = cloudSearch.lowercased()
        let shown = (q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) }).prefix(300)
        return ManagerScaffold(
            title: "Fichiers iCloud présents sur ce Mac",
            subtitle: model.message ?? "Les retirer libère de l'espace ici ; ils restent dans iCloud et se retéléchargent à l'ouverture.",
            search: $cloudSearch, palette: AppSection.cloud.palette,
            summary: "\(model.chosen.count) sélectionné(s) · \(Fmt.bytes(model.chosenBytes))",
            footnote: "Rien n'est supprimé dans iCloud.",
            actionTitle: "Retirer", actionEnabled: !model.chosen.isEmpty,
            action: { model.confirm = true },
            menus: {
                Menu("Sélectionner") {
                    Button("Tout") { model.selection = Set(all.map(\.id)) }
                    Button("Aucun") { model.selection = [] }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
            },
            side: {
                ManagerSideRow(title: "Tous", detail: Fmt.bytes(model.totalBytes), selected: true) {}
                Text("\(all.count) fichier(s)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 12)
            },
            content: {
                AdaptiveScroll {
                    GlassCard(padding: 0) {
                        LazyVStack(spacing: 0) {
                            if shown.isEmpty { Text("Tout est en ordre : aucun gros fichier iCloud à retirer.").foregroundStyle(.white).padding(16) }
                            ForEach(Array(shown)) { f in
                                HStack(spacing: 12) {
                                    check(setBinding($model.selection, f.id))
                                    icon(f.url)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(f.name).foregroundStyle(.white).lineLimit(1)
                                        Text(f.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(Fmt.bytes(f.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                                }
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                Divider().overlay(.white.opacity(0.07))
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
    }

    private var largePage: some View {
        let q = cloudSearch.lowercased()
        let list = q.isEmpty ? inv.largest : inv.largest.filter { $0.name.lowercased().contains(q) }
        return ManagerScaffold(
            title: "Fichiers volumineux d'iCloud Drive",
            subtitle: "Pour libérer de l'espace dans iCloud, supprimez le fichier depuis le Finder : MacSpruce n'y touche pas.",
            search: $cloudSearch, palette: AppSection.cloud.palette,
            summary: "\(list.count) fichier(s) · \(Fmt.bytes(list.reduce(0) { $0 + $1.size }))",
            actionTitle: "Finder", actionEnabled: !list.isEmpty,
            action: { if let f = list.first { NSWorkspace.shared.activateFileViewerSelecting([f.url]) } },
            menus: { EmptyView() },
            side: {
                ManagerSideRow(title: "Tous", detail: Fmt.bytes(inv.largest.reduce(0) { $0 + $1.size }), selected: true) {}
                Text("\(inv.largest.filter(\.onMac).count) sur ce Mac · \(inv.largest.filter { !$0.onMac }.count) seulement dans iCloud")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 12)
            },
            content: {
                AdaptiveScroll {
                    GlassCard(padding: 0) {
                        LazyVStack(spacing: 0) {
                            ForEach(list) { f in
                                HStack(spacing: 12) {
                                    icon(f.url)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(f.name).foregroundStyle(.white).lineLimit(1)
                                        Text((f.onMac ? "Sur ce Mac" : "Seulement dans iCloud") + (f.modified.map { " · modifié \(Fmt.relative($0))" } ?? ""))
                                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                                    }
                                    Spacer()
                                    Text(Fmt.bytes(f.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                                    Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }.buttonStyle(GlassButtonStyle())
                                }
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                Divider().overlay(.white.opacity(0.07))
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
    }
}
