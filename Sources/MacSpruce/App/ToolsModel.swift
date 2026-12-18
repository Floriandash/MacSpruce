import SwiftUI
import AppKit
import MacSpruceCore

/// État des outils : Doublons, Images similaires, Confidentialité, Pièces jointes Mail, Instantanés Time Machine.
@MainActor
final class ToolsModel: ObservableObject {
    private let trash: TrashService
    private let activity: ActivityModel
    init(trash: TrashService, activity: ActivityModel) { self.trash = trash; self.activity = activity }

    @Published var openTool: String?

    // MARK: Doublons
    @Published var dupFolder: URL?
    @Published var dupGroups: [DuplicateGroup] = []
    @Published var dupSelection: Set<String> = []
    @Published var dupBusy = false
    @Published var dupProgress = ""
    @Published var dupScanned = false
    @Published var dupMessage: String?
    private var dupTask: Task<Void, Never>?

    // MARK: Images similaires
    @Published var simFolder: URL?
    @Published var simGroups: [SimilarGroup] = []
    @Published var simSelection: Set<String> = []
    @Published var simBusy = false
    @Published var simProgress = ""
    @Published var simScanned = false
    @Published var simMessage: String?
    private var simTask: Task<Void, Never>?

    // MARK: Confidentialité
    @Published var privacyItems: [PrivacyItem] = []
    @Published var privacySelection: Set<String> = []
    @Published var privacyScanned = false
    @Published var privacyMessage: String?

    // MARK: Mail
    @Published var mailItems: [CleanableItem] = []
    @Published var mailSelection: Set<String> = []
    @Published var mailBusy = false
    @Published var mailScanned = false
    @Published var mailMessage: String?
    enum MailSort: String, CaseIterable { case size = "Taille", date = "Date", name = "Nom", type = "Type" }
    @Published var mailSort = MailSort.size
    @Published var mailAscending = false
    @Published var mailQuery = ""

    var visibleMail: [CleanableItem] {
        let q = mailQuery.trimmingCharacters(in: .whitespaces)
        let f = q.isEmpty ? mailItems : mailItems.filter { $0.url.lastPathComponent.localizedCaseInsensitiveContains(q) }
        let s: [CleanableItem]
        switch mailSort {
        case .size: s = f.sorted { $0.size < $1.size }
        case .date: s = f.sorted { ($0.lastModified ?? .distantPast) < ($1.lastModified ?? .distantPast) }
        case .name: s = f.sorted { $0.url.lastPathComponent.localizedCaseInsensitiveCompare($1.url.lastPathComponent) == .orderedAscending }
        case .type: s = f.sorted { ($0.url.pathExtension.lowercased(), $0.size) < ($1.url.pathExtension.lowercased(), $1.size) }
        }
        return mailAscending ? s : s.reversed()
    }

    // MARK: Time Machine
    @Published var tmDates: [String] = []
    @Published var tmSelection: Set<String> = []
    @Published var tmBusy = false
    @Published var tmScanned = false
    @Published var tmError: String?
    @Published var tmMessage: String?

    // MARK: Binaires universels
    @Published var ubApps: [UniversalApp] = []
    @Published var ubSelection: Set<String> = []
    @Published var ubBusy = false
    @Published var ubScanned = false
    @Published var ubMessage: String?
    @Published var ubStatus = ""

    // MARK: Développement (Docker / simulateurs)
    @Published var devRows: [DockerTool.Row] = []
    @Published var devError: String?
    @Published var devBusy = false
    @Published var devScanned = false
    @Published var devMessage: String?
    @Published var simSize: Int64 = 0
    @Published var pendingPrune: DockerTool.Prune?

    @Published var confirm: String?   // outil dont une suppression attend confirmation

    // MARK: - Choix de dossier

    func chooseFolder(_ title: String, start: URL?) -> URL? {
        let p = NSOpenPanel()
        p.title = title
        p.prompt = "Analyser ce dossier"
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.directoryURL = start ?? FileManager.default.homeDirectoryForCurrentUser
        return p.runModal() == .OK ? p.url : nil
    }

    // MARK: - Doublons

