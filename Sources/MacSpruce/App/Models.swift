import SwiftUI
import Combine
import UserNotifications
import MacSpruceCore

/// Métriques système en direct (relevé toutes les 2 s, coût négligeable).
@MainActor
final class LiveMetrics: ObservableObject {
    @Published private(set) var disk: DiskInfo?
    @Published private(set) var memory: MemoryInfo?
    @Published private(set) var cpu: Double = 0
    @Published private(set) var battery: BatteryInfo?
    @Published private(set) var downRate: Double = 0
    @Published private(set) var upRate: Double = 0
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var processes: [ProcessSample] = []
    @Published var wantsProcesses = false

    private var lastTicks: CPUTicks?
    private var lastNet: (NetworkCounters, Date)?
    private var timer: Timer?
    private let monitor = ProcessMonitor()

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        disk = SystemMetrics.disk()
        memory = SystemMetrics.memory()
        battery = SystemMetrics.battery()
        if let t = SystemMetrics.cpuTicks() {
            if let last = lastTicks {
                cpu = SystemMetrics.cpuUsage(from: last, to: t)
                cpuHistory.append(cpu)
                if cpuHistory.count > 60 { cpuHistory.removeFirst() }
            }
            lastTicks = t
        }
        if let n = SystemMetrics.networkCounters() {
            let now = Date()
            if let (prev, at) = lastNet {
                let dt = now.timeIntervalSince(at)
                if dt > 0 {
                    downRate = Double(n.bytesIn &- prev.bytesIn) / dt
                    upRate = Double(n.bytesOut &- prev.bytesOut) / dt
                }
            }
            lastNet = (n, now)
        }
        if wantsProcesses {
            let m = monitor
            Task.detached(priority: .utility) {
                let list = m.sample(limit: 10)
                await MainActor.run { self.processes = list }
            }
        }
    }
}

/// Rapport de progression d'une analyse : un message et, si connue, une fraction (0…1).
struct ScanReporter: Sendable {
    let handler: @Sendable (String, Double?, ScanStep?) -> Void
    func callAsFunction(_ status: String, fraction: Double? = nil, step: ScanStep? = nil) { handler(status, fraction, step) }
}

/// Étape détaillée d'une analyse (ex. une catégorie de déchets) pour l'affichage en direct.
struct ScanStep: Identifiable, Sendable, Equatable {
    let id: String
    var title: String
    var bytes: Int64 = 0
    var done = false
}

private final class StepCounter: @unchecked Sendable { var n = 0 }

/// Session d'analyse + nettoyage contrôlé par l'utilisateur, réutilisée par plusieurs modules.
@MainActor
final class ScanSession: ObservableObject {
    enum Phase: Equatable { case idle, scanning, results, cleaning, finished }

    let module: String
    @Published var phase: Phase = .idle
    @Published var status = ""
    @Published var fraction: Double?
    @Published var startedAt: Date?
    @Published var steps: [ScanStep] = []
    @Published var items: [CleanableItem] = []
    @Published var selection: Set<String> = []
    @Published var lastResult: CleanResult?
    @Published var lastScanDate: Date?
    @Published var errorMessage: String?

    private var task: Task<Void, Never>?
    private let trash: TrashService
    private let activity: ActivityModel

    init(module: String, trash: TrashService, activity: ActivityModel) {
        self.module = module
        self.trash = trash
        self.activity = activity
    }

