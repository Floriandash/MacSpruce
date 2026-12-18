// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MacSpruce",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacSpruce", targets: ["MacSpruce"])
    ],
    targets: [
        // Moteurs (analyse en lecture seule, sécurité, Corbeille, métriques). Aucune dépendance UI.
        // Liste fermée des commandes administrateur + protocole XPC (partagés par l'app et son assistant).
        .target(name: "HelperKit"),
        // Assistant d'administration (démon, autorisé une seule fois dans Réglages Système).
        .executableTarget(name: "MacSpruceHelper", dependencies: ["HelperKit"]),
        .target(
            name: "MacSpruceCore",
            dependencies: ["HelperKit"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Security")]
        ),
        // Application SwiftUI.
        .executableTarget(name: "MacSpruce", dependencies: ["MacSpruceCore", "HelperKit"]),
        // Extension Finder (menu contextuel). Point d'entrée : _NSExtensionMain.
        .executableTarget(name: "MacSpruceFinder",
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]), .linkedFramework("FinderSync")]),
        .testTarget(name: "MacSpruceCoreTests", dependencies: ["MacSpruceCore", "HelperKit"])
    ]
)
