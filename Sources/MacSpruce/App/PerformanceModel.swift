import SwiftUI
import MacSpruceCore

/// Entretien et éléments d'arrière-plan, gérés dans l'application.
@MainActor
final class PerformanceModel: ObservableObject {
    enum Page { case home, tasks, login, items, monitor }
    @Published var page = Page.home
    @Published var analyzed = false
    @Published var analyzing = false
    @Published var loginItems: [LoginItem] = []
    @Published var loginSelection: Set<String> = []
    @Published var loginRemoved: [LoginItem] = []
    @Published var loginMessage: String?
    @Published var selectedTasks: Set<String> = []
    @Published var outcomes: [String: MaintenanceOutcome] = [:]
    @Published var running = false
    @Published var selectedItems: Set<String> = []
    @Published var disabled: [TrashRecord] = []
    @Published var itemMessage: String?

    private let runner = MaintenanceRunner()
    private let manager = LaunchItemManager()
    private let activity: ActivityModel

    init(activity: ActivityModel) { self.activity = activity }

    /// Analyse sur demande : éléments d'arrière-plan, éléments d'ouverture. Les tâches recommandées se calculent instantanément.
    func analyze(refresh: @escaping () async -> Void) {
        guard !analyzing else { return }
        analyzing = true
        Task {
            await refresh()
            let r = await Task.detached(priority: .utility) { LoginItems.list() }.value
            loginItems = r.items; loginMessage = r.error
            analyzed = true; analyzing = false
        }
    }

    func resetAll() {
        page = .home; analyzed = false; analyzing = false
        loginItems = []; loginSelection = []; loginMessage = nil; itemMessage = nil; selectedTasks = []; selectedItems = []
    }

    func removeLoginSelected() {
        let targets = loginItems.filter { loginSelection.contains($0.id) }
        Task {
            let done = await Task.detached { targets.filter { LoginItems.remove($0) } }.value
            loginRemoved += done
            loginItems.removeAll { i in done.contains(i) }
            loginSelection = []
            loginMessage = "\(done.count) élément(s) d'ouverture retiré(s)" + (done.count < targets.count ? ", \(targets.count - done.count) échec(s)." : ". Vous pouvez les rétablir ci-dessous.")
            if !done.isEmpty {
                activity.log(ActivityEntry(kind: .clean, module: "Performances", summary: "\(done.count) élément(s) d'ouverture retiré(s)", bytes: 0))
            }
        }
    }

    func restoreLogin(_ item: LoginItem) {
        Task {
            let ok = await Task.detached { LoginItems.restore(item) }.value
            if ok { loginRemoved.removeAll { $0 == item }; loginItems.append(item) }
            else { loginMessage = "Impossible de rétablir « \(item.name) »." }
        }
    }

    func recommended(pressure: Double?) -> [MaintenanceTask] { MaintenanceTask.recommended(memoryPressure: pressure) }

    func selectRecommended(pressure: Double?) {
        selectedTasks = Set(recommended(pressure: pressure).map(\.id))
    }

    func runSelected() {
        let tasks = MaintenanceTask.catalog.filter { selectedTasks.contains($0.id) }
        guard !tasks.isEmpty, !running else { return }
        running = true
        outcomes = [:]
        Task {
            var ok = 0
            for t in tasks {
                let o = await runner.run(t)
                outcomes[t.id] = o
                if o.success { ok += 1 }
            }
            running = false
            activity.log(ActivityEntry(kind: .clean, module: "Performances",
                                       summary: "Tâches d'entretien : \(ok) réussie(s) sur \(tasks.count)", bytes: 0))
        }
    }

    func requiresAdmin(_ i: PersistenceItem) -> Bool { manager.requiresAdmin(i) }

    func isManageable(_ i: PersistenceItem) -> Bool { (try? manager.check(i)) != nil }

    func disableSelected(from items: [PersistenceItem], refresh: @escaping () async -> Void) {
        let targets = items.filter { selectedItems.contains($0.id) && isManageable($0) }
        Task {
            var done = 0, failed = 0
            for i in targets {
                do { disabled.append(try await manager.disable(i)); done += 1 } catch { failed += 1 }
            }
            selectedItems = []
            itemMessage = "\(done) élément(s) désactivé(s) et placé(s) dans la Corbeille" + (failed > 0 ? ", \(failed) échec(s)." : ".")
            if done > 0 {
                activity.log(ActivityEntry(kind: .clean, module: "Performances",
                                           summary: "\(done) élément(s) d'arrière-plan désactivé(s)", bytes: 0,
                                           records: Array(disabled.suffix(done))))
            }
            await refresh()
        }
    }

    func restore(_ r: TrashRecord, refresh: @escaping () async -> Void) {
        Task {
            do {
                try await manager.restore(r)
                disabled.removeAll { $0 == r }
                itemMessage = "Élément restauré et relancé."
            } catch { itemMessage = error.localizedDescription }
            await refresh()
        }
    }
}
