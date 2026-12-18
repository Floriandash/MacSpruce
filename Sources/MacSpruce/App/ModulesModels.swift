import SwiftUI
import MacSpruceCore

// MARK: - Télescope

@MainActor
final class TelescopeModel: ObservableObject {
    @Published var stack: [URL]
    @Published var nodes: [DiskNode] = []
    @Published var started = false
    @Published var loading = false
    @Published var selection: Set<String> = []
    @Published var message: String?
    @Published var confirm = false
    private var task: Task<Void, Never>?
    let policy: SafetyPolicy
    private let trash: TrashService
    private let activity: ActivityModel

    init(policy: SafetyPolicy, trash: TrashService, activity: ActivityModel) {
        self.policy = policy; self.trash = trash; self.activity = activity
        stack = [FileManager.default.homeDirectoryForCurrentUser]
    }

    var current: URL { stack.last! }
    var total: Int64 { nodes.reduce(0) { $0 + $1.size } }
    func canTrash(_ n: DiskNode) -> Bool { (try? policy.validate(n.url, context: .userFiles)) != nil }
    var chosen: [DiskNode] { nodes.filter { selection.contains($0.id) && canTrash($0) } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.size } }

    func start() { started = true; reload() }
    func reset() {
        task?.cancel()
        started = false; loading = false; nodes = []; selection = []; message = nil
        stack = [FileManager.default.homeDirectoryForCurrentUser]
    }

    func reload() {
        task?.cancel()
        loading = true
        selection = []
        let dir = current
        task = Task {
            let r = try? await Task.detached(priority: .userInitiated) { try await DiskScanner.children(of: dir) }.value
            guard !Task.isCancelled else { return }
            nodes = r ?? []
            loading = false
        }
    }

    func setRoot(_ url: URL) { stack = [url]; started = true; reload() }
    func open(_ n: DiskNode) { guard n.isDirectory else { return }; stack.append(n.url); reload() }
    func go(to index: Int) { stack = Array(stack.prefix(index + 1)); reload() }

    func trashChosen() {
        let items = chosen.map { CleanableItem(url: $0.url, size: $0.size, category: .largeFiles, reason: "Choisi dans Télescope",
                                               lastModified: nil, isRecommended: false, context: .userFiles) }
        let r = trash.moveToTrash(items)
        let bytes = r.succeeded.reduce(0) { $0 + $1.size }
        activity.log(ActivityEntry(kind: .clean, module: "Télescope",
                                   summary: "\(r.succeeded.count) élément(s) placé(s) dans la Corbeille", bytes: bytes, records: r.succeeded))
        message = r.failures.isEmpty ? "\(ByteFormat.string(bytes)) placés dans la Corbeille (restaurable)." : "Échec : \(r.failures[0].reason)"
        reload()
    }
}

// MARK: - Nettoyage cloud

enum CloudPage { case home, local, large }

@MainActor
final class CloudModel: ObservableObject {
    @Published var page = CloudPage.home
    @Published var inventory: ICloudInventory?
    @Published var providers: [CloudProvider] = []
    @Published var icloudRemaining: Int64?
    @Published var files: [CloudFile] = []
    @Published var loading = false
    @Published var scanned = false
    @Published var selection: Set<String> = []
    @Published var error: String?
    @Published var message: String?
    @Published var confirm = false
    private let activity: ActivityModel
    private var task: Task<Void, Never>?

    init(activity: ActivityModel) { self.activity = activity }

    var chosen: [CloudFile] { files.filter { selection.contains($0.id) } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    func reset() {
        task?.cancel()
        loading = false; scanned = false; inventory = nil; files = []; selection = []; error = nil; message = nil; page = .home
    }

    func scan() {
        guard !loading else { return }
        loading = true; error = nil; message = nil; selection = []
        task = Task {
            do {
                icloudRemaining = await ICloudQuota.remaining()
                inventory = try await Task.detached(priority: .userInitiated) { try await CloudScanner.inventory() }.value
                providers = try await Task.detached(priority: .userInitiated) { try await CloudScanner.providers() }.value
                files = try await Task.detached(priority: .userInitiated) { try await CloudScanner.downloadedICloudFiles() }.value
            } catch {
                self.error = error.localizedDescription
                files = []
            }
            scanned = true
            loading = false
            if error == nil {
                activity.log(ActivityEntry(kind: .scan, module: "Nettoyage cloud",
                                           summary: "\(files.count) fichier(s) iCloud téléchargé(s) sur ce Mac",
                                           bytes: files.reduce(Int64(0)) { $0 + $1.size }))
            }
        }
    }

    func evict() {
        let r = CloudEvictor().evict(chosen)
        activity.log(ActivityEntry(kind: .clean, module: "Nettoyage cloud",
                                   summary: "\(r.evicted.count) fichier(s) iCloud retiré(s) de ce Mac (toujours dans iCloud)", bytes: r.bytes))
        message = r.failures.isEmpty
            ? "\(ByteFormat.string(r.bytes)) libérés. Les fichiers restent dans iCloud et se retéléchargent à l'ouverture."
            : "\(r.evicted.count) retiré(s), \(r.failures.count) conservé(s) : \(r.failures[0].reason)"
        scan()
    }
}