    var selectedItems: [CleanableItem] { items.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    /// Réglage « suppression automatique des déchets techniques » (activé par défaut).
    static var autoDeleteEnabled: Bool { UserDefaults.standard.object(forKey: "autoClean") as? Bool ?? true }
    var willDeletePermanently: Bool { Self.autoDeleteEnabled && selectedItems.contains { TrashService.isDisposable($0) } }

    func start(autoClean: Bool = false, _ work: @escaping @Sendable (ScanReporter) async throws -> [CleanableItem]) {
        cancel()
        phase = .scanning
        status = "Préparation de l'analyse…"
        fraction = nil
        startedAt = Date()
        steps = []
        items = []
        selection = []
        lastResult = nil
        errorMessage = nil
        task = Task { [weak self] in
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try await work(ScanReporter { msg, f, step in Task { @MainActor in self?.status = msg; if let f { self?.fraction = f }; if let step { self?.upsert(step) } } })
                }.value
                guard let self, !Task.isCancelled else { return }
                self.items = found
                self.selection = Set(found.filter(\.isRecommended).map(\.id))
                self.lastScanDate = Date()
                self.phase = .results
                let total = found.reduce(Int64(0)) { $0 + $1.size }
                self.activity.log(.init(kind: .scan, module: self.module,
                                        summary: "\(found.count) élément(s) identifié(s)", bytes: total))
                if autoClean && Self.autoDeleteEnabled {
                    self.selection = Set(found.filter { $0.isRecommended && $0.context == .junk }.map(\.id))
                    if !self.selection.isEmpty { self.cleanSelected() }
                }
            } catch is CancellationError {
                self?.phase = .idle
            } catch {
                self?.errorMessage = error.localizedDescription
                self?.phase = .idle
            }
        }
    }

    private func upsert(_ s: ScanStep) {
        if let i = steps.firstIndex(where: { $0.id == s.id }) { steps[i] = s } else { steps.append(s) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if phase == .scanning { phase = .idle }
    }

    func reset() {
        cancel()
        phase = .idle
        items = []
        selection = []
    }

    /// Déplace la sélection (confirmée par l'utilisateur) vers la Corbeille.
    func cleanSelected() {
        let chosen = selectedItems
        guard !chosen.isEmpty else { return }
        phase = .cleaning
        let trash = self.trash
        let auto = Self.autoDeleteEnabled
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> CleanResult in
                let r0 = trash.dispose(chosen, permanent: auto)
                let a = r0, b = CleanResult()
                var r = CleanResult()
                r.succeeded = a.succeeded + b.succeeded
                r.failures = a.failures + b.failures
                return r
            }.value
            self.lastResult = result
            let done = Set(result.succeeded.map(\.originalPath))
            self.items.removeAll { done.contains($0.url.path) }
            self.selection.subtract(done)
            self.phase = .finished
            if !result.succeeded.isEmpty {
                self.activity.log(.init(kind: .clean, module: self.module,
                                        summary: Self.cleanSummary(result),
                                        bytes: result.totalBytes, records: result.succeeded))
            }
        }
    }

    /// Texte de confirmation : ce qui sera supprimé définitivement (non essentiel) et ce qui ira dans la Corbeille.
    static func disposalText(_ items: [CleanableItem]) -> String {
        let direct = autoDeleteEnabled ? items.filter(TrashService.isDisposable) : []
        let trashed = items.count - direct.count
        let size = { (l: [CleanableItem]) in ByteFormat.string(l.reduce(Int64(0)) { $0 + $1.size }) }
        var parts: [String] = []
        if !direct.isEmpty { parts.append("\(direct.count) élément(s) non essentiel(s) (\(size(direct))) seront supprimés définitivement") }
        if trashed > 0 { parts.append("\(trashed) élément(s) (\(size(items.filter { !direct.map(\.id).contains($0.id) }))) iront dans la Corbeille, restaurables") }
        return parts.joined(separator: " ; ") + "."
    }

    static func cleanSummary(_ r: CleanResult) -> String {
        let perm = r.succeeded.filter { $0.trashedPath == nil }.count
        let trashed = r.succeeded.count - perm
        var parts: [String] = []
        if perm > 0 { parts.append("\(perm) déchet(s) technique(s) supprimé(s)") }
        if trashed > 0 { parts.append("\(trashed) élément(s) déplacé(s) vers la Corbeille") }
        return parts.joined(separator: ", ")
    }

    /// Annule la dernière opération en restaurant depuis la Corbeille.
    func undoLast() {
        guard let result = lastResult else { return }
        var restored: [TrashRecord] = []
        var failures: [String] = []
        for r in result.succeeded where r.trashedPath != nil {
            do { try TrashService.restore(r); restored.append(r) }
            catch { failures.append("\((r.originalPath as NSString).lastPathComponent) : \(error.localizedDescription)") }
        }
        if !restored.isEmpty {
            activity.log(.init(kind: .restore, module: module, summary: "\(restored.count) élément(s) restauré(s)",
                               bytes: restored.reduce(0) { $0 + $1.size }, records: restored))
        }
        lastResult = nil
        errorMessage = failures.isEmpty ? nil : "Certains éléments n'ont pas pu être restaurés :\n" + failures.joined(separator: "\n")
        phase = items.isEmpty ? .idle : .results
    }
}