    func pickDuplicateFolder() { if let u = chooseFolder("Dossier à analyser pour les doublons", start: dupFolder) { dupFolder = u; scanDuplicates() } }

    func scanDuplicates() {
        guard let folder = dupFolder, !dupBusy else { return }
        dupBusy = true; dupScanned = false; dupGroups = []; dupSelection = []; dupMessage = nil; dupProgress = "Lecture du dossier…"
        dupTask = Task {
            do {
                let groups = try await Task.detached(priority: .userInitiated) {
                    try await DuplicateFinder.find(in: folder, progress: { p in Task { @MainActor in self.dupProgress = p } })
                }.value
                dupGroups = groups
                // Par défaut : on garde le plus ancien de chaque groupe, les copies sont cochées.
                dupSelection = Set(groups.flatMap { $0.files.dropFirst().map(\.id) })
            } catch { if !(error is CancellationError) { dupMessage = error.localizedDescription } }
            dupBusy = false; dupScanned = true
        }
    }
    func cancelDuplicates() { dupTask?.cancel() }

    /// Impossible de cocher tous les exemplaires d'un groupe : il en reste toujours un.
    func canToggleDup(_ g: DuplicateGroup, _ f: DuplicateFile) -> Bool {
        if !dupSelection.contains(f.id) { return g.files.filter { dupSelection.contains($0.id) }.count < g.files.count - 1 }
        return true
    }
    var dupChosen: [DuplicateFile] { dupGroups.flatMap { $0.files }.filter { dupSelection.contains($0.id) } }
    var dupChosenBytes: Int64 { dupGroups.reduce(0) { $0 + $1.size * Int64($1.files.filter { dupSelection.contains($0.id) }.count) } }

    func trashDuplicates() {
        let items = dupGroups.flatMap { g in g.files.filter { dupSelection.contains($0.id) }.map {
            CleanableItem(url: $0.url, size: g.size, category: .largeFiles, reason: "Doublon", lastModified: $0.modified, isRecommended: false, context: .userFiles) } }
        let r = trash.moveToTrash(items)
        log(r, "Doublons", "doublon(s)")
        let gone = Set(r.succeeded.map(\.originalPath))
        dupGroups = dupGroups.compactMap { g in
            let left = g.files.filter { !gone.contains($0.id) }
            return left.count > 1 ? DuplicateGroup(id: g.id, size: g.size, files: left) : nil
        }
        dupSelection.subtract(gone)
        dupMessage = summary(r)
    }

    // MARK: - Images similaires

    func pickSimilarFolder() {
        let start = simFolder ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        if let u = chooseFolder("Dossier d'images à analyser", start: start) { simFolder = u; scanSimilar() }
    }

    func scanSimilar() {
        guard let folder = simFolder, !simBusy else { return }
        simBusy = true; simScanned = false; simGroups = []; simSelection = []; simMessage = nil; simProgress = "Lecture du dossier…"
        simTask = Task {
            do {
                let groups = try await Task.detached(priority: .userInitiated) {
                    try await SimilarImageFinder.find(in: folder, progress: { p in Task { @MainActor in self.simProgress = p } })
                }.value
                simGroups = groups
                simSelection = Set(groups.flatMap { $0.images.dropFirst().map(\.id) })   // la meilleure de chaque série est conservée
            } catch { if !(error is CancellationError) { simMessage = error.localizedDescription } }
            simBusy = false; simScanned = true
        }
    }
    func cancelSimilar() { simTask?.cancel() }

    func canToggleSim(_ g: SimilarGroup, _ i: SimilarImage) -> Bool {
        if !simSelection.contains(i.id) { return g.images.filter { simSelection.contains($0.id) }.count < g.images.count - 1 }
        return true
    }
    var simChosenBytes: Int64 { simGroups.flatMap(\.images).filter { simSelection.contains($0.id) }.reduce(0) { $0 + $1.bytes } }
    var simChosenCount: Int { simGroups.flatMap(\.images).filter { simSelection.contains($0.id) }.count }

