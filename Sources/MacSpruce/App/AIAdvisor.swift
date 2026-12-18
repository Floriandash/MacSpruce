import SwiftUI
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Stockage de la clé API dans le trousseau macOS (jamais dans le code, ni dans les réglages en clair).
enum SecretKeychain {
    private static let service = "fr.macspruce.secrets"
    static func load(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func save(_ key: String, _ value: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base; add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Assistant optionnel qui explique un élément du système (agent de lancement, etc.).
/// Utilise uniquement le modèle Apple sur l'appareil (macOS 26+, gratuit, rien ne quitte le Mac).
/// Désactivé par défaut. Rien ne quitte le Mac.
@MainActor
final class AIAdvisor: ObservableObject {
    static let shared = AIAdvisor()
    static let enabledKey = "aiAssistantEnabled"
    static let legacyKeyName = "gemini.apikey"

    enum Source: String { case apple = "IA sur l'appareil (Apple)" }
    @Published private(set) var cache: [String: String] = [:]
    @Published var loading: Set<String> = []

    /// Activé par défaut : modèle intégré d'Apple, sur l'appareil ; rien ne part tant que l'utilisateur ne clique pas sur « Expliquer ».
    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    init() { SecretKeychain.save(Self.legacyKeyName, "") }

    var appleAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { if case .available = SystemLanguageModel.default.availability { return true } }
        #endif
        return false
    }
    var source: Source? { appleAvailable ? .apple : nil }

    private let system = """
    Tu es un expert macOS intégré à une application de nettoyage. Tu expliques à un utilisateur non technicien un élément de lancement automatique (LaunchAgent/LaunchDaemon). \
    Réponds EXACTEMENT en français, en vouvoyant (jamais « tu »), sur 3 lignes, sans markdown, sans ligne vide, avec ces trois étiquettes exactes :
    VERDICT: <Oui | Plutôt oui | Prudence | Non> (peut-on le désactiver sans risque ?)
    QUOI: <une phrase : ce que fait cet élément et quel logiciel l'a installé>
    EFFET: <une phrase : ce qui change concrètement si on le désactive>
    Règles : le nom du logiciel se déduit de l'identifiant (ex. com.google.keystone = mise à jour automatique de Google Chrome, com.docker.vmnetd = réseau de Docker Desktop, com.microsoft.update = Microsoft AutoUpdate). \
    Un identifiant « com.<prénom>.… » ou un programme /bin/sh, /bin/bash, python situé dans le dossier de l'utilisateur est presque toujours un script créé par l'utilisateur lui-même, pas un élément macOS. \
    Ne dis « provenant de macOS » que si l'identifiant commence par com.apple. Les mises à jour automatiques et agents de synchronisation sont généralement désactivables (Oui). Les pilotes, antivirus, VPN et outils de sécurité demandent Prudence. \
    Si tu ne reconnais pas l'élément, écris VERDICT: Prudence et dis-le franchement dans QUOI sans inventer. \
    Exemple de réponse attendue :
    VERDICT: Oui
    QUOI: Mise à jour automatique de Google Chrome, installée par Google.
    EFFET: Chrome ne se mettra plus à jour tout seul ; vous devrez le faire à la main.
    """

    func explain(label: String, program: String?, scope: String) async -> String {
        let key = label
        if let c = cache[key] { return c }
        guard enabled, let source else { return "Assistant non configuré (Réglages › Assistant IA)." }
        loading.insert(key); defer { loading.remove(key) }
        let prog = program.map { $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") } ?? "non indiqué"
        let prompt = "Identifiant : \(label)\nProgramme lancé : \(prog)\nPortée : \(scope) (Utilisateur = ~/Library/LaunchAgents ; Système = /Library)"
        do {
            let text: String
            switch source {
            case .apple: text = try await appleAnswer(prompt)
            }
            let out = AIExplanation.normalize(text, label: label)
            cache[key] = out
            return out
        } catch {
            return "L'assistant n'a pas pu répondre : \(error.localizedDescription)"
        }
    }

    private func appleAnswer(_ prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let session = LanguageModelSession(instructions: system)
            return try await session.respond(to: prompt).content
        }
        #endif
        throw URLError(.unsupportedURL)
    }

}

/// Bouton « Expliquer » avec fenêtre de réponse. Aucun appel réseau tant qu'on n'a pas cliqué.
struct ExplainButton: View {
    let label: String
    let program: String?
    let scope: String
    @ObservedObject private var ai = AIAdvisor.shared
    @State private var shown = false
    @State private var answer: String?

    var body: some View {
        if ai.enabled {
            Button {
                shown = true
                if answer == nil { Task { answer = await ai.explain(label: label, program: program, scope: scope) } }
            } label: { Label("Expliquer", systemImage: "sparkles") }
            .buttonStyle(GlassButtonStyle())
            .popover(isPresented: $shown, arrowEdge: .bottom) { content }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("Généré par IA").font(.system(size: 11, weight: .semibold)).foregroundStyle(.purple)
                Text("· \(ai.source?.rawValue ?? "non configurée")").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text(label).font(.system(size: 12, weight: .semibold, design: .monospaced)).lineLimit(2)
            if let a = answer { AIExplanationView(raw: a) }
            else { HStack { ProgressView().controlSize(.small); Text("Analyse…") } }
            Text("Cette explication est produite par une IA et peut se tromper. Vérifiez avant de désactiver.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 360)
    }
}

/// Normalisation de la réponse de l'IA : toujours VERDICT / QUOI / EFFET, quel que soit le format produit par le modèle.
enum AIExplanation {
    static func localVerdict(label: String) -> String? {
        let l = label.lowercased()
        if l.hasPrefix("com.apple.") { return "Non" }
        if ["vpn", "antivirus", "security", "sentinel", "crowdstrike", "kext", "driver", "endpoint", "firewall", "littlesnitch"].contains(where: l.contains) { return "Prudence" }
        if ["update", "updater", "autoupdate", "keystone", "sparkle"].contains(where: l.contains) { return "Oui" }
        return nil
    }

    static func canonicalVerdict(_ v: String) -> String {
        let l = v.lowercased()
        if l.contains("plutôt") || l.contains("plutot") { return "Plutôt oui" }
        if l.hasPrefix("non") { return "Non" }
        if l.hasPrefix("prudence") { return "Prudence" }
        if l.hasPrefix("oui") { return "Oui" }
        return "Prudence"
    }

    static func normalize(_ raw: String, label: String) -> String {
        var fields: [String: String] = [:]
        var loose: [String] = []
        let rx = try! NSRegularExpression(pattern: #"^\s*(VERDICT|QUOI|EFFET)\s*:\s*(.*)$"#, options: [.caseInsensitive])
        for line in raw.components(separatedBy: "\n") {
            let t = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " \t-•*"))
            guard !t.isEmpty else { continue }
            let ns = t as NSString
            if let m = rx.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) {
                fields[ns.substring(with: m.range(at: 1)).uppercased()] = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            } else { loose.append(t) }
        }
        if fields["QUOI"] == nil, !loose.isEmpty { fields["QUOI"] = loose.removeFirst() }
        if fields["EFFET"] == nil, !loose.isEmpty { fields["EFFET"] = loose.removeFirst() }
        let verdict = localVerdict(label: label) ?? canonicalVerdict(fields["VERDICT"] ?? "")
        let what = fields["QUOI"] ?? "Explication indisponible."
        let effect = fields["EFFET"] ?? "Effet non précisé : vérifiez avant de désactiver."
        return "VERDICT: \(verdict)\nQUOI: \(what)\nEFFET: \(effect)"
    }
}

/// Affiche la réponse normalisée (VERDICT / QUOI / EFFET).
struct AIExplanationView: View {
    let raw: String
    private func field(_ key: String) -> String? {
        for line in raw.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.uppercased().hasPrefix(key + ":") { return String(t.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
    var body: some View {
        if let v = field("VERDICT"), let what = field("QUOI") {
            let lower = v.lowercased()
            let color: Color = lower.hasPrefix("non") ? .red : lower.hasPrefix("prudence") ? .orange : .green
            VStack(alignment: .leading, spacing: 8) {
                Text(lower.hasPrefix("non") ? "À ne pas désactiver" : lower.hasPrefix("prudence") ? "Prudence" : lower.hasPrefix("plutôt") ? "Plutôt sans risque" : "Désactivable sans risque")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(color))
                row("Qu'est-ce que c'est ?", what)
                if let e = field("EFFET") { row("Si on le désactive", e) }
            }
        } else {
            Text(raw).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func row(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Onglet de réglages « Assistant IA ».
struct AISettingsForm: View {
    @ObservedObject private var ai = AIAdvisor.shared
    @AppStorage(AIAdvisor.enabledKey) private var enabled = true

    var body: some View {
        Form {
            Toggle("Assistant IA (Apple, sur l'appareil)", isOn: $enabled)
            Text("Il explique, à votre demande, ce que sont les éléments d'arrière-plan (« Expliquer ») et s'ils peuvent être désactivés. Rien n'est envoyé tant que vous ne cliquez pas.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Source utilisée", value: ai.source?.rawValue ?? "Aucune disponible")
            if ai.appleAvailable {
                Label("Le modèle intégré à macOS est disponible : gratuit, sans clé, et rien ne quitte votre Mac.", systemImage: "checkmark.shield").font(.caption)
            } else {
                Text("Le modèle intégré à macOS n'est pas disponible sur ce Mac (macOS 26 et Apple Intelligence requis). L'assistant restera inactif.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}
