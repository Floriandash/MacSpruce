import Foundation

public struct LoginItem: Identifiable, Sendable, Hashable {
    public var id: String { name + "|" + path }
    public let name: String
    public let path: String
    public init(name: String, path: String) { self.name = name; self.path = path }
}

/// Éléments d'ouverture (Réglages Système › Général › Ouverture) lus et modifiés via System Events.
/// macOS demande une fois l'autorisation « Automatisation » pour piloter System Events.
public enum LoginItems {
    static let listScript = """
    tell application "System Events"
        set out to ""
        repeat with i in every login item
            set out to out & (name of i) & "|" & (path of i) & linefeed
        end repeat
        return out
    end tell
    """

    public static func parse(_ output: String) -> [LoginItem] {
        output.components(separatedBy: "\n").compactMap { line in
            guard let bar = line.lastIndex(of: "|") else { return nil }
            let name = String(line[..<bar]).trimmingCharacters(in: .whitespaces)
            let path = String(line[line.index(after: bar)...]).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : LoginItem(name: name, path: path)
        }
    }

    public struct LoadResult: Sendable { public let items: [LoginItem]; public let error: String? }

    public static func list(executor: ((String, [String]) -> (String, String, Int32))? = nil) -> LoadResult {
        let (out, err, status) = (executor ?? ScriptRuleEngine.runFull)("/usr/bin/osascript", ["-e", listScript])
        guard status == 0 else {
            let msg = err.contains("-1743") || err.lowercased().contains("not authorized")
                ? "macOS n'a pas autorisé MacSpruce à lire les éléments d'ouverture (Réglages Système › Confidentialité › Automatisation)."
                : "Lecture impossible : \(err.prefix(160))"
            return LoadResult(items: [], error: msg)
        }
        return LoadResult(items: parse(out), error: nil)
    }

    /// Les noms contenant des guillemets ou des antislashs sont refusés (pas d'injection dans le script).
    static func safe(_ s: String) -> Bool { !s.contains("\"") && !s.contains("\\") && !s.contains("\n") }

    public static func remove(_ item: LoginItem, executor: ((String, [String]) -> (String, String, Int32))? = nil) -> Bool {
        guard safe(item.name) else { return false }
        let script = "tell application \"System Events\" to delete (every login item whose name is \"\(item.name)\")"
        return (executor ?? ScriptRuleEngine.runFull)("/usr/bin/osascript", ["-e", script]).2 == 0
    }

    public static func restore(_ item: LoginItem, executor: ((String, [String]) -> (String, String, Int32))? = nil) -> Bool {
        guard safe(item.name), safe(item.path) else { return false }
        let script = "tell application \"System Events\" to make login item at end with properties {path:\"\(item.path)\", hidden:false}"
        return (executor ?? ScriptRuleEngine.runFull)("/usr/bin/osascript", ["-e", script]).2 == 0
    }
}
