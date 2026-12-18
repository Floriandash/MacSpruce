import Foundation

/// Évaluation transparente de la santé du Mac, à partir de mesures réelles. Chaque pénalité est justifiée.
public struct HealthReport: Sendable, Equatable {
    public struct Factor: Sendable, Equatable, Hashable {
        public let label: String
        public let penalty: Int
    }

    public let score: Int
    public let factors: [Factor]

    public var label: String {
        switch score {
        case 85...: return "Excellent"
        case 70..<85: return "Satisfaisant"
        case 50..<70: return "À surveiller"
        default: return "Critique"
        }
    }

    public init(disk: DiskInfo?, memory: MemoryInfo?, junkBytes: Int64?,
                native: NativeProtectionStatus?, brokenLaunchItems: Int) {
        var f: [Factor] = []
        if let disk {
            let free = 1 - disk.usedFraction
            if free < 0.10 { f.append(.init(label: "Espace disque très faible (moins de 10 % libre)", penalty: 30)) }
            else if free < 0.20 { f.append(.init(label: "Espace disque faible (moins de 20 % libre)", penalty: 15)) }
        }
        if let memory {
            if memory.pressure > 0.9 { f.append(.init(label: "Mémoire très sollicitée", penalty: 15)) }
            else if memory.pressure > 0.75 { f.append(.init(label: "Mémoire sollicitée", penalty: 5)) }
        }
        if let junkBytes {
            if junkBytes > 5_000_000_000 { f.append(.init(label: "Plus de 5 Go de fichiers inutiles", penalty: 10)) }
            else if junkBytes > 1_000_000_000 { f.append(.init(label: "Plus de 1 Go de fichiers inutiles", penalty: 5)) }
        }
        if let native {
            if native.gatekeeperEnabled == false { f.append(.init(label: "Gatekeeper désactivé", penalty: 15)) }
            if native.sipEnabled == false { f.append(.init(label: "Protection de l'intégrité du système (SIP) désactivée", penalty: 15)) }
        }
        if brokenLaunchItems > 0 {
            f.append(.init(label: "\(brokenLaunchItems) élément(s) de lancement pointant vers un programme absent", penalty: 5))
        }
        factors = f
        score = max(0, 100 - f.reduce(0) { $0 + $1.penalty })
    }
}