    func trashSimilar() {
        let items = simGroups.flatMap(\.images).filter { simSelection.contains($0.id) }.map {
            CleanableItem(url: $0.url, size: $0.bytes, category: .largeFiles, reason: "Image similaire", lastModified: $0.modified, isRecommended: false, context: .userFiles) }
        let r = trash.moveToTrash(items)
        log(r, "Images similaires", "image(s) similaire(s)")
        let gone = Set(r.succeeded.map(\.originalPath))
        simGroups = simGroups.compactMap { g in
            let left = g.images.filter { !gone.contains($0.id) }
            return left.count > 1 ? SimilarGroup(images: left) : nil
        }
        simSelection.subtract(gone)
        simMessage = summary(r)
    }

    // MARK: - Confidentialité

    func isRunning(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    func scanPrivacy() {
        privacyMessage = nil
        Task {
            privacyItems = await Task.detached { PrivacyScanner.scan() }.value
            privacySelection = Set(privacyItems.filter { !isRunning($0.bundleID) }.map(\.id))
            privacyScanned = true
        }
    }
    var privacyChosen: [PrivacyItem] { privacyItems.filter { privacySelection.contains($0.id) && !isRunning($0.bundleID) } }

    func cleanPrivacy() {
        let items = privacyChosen.map { CleanableItem(url: $0.url, size: $0.size, category: .userCaches, reason: "\($0.app) · \($0.kind)", lastModified: nil, isRecommended: false, context: .privacy) }
        let r = trash.dispose(items, permanent: ScanSession.autoDeleteEnabled)
        log(r, "Confidentialité", "fichier(s) de traces")
        let gone = Set(r.succeeded.map(\.originalPath))
        privacyItems.removeAll { gone.contains($0.id) }
        privacySelection.subtract(gone)
        privacyMessage = summary(r)
    }

    // MARK: - Mail

    func scanMail() {
        guard !mailBusy else { return }
        mailBusy = true; mailMessage = nil
        Task {
            mailItems = await Task.detached(priority: .userInitiated) { await MailAttachmentScanner.scan() }.value
            mailSelection = []
            mailBusy = false; mailScanned = true
        }
    }
    var mailChosen: [CleanableItem] { mailItems.filter { mailSelection.contains($0.id) } }

    func trashMail() {
        let r = trash.moveToTrash(mailChosen)
        log(r, "Pièces jointes Mail", "pièce(s) jointe(s)")
        let gone = Set(r.succeeded.map(\.originalPath))
        mailItems.removeAll { gone.contains($0.id) }
        mailSelection.subtract(gone)
        mailMessage = summary(r)
    }

    // MARK: - Time Machine

    func scanSnapshots() {
        guard !tmBusy else { return }
        tmBusy = true; tmError = nil; tmMessage = nil
        Task {
            switch await TimeMachineSnapshots.list() {
            case .success(let d): tmDates = d; tmSelection = []
            case .failure(let e): tmDates = []; tmError = e.localizedDescription
            }
            tmBusy = false; tmScanned = true
        }
    }

    func deleteSnapshots() {
        let list = tmDates.filter { tmSelection.contains($0) }
        guard !list.isEmpty, !tmBusy else { return }
        tmBusy = true
        Task {
            let r = await TimeMachineSnapshots.deleteMany(list)
            if r.status == 0 {
                activity.log(ActivityEntry(kind: .clean, module: "Instantanés Time Machine", summary: "\(list.count) instantané(s) local(aux) supprimé(s)", bytes: 0, records: []))
                tmMessage = "\(list.count) instantané(s) supprimé(s)."
            } else {
                let t = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                tmMessage = (t.contains("-128") || t.localizedCaseInsensitiveContains("canceled")) ? "Authentification annulée : rien n'a été supprimé." : "Échec : \(t.isEmpty ? "code \(r.status)" : t)"
            }
            tmBusy = false
            if r.status == 0 { tmBusy = false; scanSnapshots() }
        }
    }

    // MARK: - Binaires universels

    private func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func scanUniversal() {
        guard !ubBusy else { return }
        ubBusy = true; ubMessage = nil; ubStatus = ""
        let running = runningBundleIDs()
        Task.detached(priority: .utility) {
            let found = UniversalBinary.scan(running: running) { name in
                Task { @MainActor in self.ubStatus = name }
            }
            await MainActor.run {
                self.ubApps = found; self.ubSelection = []; self.ubBusy = false; self.ubScanned = true; self.ubStatus = ""
            }
        }
    }

    func thinSelected() {
        let list = ubApps.filter { ubSelection.contains($0.id) && $0.blocker == nil }
        guard !list.isEmpty, !ubBusy else { return }
        ubBusy = true; ubMessage = nil
        let running = runningBundleIDs()
        Task.detached(priority: .userInitiated) {
            var gained: Int64 = 0, ok: [String] = [], errs: [String] = []
            for a in list {
                await MainActor.run { self.ubStatus = a.name }
                do { gained += try UniversalBinary.thin(a, running: running); ok.append(a.name) }
                catch { errs.append("\(a.name) : \(error.localizedDescription)") }
            }
            let okF = ok, gainedF = gained, errsF = errs
            await MainActor.run {
                if !okF.isEmpty {
                    self.activity.log(ActivityEntry(kind: .clean, module: "Binaires universels", summary: "\(okF.count) application(s) allégée(s) : \(okF.joined(separator: ", "))", bytes: gainedF, records: []))
                }
                var msg = okF.isEmpty ? "" : "\(okF.count) application(s) allégée(s), environ \(ByteFormat.string(gainedF)) à récupérer. Les originaux sont dans la Corbeille : l'espace n'est libéré qu'une fois celle-ci vidée."
                if !errsF.isEmpty { msg += (msg.isEmpty ? "" : "\n") + errsF.joined(separator: "\n") }
                self.ubMessage = msg; self.ubBusy = false; self.ubStatus = ""
                self.scanUniversal()
            }
        }
    }

    // MARK: - Développement

    func scanDev() {
        guard !devBusy else { return }
        devBusy = true; devMessage = nil; devError = nil
        Task.detached(priority: .utility) {
            let df = DockerTool.usage()
            let sim = SimulatorTool.size()
            await MainActor.run {
                switch df { case .success(let r): self.devRows = r; self.devError = nil
                            case .failure(let e): self.devRows = []; self.devError = e.localizedDescription }
                self.simSize = sim; self.devBusy = false; self.devScanned = true
            }
        }
    }

    func runPrune(_ k: DockerTool.Prune) {
        guard !devBusy else { return }
        devBusy = true
        Task.detached(priority: .userInitiated) {
            let r = DockerTool.prune(k)
            await MainActor.run {
                switch r {
                case .success(let m):
                    self.devMessage = "\(k.title) : \(m)"
                    self.activity.log(ActivityEntry(kind: .clean, module: "Docker", summary: "\(k.title) nettoyé(s)", bytes: 0, records: []))
                case .failure(let e): self.devMessage = "Échec : \(e.localizedDescription)"
                }
                self.devBusy = false; self.scanDev()
            }
        }
    }

    func deleteUnavailableSimulators() {
        guard !devBusy else { return }
        devBusy = true
        Task.detached(priority: .userInitiated) {
            let r = SimulatorTool.deleteUnavailable()
            await MainActor.run {
                switch r { case .success(let m): self.devMessage = m
                           self.activity.log(ActivityEntry(kind: .clean, module: "Simulateurs Xcode", summary: "Simulateurs inutilisables supprimés", bytes: 0, records: []))
                           case .failure(let e): self.devMessage = "Échec : \(e.localizedDescription)" }
                self.devBusy = false; self.scanDev()
            }
        }
    }

    // MARK: - Utilitaires

    private func log(_ r: CleanResult, _ module: String, _ what: String) {
        let bytes = r.succeeded.reduce(0) { $0 + $1.size }
        activity.log(ActivityEntry(kind: .clean, module: module, summary: "\(r.succeeded.count) \(what) : \(ScanSession.cleanSummary(r))", bytes: bytes, records: r.succeeded))
    }
    private func summary(_ r: CleanResult) -> String {
        let bytes = r.succeeded.reduce(0) { $0 + $1.size }
        return r.failures.isEmpty
            ? "\(ByteFormat.string(bytes)) libérés. \(ScanSession.cleanSummary(r))."
            : "\(r.succeeded.count) traité(s), \(r.failures.count) refusé(s) : \(r.failures[0].reason)"
    }
}
