import Foundation
import MacSpruceCore

/// Contrôles avancés de Protection : audit de persistance (type KnockKnock) et règles de scripts. Lecture seule.
@MainActor
final class AdvancedChecksModel: ObservableObject {
    @Published var findings: [AuditFinding] = []
    @Published var auditRunning = false
    @Published var auditDone = false

    @Published var yaraMatches: [YaraMatch] = []
    @Published var yaraRunning = false
    @Published var yaraDone = false
    @Published var yaraStage = ""
    @Published var yaraMessage: String?
    private var yaraTask: Task<Void, Never>?

    var brewPath: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } }

    func runAudit(items: [PersistenceItem]) {
        guard !auditRunning else { return }
        auditRunning = true
        Task {
            let result = await Task.detached(priority: .utility) { PersistenceAudit.run(items: items) }.value
            findings = result
            auditRunning = false
            auditDone = true
        }
    }

    func runYara() {
        guard !yaraRunning else { return }
        yaraRunning = true; yaraDone = false; yaraMessage = nil; yaraMatches = []
        yaraTask = Task {
            defer { yaraRunning = false; yaraStage = "" }
            let targets = ScriptRuleEngine.defaultTargets()
            let result = await ScriptRuleEngine.scan(targets: targets) { t in
                Task { @MainActor [weak self] in self?.yaraStage = "Analyse de \(t.path)…" }
            }
            yaraMatches = result.matches.sorted { ($0.risk, $1.path) > ($1.risk, $0.path) }
            yaraDone = !Task.isCancelled
        }
    }

    func cancelYara() { yaraTask?.cancel() }

    @Published var ignoredCount = YaraIgnoreList().all().count

    func ignore(_ m: YaraMatch) {
        YaraIgnoreList().add(m.path)
        yaraMatches.removeAll { $0.path == m.path }
        ignoredCount = YaraIgnoreList().all().count
    }

    func clearIgnored() { YaraIgnoreList().clear(); ignoredCount = 0 }

    func quarantine(_ m: YaraMatch, using malware: MalwareModel) {
        Task {
            if await malware.quarantineNow(path: m.path, signature: m.rule) {
                yaraMatches.removeAll { $0.path == m.path }
                yaraMessage = "« \((m.path as NSString).lastPathComponent) » placé en quarantaine (restaurable depuis l'historique de Protection)."
            } else {
                yaraMessage = malware.message ?? "Mise en quarantaine impossible."
            }
        }
    }
}
