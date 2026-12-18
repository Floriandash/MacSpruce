import Foundation
import HelperKit

/// Assistant d'administration de MacSpruce (démon lancé par launchd, une seule autorisation dans Réglages Système).
/// Il n'accepte que des connexions de MacSpruce signé avec le même certificat, et que les commandes de la liste fermée.
final class Delegate: NSObject, NSXPCListenerDelegate, MacSpruceHelperProtocol {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        guard let hash = CodeSigningIdentity.selfLeafHash() else { return false }   // signature ad hoc : refus
        c.setCodeSigningRequirement("identifier \"\(HelperConstants.appIdentifier)\" and certificate leaf = H\"\(hash)\"")
        c.exportedInterface = NSXPCInterface(with: MacSpruceHelperProtocol.self)
        c.exportedObject = self
        c.resume()
        return true
    }

    func version(reply: @escaping (Int) -> Void) { reply(HelperConstants.version) }

    func run(_ argv: [String], reply: @escaping (Int32, String) -> Void) {
        guard PrivilegedWhitelist.isAllowed(argv) else { reply(-1, "Commande non autorisée."); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0]); p.arguments = Array(argv.dropFirst())
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { reply(-1, error.localizedDescription); return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        reply(p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

let delegate = Delegate()
let listener = NSXPCListener(machServiceName: HelperConstants.machService)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