@MainActor
final class ActivityModel: ObservableObject {
    @Published private(set) var entries: [ActivityEntry] = []
    @Published private(set) var totalCleaned: Int64 = 0
    let store: ActivityStore

    init(store: ActivityStore = ActivityStore()) {
        self.store = store
        Task { await reload() }
    }

    func reload() async {
        entries = await store.all()
        totalCleaned = await store.totalCleanedBytes()
    }

    func log(_ entry: ActivityEntry) {
        Task {
            try? await store.append(entry)
            await reload()
        }
    }

    var lastScan: ActivityEntry? { entries.first { $0.kind == .scan } }
}

/// État global de l'application.
@MainActor
final class AppState: ObservableObject {
    @Published var selection: AppSection = .smartCare {
        didSet { if selection != fromTools { fromTools = nil } }
    }
    /// Module ouvert depuis une tuile de « Mes outils » : « Retour » ramène alors à la grille des outils.
    @Published var fromTools: AppSection?
    @Published var native: NativeProtectionStatus?
    @Published var persistence: [PersistenceItem] = []
    @Published var smartCareDone = false

    let metrics = LiveMetrics()
    let access = AccessModel()
    let activity = ActivityModel()
    let policy = SafetyPolicy.standard()
    lazy var trash = TrashService(policy: policy)
    lazy var cleanup = ScanSession(module: "Nettoyage", trash: trash, activity: activity)
    lazy var clutter = ScanSession(module: "Mes fichiers inutiles", trash: trash, activity: activity)
    lazy var apps = AppsModel(trash: trash, activity: activity)
    lazy var telescope = TelescopeModel(policy: policy, trash: trash, activity: activity)
    lazy var cloud = CloudModel(activity: activity)
    lazy var tools = ToolsModel(trash: trash, activity: activity)
    lazy var performance = PerformanceModel(activity: activity)
    lazy var malware = MalwareModel(policy: policy, activity: activity)
    lazy var smartCare = SmartCareModel(app: self)
    lazy var advanced = AdvancedChecksModel()
    lazy var permissions = PermissionsModel()
    @Published var protectionPage = ProtectionPage.intro
    lazy var sentinel = TrashSentinel(trash: trash, activity: activity)
    let healthWatcher = HealthWatcher()

    init() {
        Task { @MainActor in
            self.sentinel.onUninstall = { [weak self] a, items in
                guard let self else { return }
                self.selection = .applications
                self.apps.openTrashed(a, leftovers: items)
                WindowOpener.show()
            }
            self.sentinel.apply()
            self.healthWatcher.apply()
            SystemCommand.privilegedProvider = { argv in await PrivilegedHelperClient.run(argv) }
            PrivilegedHelperManager.shared.refresh()
            _ = self.malware   // lance l'installation de ClamAV et la mise à jour des signatures dès le démarrage
        }
        Task { await refreshSecurity() }
        Task { @MainActor in self.malware.start() }
        urlObserver = NotificationCenter.default.addObserver(forName: .macSpruceOpenURL, object: nil, queue: .main) { [weak self] n in
            guard let urls = n.object as? [URL] else { return }
            Task { @MainActor in urls.forEach { self?.handle($0) } }
        }
    }

