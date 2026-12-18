import SwiftUI
import MacSpruceCore

/// Entretien intelligent : orchestre l'analyse des modules (Nettoyage, Protection, Performances, Applications, Doublons)
/// puis exécute les tâches choisies. Aucune suppression sans passer par les mêmes règles de sécurité que les modules.
@MainActor
final class SmartCareModel: ObservableObject {
    enum Phase { case idle, scanning, ready, executing, done }
    enum Status { case pending, working, ready, done, unavailable }
    enum Kind: String, CaseIterable, Identifiable {
        case cleanup, protection, performance, applications, clutter
        var id: String { rawValue }
        var section: AppSection {
            switch self {
            case .cleanup: return .cleanup
            case .protection: return .protection
            case .performance: return .performance
            case .applications: return .applications
            case .clutter: return .clutter
            }
        }
        var title: String {
            switch self {
            case .cleanup: return "Nettoyage"
            case .protection: return "Protection"
            case .performance: return "Performances"
            case .applications: return "Applications"
            case .clutter: return "Doublons"
            }
        }
        /// Tâches réellement exécutées par « Exécuter » (les autres sont à examiner dans leur module).
        var runnable: Bool { self == .cleanup || self == .performance }
    }
    struct Card {
        var status = Status.pending
        var headline = ""
        var detail = ""
        var included = false
        var steps: [ScanStep] = []
    }

    @Published var phase = Phase.idle
    @Published var cards: [Kind: Card] = [:]
    @Published var current: Kind?
    @Published var startedAt: Date?

    private unowned let app: AppState
    private var task: Task<Void, Never>?

    init(app: AppState) { self.app = app }

    // MARK: Progression globale

    var fraction: Double? {
        switch phase {
        case .scanning:
            let finished = cards.values.filter { $0.status == .ready || $0.status == .done || $0.status == .unavailable }.count
            return min(1, (Double(finished) + (current == nil ? 0 : 0.5)) / Double(Kind.allCases.count))
        case .executing:
            let chosen = cards.filter { $0.value.included }
            guard !chosen.isEmpty else { return nil }
            let done = chosen.filter { $0.value.status == .done }.count
            return min(1, (Double(done) + (current == nil ? 0 : 0.5)) / Double(chosen.count))
        default: return nil
        }
    }

    var canExecute: Bool { cards.values.contains { $0.included } }

    // MARK: Actions

