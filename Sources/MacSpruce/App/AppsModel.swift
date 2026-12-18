import SwiftUI
import MacSpruceCore

// MARK: - Applications (analyse puis mises à jour, inutilisées, restes, installeurs, gestion)

@MainActor
final class AppsModel: ObservableObject {
    enum Sort: String, CaseIterable { case name = "Nom", size = "Taille", used = "Dernière ouverture" }
    enum Page { case intro, home, updates, unused, residues, installers, manage }

    @Published var page = Page.intro
    @Published var analyzing = false
    @Published var analyzed = false
    @Published var apps: [InstalledApp] = []
    @Published var loading = false
    @Published var report: AppUpdateReport?
    @Published var unused: [InstalledApp] = []
    @Published var orphans: [CleanableItem] = []
    @Published var installers: [CleanableItem] = []
    @Published var orphanSelection: Set<String> = []
    @Published var installerSelection: Set<String> = []

    // Mises à jour
    @Published var updateSelection: Set<String> = []
    @Published var focusedUpdate: String?
    @Published var status: [String: String] = [:]
    @Published var updating = false
    @Published var ignoredVersion = 0
    @Published var toolMessage: String?

    // Gestionnaire d'applications
    @Published var query = ""
    @Published var sort = Sort.size
    @Published var selected: InstalledApp?
    @Published var leftovers: [CleanableItem] = []
    @Published var loadingLeftovers = false
    @Published var selection: Set<String> = []
    @Published var message: String?
    @Published var confirm = false
    @Published var confirmClean: Page?
    @Published var cleanMessage: String?
    private var pendingPage: Page?
    /// Applications déjà dans la Corbeille (seuls leurs restes sont à supprimer).
    private var trashedApps: [InstalledApp] = []
    private func withTrashed(_ found: [InstalledApp]) -> [InstalledApp] {
        trashedApps = trashedApps.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        return trashedApps + found
    }
    func isTrashed(_ a: InstalledApp) -> Bool { trashedApps.contains(a) }

    /// Depuis la fenêtre flottante : ouvre le Désinstallateur sur une application déjà jetée.
    func openTrashed(_ a: InstalledApp, leftovers items: [CleanableItem]) {
        if !trashedApps.contains(a) { trashedApps.append(a) }
        if !apps.contains(a) { apps.insert(a, at: 0) }
        page = .manage
        selected = a; message = nil; loadingLeftovers = false
        leftovers = items
        selection = Set(items.map(\.id))
        if apps.count <= trashedApps.count { reloadApps() }   // analyse automatique de la liste des applications
    }

    private let trash: TrashService
    private let activity: ActivityModel
    private let ignored = IgnoredUpdates()

    init(trash: TrashService, activity: ActivityModel) {
        self.trash = trash; self.activity = activity
        ensureMas()
    }

    // MARK: Analyse

    func analyze() {
        guard !analyzing else { return }
        analyzing = true; cleanMessage = nil
        Task {
            let found = (try? await Task.detached(priority: .userInitiated) { try await AppScanner.scan() }.value) ?? []
            apps = withTrashed(found)
            unused = UnusedApps.find(found)
            async let rep = AppUpdateChecker.check(found)
            async let orph = Task.detached(priority: .utility) { await OrphanFinder.find(installed: found, systemIDs: AppScanner.installedIdentifiers()) }.value
            async let inst = Task.detached(priority: .utility) { await InstallerFinder.find() }.value
            report = await rep
            orphans = await orph
            installers = await inst
            orphanSelection = Set(orphans.filter(\.isRecommended).map(\.id))
            installerSelection = []
            updateSelection = Set(visibleUpdates.map(\.id))
            focusedUpdate = visibleUpdates.first?.id
            analyzing = false; analyzed = true
            page = pendingPage ?? .home
            pendingPage = nil
        }
    }

