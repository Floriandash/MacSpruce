import Foundation
import ServiceManagement
import AppKit
import HelperKit
import MacSpruceCore

/// Assistant d'administration : une seule autorisation (Réglages Système › Éléments de connexion), puis plus de mot de passe
/// pour la liste fermée de commandes (cache DNS, mémoire, Spotlight, instantanés Time Machine).
/// Sans lui, MacSpruce continue d'utiliser la fenêtre d'authentification de macOS.
@MainActor
final class PrivilegedHelperManager: ObservableObject {
    static let shared = PrivilegedHelperManager()
    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published var message: String?

    private var service: SMAppService { SMAppService.daemon(plistName: HelperConstants.plistName) }
    /// Vrai si l'app est signée avec un certificat (l'assistant refuse tout appelant signé « ad hoc »).
    var canRun: Bool { CodeSigningIdentity.selfLeafHash() != nil && Bundle.main.bundleURL.pathExtension == "app" }

    func refresh() { status = service.status }

    var label: String {
        switch status {
        case .enabled: "Activé : plus de mot de passe pour ces commandes."
        case .requiresApproval: "À approuver dans Réglages Système › Éléments de connexion."
        case .notRegistered: "Non activé : le mot de passe est demandé à chaque fois."
        case .notFound: "Assistant introuvable dans cette copie de MacSpruce."
        @unknown default: "État inconnu."
        }
    }

    func enable() {
        guard canRun else { message = "Cette copie n'est pas signée avec un certificat (signature ad hoc) : activation impossible."; return }
        do {
            try service.register()
            message = nil
        } catch {
            message = "Activation impossible : \(error.localizedDescription)"
        }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func disable() {
        do { try service.unregister(); message = nil } catch { message = error.localizedDescription }
        refresh()
    }
}

private final class OnceBox: @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    func once(_ body: () -> Void) { lock.lock(); let first = !done; done = true; lock.unlock(); if first { body() } }
}

enum PrivilegedHelperClient {
    /// Exécute une commande de la liste fermée via l'assistant ; nil si l'assistant n'est pas actif ou injoignable.
    static func run(_ argv: [String]) async -> CommandResult? {
        guard PrivilegedWhitelist.isAllowed(argv), SMAppService.daemon(plistName: HelperConstants.plistName).status == .enabled,
              let hash = CodeSigningIdentity.selfLeafHash() else { return nil }
        let conn = NSXPCConnection(machServiceName: HelperConstants.machService, options: .privileged)
        conn.remoteObjectInterface = NSXPCInterface(with: MacSpruceHelperProtocol.self)
        conn.setCodeSigningRequirement("identifier \"\(HelperConstants.machService)\" and certificate leaf = H\"\(hash)\"")
        conn.resume()
        defer { conn.invalidate() }
        return await withCheckedContinuation { (cont: CheckedContinuation<CommandResult?, Never>) in
            let box = OnceBox()
            let proxy = conn.remoteObjectProxyWithErrorHandler { _ in box.once { cont.resume(returning: nil) } } as? MacSpruceHelperProtocol
            guard let proxy else { box.once { cont.resume(returning: nil) }; return }
            proxy.run(argv) { status, out in box.once { cont.resume(returning: CommandResult(status: status, output: out)) } }
        }
    }
}
