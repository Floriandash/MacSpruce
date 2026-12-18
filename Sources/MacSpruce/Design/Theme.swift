import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Palette propre à chaque module : identité MacSpruce (teintes originales, dégradés lumineux).
struct Palette {
    let deep: Color      // fond, partie sombre
    let base: Color      // fond, partie principale
    let accent: Color    // lueurs, illustration
    let glow: Color      // halo et bouton
}

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case smartCare, cleanup, protection, performance, applications, clutter, telescope, cloud, tools, activity

    var id: String { rawValue }

    static let primary: [AppSection] = [.smartCare, .cleanup, .protection, .performance, .applications,
                                        .clutter, .telescope, .cloud]
    static let secondary: [AppSection] = [.tools, .activity]

    var title: String {
        switch self {
        case .smartCare: "Entretien intelligent"
        case .cleanup: "Nettoyage"
        case .protection: "Protection"
        case .performance: "Performances"
        case .applications: "Applications"
        case .clutter: "Mes fichiers inutiles"
        case .telescope: "Télescope"
        case .cloud: "Nettoyage cloud"
        case .tools: "Mes outils"
        case .activity: "Mon activité"
        }
    }

    var headline: String {
        switch self {
        case .clutter: "Mes fichiers\ninutiles"
        case .cleanup: "Fichiers inutiles\ndu système"
        default: title
        }
    }

    var subtitle: String {
        switch self {
        case .smartCare: "Nettoie automatiquement caches, journaux et fichiers temporaires. Vos fichiers personnels ne sont jamais touchés."
        case .cleanup: "Repérez caches, journaux et fichiers temporaires, puis choisissez vous-même quoi envoyer à la Corbeille."
        case .protection: "Vérifiez les protections de macOS et inspectez les éléments qui se lancent automatiquement."
        case .performance: "Profitez d'un Mac au top de sa forme en suivant les conseils d'entretien."
        case .applications: "Désinstallez proprement vos applications et retrouvez leurs fichiers associés."
        case .clutter: "Retrouvez vos fichiers volumineux et anciens téléchargements, et faites le tri en toute sérénité."
        case .telescope: "Visualisez ce qui occupe votre disque et explorez les dossiers les plus lourds."
        case .cloud: "Examinez vos fichiers cloud sans jamais toucher aux données distantes sans votre accord."
        case .tools: "Des outils spécialisés pour entretenir, nettoyer et sécuriser votre Mac."
        case .activity: "La santé de votre Mac et l'historique de toutes les opérations."
        }
    }

    var features: [(String, String)] {
        switch self {
        case .smartCare: [("bolt.horizontal.circle", "Nettoyage automatique des déchets"),
                          ("wrench.and.screwdriver", "Problèmes de maintenance"),
                          ("checkmark.shield", "Contrôle des protections")]
        case .cleanup: [("internaldrive", "Caches et journaux"),
                        ("clock.arrow.circlepath", "Fichiers temporaires"),
                        ("hammer", "Données de développement")]
        case .protection: [("lock.shield", "Gatekeeper, XProtect et SIP"),
                           ("arrow.triangle.branch", "LaunchAgents et LaunchDaemons"),
                           ("ladybug", "Analyse antivirus ClamAV et quarantaine")]
        case .performance: [("wrench.and.screwdriver", "Tâches d'entretien"),
                            ("power", "Éléments d'ouverture"),
                            ("moon.stars", "Éléments d'arrière-plan")]
        case .applications: [("xmark.app", "Désinstallateur d'applications"),
                             ("arrow.up.circle", "Mises à jour"),
                             ("puzzlepiece", "Résidus de fichiers")]
        case .clutter: [("doc.badge.ellipsis", "Fichiers volumineux"),
                        ("arrow.down.circle", "Anciens téléchargements"),
                        ("square.on.square", "Doublons et images similaires (Mes outils)")]
        case .telescope: [("chart.pie", "Cartographie du stockage"),
                          ("eye.slash", "Fichiers cachés"),
                          ("folder", "Dossiers volumineux")]
        case .cloud: [("icloud", "iCloud Drive"),
                      ("arrow.down.circle", "Fichiers téléchargés sur ce Mac"),
                      ("hand.raised", "Les fichiers restent dans iCloud")]
        case .tools, .activity: []
        }
    }

    var palette: Palette {
        switch self {
        case .smartCare:    Palette(deep: Color(hex: 0x1E0B4F), base: Color(hex: 0x5B1FC0), accent: Color(hex: 0xD04BEA), glow: Color(hex: 0xB03CE0))
        case .cleanup:      Palette(deep: Color(hex: 0x032E1E), base: Color(hex: 0x0B7A4B), accent: Color(hex: 0x5BE39A), glow: Color(hex: 0x22B46A))
        case .protection:   Palette(deep: Color(hex: 0x3D0520), base: Color(hex: 0xA3125A), accent: Color(hex: 0xFF6BB0), glow: Color(hex: 0xE0368A))
        case .performance:  Palette(deep: Color(hex: 0x4A1203), base: Color(hex: 0xB23A0B), accent: Color(hex: 0xFFB547), glow: Color(hex: 0xF07A16))
        case .applications: Palette(deep: Color(hex: 0x0A1660), base: Color(hex: 0x1C3FCF), accent: Color(hex: 0x56C2FF), glow: Color(hex: 0x2F7BF0))
        case .clutter:      Palette(deep: Color(hex: 0x03312D), base: Color(hex: 0x0E7C70), accent: Color(hex: 0x6FF0DA), glow: Color(hex: 0x1FB3A0))
        case .telescope:    Palette(deep: Color(hex: 0x150842), base: Color(hex: 0x3F1DB5), accent: Color(hex: 0x9B7BFF), glow: Color(hex: 0x6A45F0))
        case .cloud:        Palette(deep: Color(hex: 0x05264F), base: Color(hex: 0x0B5FB0), accent: Color(hex: 0x7CCBFF), glow: Color(hex: 0x2D93EA))
        case .tools:        Palette(deep: Color(hex: 0x1C1030), base: Color(hex: 0x4A2C72), accent: Color(hex: 0xC59BFF), glow: Color(hex: 0x8A5BD6))
        case .activity:     Palette(deep: Color(hex: 0x0E0C2E), base: Color(hex: 0x2B2580), accent: Color(hex: 0x8FA2FF), glow: Color(hex: 0x5563E8))
        }
    }

    /// Modules dont le moteur est opérationnel dans cette version.
    var isAvailable: Bool {
        switch self {
        default: true
        }
    }
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self { case .system: "Automatique"; case .light: "Clair"; case .dark: "Sombre" }
    }
    var colorScheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

enum Typo {
    static func hero(_ size: CGFloat = 54) -> Font { .system(size: size, weight: .regular, design: .rounded) }
    static let sectionTitle = Font.system(size: 22, weight: .semibold, design: .rounded)
    static let body = Font.system(size: 15, weight: .regular)
    static let feature = Font.system(size: 16, weight: .semibold)
}