    func run() {
        guard phase == .idle || phase == .done || phase == .ready else { return }
        cancelWork()
        cards = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, Card()) })
        phase = .scanning
        startedAt = Date()
        task = Task { [weak self] in await self?.scanAll() }
    }

    func execute() {
        guard phase == .ready else { return }
        guard canExecute else { finish(); return }
        phase = .executing
        startedAt = Date()
        task = Task { [weak self] in await self?.runAll() }
    }

    func stop() {
        cancelWork()
        phase = .idle
        cards = [:]
        current = nil
    }

    func reset() {
        cancelWork()
        phase = .idle
        cards = [:]
        current = nil
        app.cleanup.reset()
        if app.malware.phase != .idle { app.malware.reset() }
    }

    func toggle(_ kind: Kind) { cards[kind]?.included.toggle() }

    /// Ouvre le module correspondant à la carte.
    func open(_ kind: Kind) {
        switch kind {
        case .performance: app.performance.page = .tasks
        case .applications: app.apps.page = app.apps.visibleUpdates.isEmpty ? .home : .updates
        case .clutter: app.selection = .tools; return
        default: break
        }
        app.selection = kind.section
    }

    private func cancelWork() {
        task?.cancel(); task = nil
        app.cleanup.cancel()
        app.malware.cancel()
        app.tools.cancelDuplicates()
    }

    private func finish() {
        for k in Kind.allCases where cards[k]?.status == .ready || cards[k]?.status == .working { cards[k]?.status = .done }
        current = nil
        phase = .done
    }

    /// Attend la fin d'une opération d'un module (interrogation courte : les modèles restent propriétaires de leur état).
    private func wait(while busy: () -> Bool, tick: () -> Void = {}) async -> Bool {
        while busy() {
            tick()
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return false }
        }
        tick()
        return !Task.isCancelled
    }

    // MARK: Analyse

    private func scanAll() async {
        // 1. Nettoyage
        current = .cleanup; cards[.cleanup]?.status = .working
        app.runJunkScan()
        guard await wait(while: { app.cleanup.phase == .scanning }, tick: { cards[.cleanup]?.steps = app.cleanup.steps }) else { return }
        if app.cleanup.phase == .results {
            let junk = app.cleanup.items.filter { $0.isRecommended && $0.context == .junk }
            let bytes = junk.reduce(Int64(0)) { $0 + $1.size }
            app.cleanup.selection = Set(junk.map(\.id))
            cards[.cleanup]?.status = .ready
            cards[.cleanup]?.headline = bytes > 0 ? "\(Fmt.bytes(bytes)) de fichiers inutiles" : "Rien à nettoyer"
            cards[.cleanup]?.detail = bytes > 0 ? "à nettoyer" : ""
            cards[.cleanup]?.included = bytes > 0
        } else {
            cards[.cleanup]?.status = .unavailable
            cards[.cleanup]?.headline = "Analyse impossible"
        }

        // 2. Protection (analyse rapide, sans toucher à vos réglages)
        current = .protection; cards[.protection]?.status = .working
        if app.malware.canScan {
            app.malware.scan(quick: true)
            guard await wait(while: { app.malware.phase == .scanning }, tick: {
                let m = app.malware
                cards[.protection]?.detail = m.total > 0 ? "\(m.scanned) / \(m.total) fichiers" : (m.stage.isEmpty ? "\(m.scanned) fichiers" : m.stage)
            }) else { return }
            let n = app.malware.current.count
            cards[.protection]?.status = .ready
            cards[.protection]?.headline = n == 0 ? "Aucune menace" : "\(n) menace(s) détectée(s)"
            cards[.protection]?.detail = n == 0 ? "Analyse rapide terminée" : "à examiner dans Protection"
        } else {
            cards[.protection]?.status = .unavailable
            cards[.protection]?.headline = "Antivirus non prêt"
            cards[.protection]?.detail = app.malware.installation == nil ? "ClamAV n'est pas installé" : "Signatures à télécharger"
        }

        // 3. Performances (tâches recommandées, instantané)
        current = .performance; cards[.performance]?.status = .working
        let tasks = app.performance.recommended(pressure: app.metrics.memory?.pressure)
        cards[.performance]?.steps = tasks.map { ScanStep(id: $0.id, title: $0.title) }
        cards[.performance]?.status = .ready
        cards[.performance]?.headline = tasks.isEmpty ? "Aucune tâche" : "\(tasks.count) tâche(s)"
        cards[.performance]?.detail = tasks.isEmpty ? "" : "à exécuter"
        cards[.performance]?.included = !tasks.isEmpty

        // 4. Applications (mises à jour disponibles)
        current = .applications; cards[.applications]?.status = .working
        app.apps.analyze()
        guard await wait(while: { app.apps.analyzing || app.apps.loading }) else { return }
        let updates = app.apps.visibleUpdates.count
        cards[.applications]?.status = .ready
        cards[.applications]?.headline = updates == 0 ? "Applications à jour" : "\(updates) mise(s) à jour"
        cards[.applications]?.detail = updates == 0 ? "" : "disponible(s)"

        // 5. Doublons dans Téléchargements
        current = .clutter; cards[.clutter]?.status = .working
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        app.tools.dupFolder = downloads
        app.tools.scanDuplicates()
        guard await wait(while: { app.tools.dupBusy }, tick: { cards[.clutter]?.detail = app.tools.dupProgress }) else { return }
        let groups = app.tools.dupGroups
        let wasted = groups.reduce(Int64(0)) { $0 + $1.wastedBytes }
        cards[.clutter]?.status = .ready
        cards[.clutter]?.headline = groups.isEmpty ? "Aucun doublon" : "\(groups.count) doublon(s)"
        cards[.clutter]?.detail = groups.isEmpty ? "dans Téléchargements" : "\(Fmt.bytes(wasted)) dans Téléchargements"

        current = nil
        phase = .ready
    }

    // MARK: Exécution

    private func runAll() async {
        if cards[.cleanup]?.included == true {
            current = .cleanup; cards[.cleanup]?.status = .working
            app.cleanup.cleanSelected()
            guard await wait(while: { app.cleanup.phase == .cleaning }) else { return }
            let r = app.cleanup.lastResult
            cards[.cleanup]?.status = .done
            cards[.cleanup]?.headline = "\(Fmt.bytes(r?.totalBytes ?? 0)) libérés"
            cards[.cleanup]?.detail = (r?.failures.isEmpty ?? true) ? "Nettoyés" : "\(r?.failures.count ?? 0) élément(s) ignoré(s)"
        }
        if cards[.performance]?.included == true {
            current = .performance; cards[.performance]?.status = .working
            app.performance.selectRecommended(pressure: app.metrics.memory?.pressure)
            app.performance.runSelected()
            guard await wait(while: { app.performance.running }, tick: {
                let o = app.performance.outcomes
                if var steps = cards[.performance]?.steps {
                    for i in steps.indices where o[steps[i].id] != nil { steps[i].done = true }
                    cards[.performance]?.steps = steps
                }
            }) else { return }
            let o = app.performance.outcomes
            let ok = o.values.filter(\.success).count
            let failed = o.count - ok
            cards[.performance]?.status = .done
            cards[.performance]?.headline = "\(ok) tâche(s) exécutée(s)"
            cards[.performance]?.detail = failed > 0 ? "\(failed) échec(s)" : "OK"
        }
        finish()
    }
}