    private var urlObserver: NSObjectProtocol?

    /// Liens macspruce:// (extension Finder, app Raccourcis, « Ouvrir des URL »). Les analyses ne démarrent
    /// que sur demande explicite de l'utilisateur (clic dans le Finder ou raccourci qu'il a lui-même créé).
    ///   macspruce://open?section=cleanup|protection|performance|applications|clutter|telescope|cloud|tools|activity
    ///   macspruce://scan?path=/chemin  (analyse antivirus d'un fichier ou dossier ; sans chemin : analyse rapide)
    ///   macspruce://uninstall?path=/Applications/Nom.app
    func handle(_ url: URL) {
        guard url.scheme == "macspruce", let host = url.host else { return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let paths = q.filter { $0.name == "path" }.compactMap(\.value).filter { $0.hasPrefix("/") }
        WindowOpener.show()
        switch host {
        case "open":
            if let s = q.first(where: { $0.name == "section" })?.value, let sec = AppSection(rawValue: s) { selection = sec }
        case "scan":
            selection = .protection
            if paths.isEmpty { malware.scan(quick: true) } else { malware.scan(only: paths.map { URL(fileURLWithPath: $0) }) }
        case "uninstall":
            selection = .applications
            if let p = paths.first { apps.openForUninstall(URL(fileURLWithPath: p)) }
        default: break
        }
    }

    func refreshSecurity() async {
        native = await SecurityStatus.native()
        persistence = await Task.detached(priority: .utility) { SecurityStatus.persistenceItems() }.value
    }

    var brokenLaunchItems: [PersistenceItem] { persistence.filter { $0.program != nil && !$0.programExists } }

    var health: HealthReport {
        HealthReport(disk: metrics.disk, memory: metrics.memory,
                     junkBytes: cleanup.lastScanDate == nil ? nil : cleanup.totalBytes,
                     native: native, brokenLaunchItems: brokenLaunchItems.count)
    }

    func runJunkScan(auto: Bool = false) {
        let policy = self.policy
        cleanup.start(autoClean: auto) { report in
            let scanner = JunkScanner(policy: policy)
            let counter = StepCounter()
            let cats: [CleanupCategory] = [.userCaches, .userLogs, .temporaryFiles, .developerJunk] + (auto ? [] : [.projectJunk])
            for c in cats { report("Préparation de l'analyse…", step: ScanStep(id: "\(c)", title: c.title)) }
            var items = try await scanner.scan { p in
                counter.n += 1
                report("\(p.category.title) : \(p.itemsFound) élément(s)", fraction: min(1, Double(counter.n) / 5),
                       step: ScanStep(id: "\(p.category)", title: p.category.title, bytes: p.bytesFound, done: true))
            }
            // Dossiers de projets : seulement quand l'utilisateur lance l'analyse (jamais dans l'entretien automatique).
            if !auto {
                report("Dossiers de projets…", fraction: 0.8, step: ScanStep(id: "projectJunk", title: CleanupCategory.projectJunk.title))
                let projects = (try? await ProjectJunkScanner().scan()) ?? []
                items += projects
                report("\(projects.count) dossier(s) de projet", fraction: 1,
                       step: ScanStep(id: "projectJunk", title: CleanupCategory.projectJunk.title, bytes: projects.reduce(0) { $0 + $1.size }, done: true))
            }
            return items.sorted { $0.size > $1.size }
        }
    }
}

/// Module antivirus : détection de ClamAV, signatures, analyse manuelle, quarantaine, historique.
@MainActor
final class MalwareModel: ObservableObject {
    enum Phase { case idle, scanning, done }
    @Published var installation: ClamAVInstallation?
    @Published var detecting = true
    @Published var hasSignatures = ClamAVPaths.hasSignatures()
    @Published var signatureDate = ClamAVPaths.signatureDate()
    @Published var updating = false
    @Published var phase = Phase.idle
    @Published var scanned = 0
    @Published var total = 0
    @Published var stage = ""
    @Published var startedAt: Date?
    @Published var currentFile = ""
    @Published var summary: MalwareScanSummary?
    @Published var current: [DetectionRecord] = []
    @Published var history: [DetectionRecord] = []
    @Published var message: String?