    /// Ouvre directement une page (depuis « Mes outils ») ; lance l'analyse d'abord si elle n'a pas encore eu lieu.
    func open(_ p: Page) {
        if p == .manage { page = .manage; if apps.isEmpty { reloadApps() }; return }
        if analyzed { page = p; return }
        pendingPage = p
        page = .intro
        analyze()
    }

    private var pendingUninstall: URL?

    /// Ouvre le Gestionnaire sur l'application demandée (depuis le Finder).
    func openForUninstall(_ url: URL) {
        page = .manage
        pendingUninstall = url
        if apps.isEmpty { reloadApps() } else { selectPending() }
    }

    private func selectPending() {
        guard let u = pendingUninstall else { return }
        pendingUninstall = nil
        if let a = apps.first(where: { $0.url.path == u.path }) { select(a) }
    }

    func reloadApps() {
        guard !loading else { return }
        loading = true
        Task {
            let found = (try? await Task.detached(priority: .userInitiated) { try await AppScanner.scan() }.value) ?? []
            apps = withTrashed(found)
            unused = UnusedApps.find(found)
            loading = false
            selectPending()
        }
    }

    // MARK: Mises à jour

    var visibleUpdates: [AppUpdate] {
        _ = ignoredVersion
        return (report?.updates ?? []).filter { !ignored.isIgnored(bundleID: $0.app.bundleID, latest: $0.latestVersion) }
    }
    var ignoredUpdates: [AppUpdate] {
        _ = ignoredVersion
        return (report?.updates ?? []).filter { ignored.isIgnored(bundleID: $0.app.bundleID, latest: $0.latestVersion) }
    }
    var chosenUpdates: [AppUpdate] { visibleUpdates.filter { updateSelection.contains($0.id) } }
    var masInstalled: Bool { AppUpdateInstaller.masPath() != nil }
    var brewPath: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } }
    var needsMas: Bool { !masInstalled && chosenUpdates.contains { if case .appStore = $0.source { return true } else { return false } } }

    func ignore(_ u: AppUpdate) {
        ignored.ignore(bundleID: u.app.bundleID, version: u.latestVersion)
        updateSelection.remove(u.id)
        if focusedUpdate == u.id { focusedUpdate = visibleUpdates.first?.id }
        ignoredVersion += 1
    }
    func restore(_ u: AppUpdate) {
        ignored.restore(bundleID: u.app.bundleID)
        updateSelection.insert(u.id)
        ignoredVersion += 1
    }

    func updateChosen() {
        guard !updating else { return }
        let list = chosenUpdates
        updating = true
        Task {
            var installedAny = false
            for u in list {
                status[u.id] = "Mise à jour en cours…"
                do {
                    switch try await AppUpdateInstaller.update(u) {
                    case .installed:
                        status[u.id] = "Mise à jour installée"
                        report?.updates.removeAll { $0.id == u.id }
                        updateSelection.remove(u.id)
                        installedAny = true
                        activity.log(ActivityEntry(kind: .clean, module: "Applications", summary: "\(u.app.name) mise à jour en \(u.latestVersion)", bytes: 0, records: []))
                    case .openedStore:
                        status[u.id] = "Ouverte dans l'App Store : lancez la mise à jour"
                    }
                } catch {
                    status[u.id] = error.localizedDescription
                }
            }
            updating = false
            if installedAny { reloadApps() }
        }
    }

    /// Installe « mas » automatiquement au lancement (binaire officiel mas-cli, dans le dossier de MacSpruce) : seul moyen de lancer
    /// une mise à jour App Store sans ouvrir l'App Store. Aucune demande à l'utilisateur, pas de Homebrew.
    func ensureMas() {
        guard !masInstalled else { return }
        installMas()
    }

    func installMas() {
        toolMessage = "Installation de « mas » en cours…"
        Task {
            do { try await ManagedTools.installMas(); toolMessage = "« mas » est installé." }
            catch { toolMessage = "Installation de « mas » impossible : \(error.localizedDescription)" }
            objectWillChange.send()
        }
    }

    // MARK: Restes d'applications et installeurs

    func items(for page: Page) -> [CleanableItem] { page == .residues ? orphans : installers }
    func chosenItems(for page: Page) -> [CleanableItem] {
        let sel = page == .residues ? orphanSelection : installerSelection
        return items(for: page).filter { sel.contains($0.id) }
    }
    var orphanBytes: Int64 { orphans.reduce(0) { $0 + $1.size } }
    var installerBytes: Int64 { installers.reduce(0) { $0 + $1.size } }
    var recommendedOrphanBytes: Int64 { orphans.filter(\.isRecommended).reduce(0) { $0 + $1.size } }

    func trashChosen(_ page: Page) {
        let items = chosenItems(for: page)
        let r = trash.dispose(items, permanent: ScanSession.autoDeleteEnabled)
        let bytes = r.succeeded.reduce(0) { $0 + $1.size }
        let label = page == .residues ? "restes d'applications" : "programmes d'installation"
        activity.log(ActivityEntry(kind: .clean, module: "Applications", summary: "\(r.succeeded.count) \(label) : \(ScanSession.cleanSummary(r))", bytes: bytes, records: r.succeeded))
        let gone = Set(r.succeeded.map(\.originalPath))
        if page == .residues { orphans.removeAll { gone.contains($0.id) }; orphanSelection.subtract(gone) }
        else { installers.removeAll { gone.contains($0.id) }; installerSelection.subtract(gone) }
        cleanMessage = r.failures.isEmpty
            ? "\(ByteFormat.string(bytes)) libérés. \(ScanSession.cleanSummary(r))."
            : "\(r.succeeded.count) traité(s), \(r.failures.count) échec(s) : \(r.failures[0].reason)"
    }

    // MARK: Gestionnaire (désinstallation)

    var visible: [InstalledApp] {
        let f = query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query) }
        switch sort {
        case .name: return f.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size: return f.sorted { $0.size > $1.size }
        case .used: return f.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    func appItem(_ a: InstalledApp) -> CleanableItem {
        CleanableItem(url: a.url, size: a.size, category: .applications, reason: "Application", lastModified: a.lastUsed, isRecommended: true, context: .uninstall)
    }
    var chosen: [CleanableItem] {
        guard let a = selected else { return [] }
        return ((isTrashed(a) ? [] : [appItem(a)]) + leftovers).filter { selection.contains($0.id) }
    }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.size } }
    func isRunning(_ a: InstalledApp) -> Bool { NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == a.bundleID } }

    func select(_ a: InstalledApp?) {
        selected = a
        leftovers = []
        selection = []
        message = nil
        guard let a else { return }
        selection = isTrashed(a) ? [] : [a.url.path]
        loadingLeftovers = true
        Task {
            let found = await Task.detached { await LeftoverFinder.find(for: a) }.value
            guard selected == a else { return }
            leftovers = found
            selection.formUnion(found.filter(\.isRecommended).map(\.id))
            loadingLeftovers = false
        }
    }

    func uninstall() {
        guard let a = selected else { return }
        let items = chosen
        let result = trash.dispose(items, permanent: ScanSession.autoDeleteEnabled)
        let bytes = result.succeeded.reduce(0) { $0 + $1.size }
        activity.log(ActivityEntry(kind: .clean, module: "Applications",
                                   summary: "\(a.name) : \(ScanSession.cleanSummary(result))", bytes: bytes, records: result.succeeded))
        message = result.failures.isEmpty
            ? "\(a.name) désinstallée : \(ByteFormat.string(bytes)) libérés. \(ScanSession.cleanSummary(result))."
            : "\(result.succeeded.count) élément(s) traité(s), \(result.failures.count) échec(s) : \(result.failures[0].reason)"
        if isTrashed(a) || !FileManager.default.fileExists(atPath: a.url.path) { selected = nil; leftovers = []; selection = [] }
        if isTrashed(a) { trashedApps.removeAll { $0 == a }; apps.removeAll { $0 == a } }
        reloadApps()
    }
}
