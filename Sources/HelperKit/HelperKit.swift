import Foundation
import Security
import CryptoKit

/// Protocole XPC entre MacSpruce et son assistant d'administration (installé une seule fois, sans compte développeur).
@objc public protocol MacSpruceHelperProtocol {
    func run(_ argv: [String], reply: @escaping (Int32, String) -> Void)
    func version(reply: @escaping (Int) -> Void)
}

public enum HelperConstants {
    public static let machService = "io.github.floriandash.MacSpruce.helper"
    public static let plistName = "io.github.floriandash.MacSpruce.helper.plist"
    public static let appIdentifier = "io.github.floriandash.MacSpruce"
    public static let version = 1
}

/// Liste fermée des seules commandes que l'assistant accepte d'exécuter en tant qu'administrateur.
public enum PrivilegedWhitelist {
    public static func isValidSnapshotDate(_ s: String) -> Bool {
        s.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}$"#, options: .regularExpression) != nil
    }
    public static func isAllowed(_ argv: [String]) -> Bool {
        switch argv {
        case ["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"],
             ["/usr/sbin/purge"], ["/usr/bin/mdutil", "-E", "/"]:
            return true
        default:
            return argv.count == 3 && argv[0] == "/usr/bin/tmutil" && argv[1] == "deletelocalsnapshots" && isValidSnapshotDate(argv[2])
        }
    }
}

public enum CodeSigningIdentity {
    /// Empreinte SHA-1 du certificat feuille avec lequel ce programme est signé (nil si signature ad hoc).
    public static func selfLeafHash() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else { return nil }
        let data = SecCertificateCopyData(leaf) as Data
        return Insecure.SHA1.hash(data: data).map { String(format: "%02X", $0) }.joined()
    }
}