    private let store = DetectionStore()
    private let quarantineService: QuarantineService
    private let activity: ActivityModel
    private var task: Task<Void, Never>?

    init(policy: SafetyPolicy, activity: ActivityModel) {
        quarantineService = QuarantineService(policy: policy)
        self.activity = activity
        Task {
            await refresh()
            await ensureTools()
            autoUpdateSignaturesIfDue()
        }
        // Signatures : vérification toutes les heures, mise à jour si elles ont plus de 24 h (sans aucun clic).
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.autoUpdateSignaturesIfDue() }
        }
    }

    @Published var toolsMessage: String?

    /// Installe ClamAV tout seul s'il manque (paquet officiel Cisco, vérifié, dans le dossier de MacSpruce, sans Homebrew
    /// ni mot de passe).
    func ensureTools() async {
        guard installation == nil else { return }
        toolsMessage = "Installation de ClamAV en cours…"
        do {
            try await ManagedTools.installClamAV { [weak self] m in Task { @MainActor in self?.toolsMessage = m } }
            toolsMessage = nil
        } catch {
            toolsMessage = "Installation de ClamAV impossible : \(error.localizedDescription)"
        }
        await refresh()
    }

    /// Met à jour les signatures ClamAV toutes seules (serveurs officiels), si elles ont plus de 24 h ou n'existent pas.
    func autoUpdateSignaturesIfDue() {
        guard installation != nil, !updating, phase != .scanning else { return }
        if hasSignatures, let d = ClamAVPaths.signatureDate(), Date().timeIntervalSince(d) < 86_400 { return }
        updateSignatures()
    }

    var fraction: Double? { total > 0 ? min(1, Double(scanned) / Double(total)) : nil }

    var canScan: Bool { installation != nil && hasSignatures && phase != .scanning && !updating }

    func refresh() async {
        detecting = true
        installation = await ClamAVLocator.locate()
        hasSignatures = ClamAVPaths.hasSignatures()
        signatureDate = ClamAVPaths.signatureDate()
        history = await store.all()
        detecting = false
    }

    /// Charge le moteur en arrière-plan à l'ouverture de la page Protection, pour que « Analyser » démarre tout de suite.
    /// Aucune analyse n'est lancée ; le démon s'arrête seul après 20 minutes d'inactivité.
    func prewarmEngine() {
        guard let inst = installation, hasSignatures, inst.clamd != nil, phase == .idle else { return }
        Task.detached(priority: .utility) {
            _ = await ClamDaemon.shared.ensure(inst, database: ClamAVPaths.databaseDirectory, scanArchives: true)
        }
    }

    func updateSignatures() {
        guard let inst = installation, !updating else { return }
        updating = true
        message = "Téléchargement des signatures depuis les serveurs officiels de ClamAV…"
        Task {
            do {
                _ = try await ClamAVLocator.updateSignatures(inst)
                message = "Signatures à jour."
            } catch {
                message = error.localizedDescription
            }
            hasSignatures = ClamAVPaths.hasSignatures()
            signatureDate = ClamAVPaths.signatureDate()
            updating = false
        }
    }

    func scan(quick: Bool = false, only: [URL]? = nil) {
        guard canScan, let inst = installation else { return }
        var settings = ProtectionSettingsModel.shared.settings
        if quick { settings.mode = .quick }
        let plan = ScanPlanner.plan(settings)
        let scanPaths = only ?? plan.paths
        guard !scanPaths.isEmpty else { message = "Aucun emplacement à analyser avec ces réglages."; return }
        phase = .scanning
        scanned = 0
        total = 0
        startedAt = Date()
        stage = "Recherche des fichiers à analyser…"
        currentFile = ""
        message = nil
        summary = nil
        current = []
        task = Task {
            do {
                let result = try await ClamAVScanner(installation: inst, options: plan.options).scan(paths: scanPaths, progress: { [weak self] count, file in
                    Task { @MainActor in self?.scanned = count; self?.currentFile = file; self?.stage = "" }
                }, onPlan: { [weak self] n in
                    Task { @MainActor in self?.total = n; self?.stage = n == 0 ? "" : "Chargement des signatures (\(n) fichiers à analyser)…" }
                })
                summary = result
                current = result.detections.map { DetectionRecord(path: $0.path, signature: $0.signature) }
                try? await store.upsert(current)
                history = await store.all()
                activity.log(.init(kind: .scan, module: "Protection",
                                   summary: "\(result.scanned) fichier(s) analysé(s), \(result.detections.count) menace(s)", bytes: 0))
                phase = .done
            } catch is CancellationError {
                phase = .idle
            } catch {
                message = error.localizedDescription
                phase = .idle
            }
        }
    }

    // MARK: Surveillance et analyse en arrière-plan

    private var watcher: FolderWatcher?
    private var pending = Set<String>()
    private var debounce: Task<Void, Never>?
    private var bgTimer: Timer?
    private var settingsSink: AnyCancellable?
    @Published var monitoring = false

    /// Détecte le moteur puis applique les réglages de surveillance (à chaque changement de réglage).
    func start() {
        Task { await refresh() }
        settingsSink = ProtectionSettingsModel.shared.$settings.removeDuplicates().sink { [weak self] s in
            Task { @MainActor in self?.apply(s) }
        }
    }

    private func apply(_ s: ProtectionSettings) {
        if s.realTimeMonitoring || s.backgroundDetection { Self.requestNotificationAuthorization() }
        watcher?.stop(); watcher = nil
        if s.realTimeMonitoring {
            let fm = FileManager.default
            let dirs = [fm.urls(for: .downloadsDirectory, in: .userDomainMask).first, fm.urls(for: .desktopDirectory, in: .userDomainMask).first]
                .compactMap { $0?.path }
            watcher = FolderWatcher(paths: dirs) { [weak self] paths in
                Task { @MainActor in self?.enqueue(paths) }
            }
            watcher?.start()
        }
        monitoring = watcher != nil
        bgTimer?.invalidate(); bgTimer = nil
        if s.backgroundDetection {
            bgTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.backgroundScanIfDue() }
            }
            backgroundScanIfDue()
        }
    }

    private static let transient: Set<String> = ["crdownload", "download", "part", "partial", "tmp", "opdownload"]

    private func enqueue(_ paths: [String]) {
        for p in paths {
            let url = URL(fileURLWithPath: p)
            if Self.transient.contains(url.pathExtension.lowercased()) || url.lastPathComponent.hasPrefix(".") { continue }
            pending.insert(p)
        }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.scanPending()
        }
    }

    private func scanPending() async {
        let batch = pending; pending = []
        guard !batch.isEmpty else { return }
        // On n'analyse que les fichiers ordinaires dont la taille est stable (téléchargement terminé).
        func size(_ p: String) -> Int? { (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]))
            .flatMap { $0.isRegularFile == true ? $0.fileSize : nil } }
        let before = Dictionary(uniqueKeysWithValues: batch.compactMap { p in size(p).map { (p, $0) } })
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let stable = before.filter { size($0.key) == $0.value }.keys.map { URL(fileURLWithPath: $0) }
        guard !stable.isEmpty else { return }
        await yaraWatchCheck(stable)
        guard let inst = installation, hasSignatures else { return }
        var opts = ProtectionSettingsModel.shared.settings.scanOptionsForSingleFiles()
        opts.workers = 1
        await runSilent(ClamAVScanner(installation: inst, options: opts), paths: stable, label: "Surveillance")
    }

    /// Règles de scripts sur les nouveaux fichiers (après coup, sans blocage). Alerte seulement si une règle correspond.
    private func yaraWatchCheck(_ files: [URL]) async {
        let r = await ScriptRuleEngine.scan(targets: files)
        guard !r.matches.isEmpty else { return }
        activity.log(.init(kind: .scan, module: "Protection",
                           summary: "Surveillance des scripts : \(r.matches.count) fichier(s) suspect(s)", bytes: 0))
        for m in r.matches.prefix(3) {
            Self.notify(title: "Fichier suspect (script)", body: "\((m.path as NSString).lastPathComponent) : \(m.explanation) Ouvrez MacSpruce › Protection › Contrôles avancés.")
        }
    }

    private func backgroundScanIfDue() {
        let key = "lastBackgroundScan"
        let last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400, phase == .idle, let inst = installation, hasSignatures else { return }
        UserDefaults.standard.set(Date(), forKey: key)
        var s = ProtectionSettingsModel.shared.settings
        s.mode = .quick
        let plan = ScanPlanner.plan(s)
        Task { await runSilent(ClamAVScanner(installation: inst, options: plan.options), paths: plan.paths, label: "Analyse en arrière-plan") }
    }

    private func runSilent(_ scanner: ClamAVScanner, paths: [URL], label: String) async {
        guard let r = try? await scanner.scan(paths: paths) else { return }
        activity.log(.init(kind: .scan, module: "Protection",
                           summary: "\(label) : \(r.scanned) fichier(s) analysé(s), \(r.detections.count) menace(s)", bytes: 0))
        guard !r.detections.isEmpty else { return }
        let records = r.detections.map { DetectionRecord(path: $0.path, signature: $0.signature) }
        try? await store.upsert(records)
        history = await store.all()
        for d in r.detections { Self.notify(title: "Menace détectée", body: "\((d.path as NSString).lastPathComponent) : \(d.signature). Ouvrez MacSpruce › Protection › Historique.") }
    }

    /// Les notifications n'existent que dans une vraie application (pas quand le binaire est lancé seul, ex. rendu de l'icône).
    private static var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func requestNotificationAuthorization() {
        guard canNotify else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notify(title: String, body: String) {
        guard canNotify else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    func cancel() { task?.cancel() }

    /// Retour à l'écran d'accueil de la protection (annule une analyse en cours).
    func reset() {
        task?.cancel()
        phase = .idle; summary = nil; current = []; message = nil; scanned = 0; currentFile = ""
    }
    func dismissResults() { phase = .idle; summary = nil; current = [] }

    private func apply(_ r: DetectionRecord) async {
        try? await store.upsert([r])
        if let i = current.firstIndex(where: { $0.id == r.id }) { current[i] = r }
        history = await store.all()
    }

    /// Mise en quarantaine attendue (utilisée par les résultats des règles de scripts) ; renvoie vrai si le fichier a été déplacé.
    func quarantineNow(path: String, signature: String) async -> Bool {
        let r = DetectionRecord(path: path, signature: signature)
        do { await apply(try quarantineService.quarantine(r)); message = nil; return true }
        catch { message = error.localizedDescription; return false }
    }

    func quarantine(_ r: DetectionRecord) {
        Task {
            do { await apply(try quarantineService.quarantine(r)); message = nil }
            catch { message = error.localizedDescription }
        }
    }

    func restore(_ r: DetectionRecord) {
        Task {
            do { await apply(try quarantineService.restore(r)); message = nil }
            catch { message = error.localizedDescription }
        }
    }
}
