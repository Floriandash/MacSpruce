import AppKit
import Foundation
import MacSpruceCore

/// Surveillance légère tant que MacSpruce tourne (y compris fenêtre fermée, dans la barre d'état) :
/// disque presque plein, mémoire saturée, batterie faible. Notifications uniquement, rien n'est modifié.
/// Ce n'est pas un service système : si MacSpruce est quitté complètement, la surveillance s'arrête.
@MainActor
final class HealthWatcher {
    static let enabledKey = "healthWatch"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private var timer: Timer?
    private var diskAlerted = false
    private var batteryAlerted = false
    private var memoryStrikes = 0
    private var lastMemoryAlert = Date.distantPast

    func apply() {
        timer?.invalidate(); timer = nil
        guard Self.isEnabled else { return }
        MalwareModel.requestNotificationAuthorization()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func check() {
        guard Self.isEnabled else { return }
        if let d = SystemMetrics.disk() {
            let freeFraction = d.total > 0 ? Double(d.available) / Double(d.total) : 1
            let low = freeFraction < 0.10 || d.available < 15_000_000_000
            if low && !diskAlerted {
                diskAlerted = true
                MalwareModel.notify(title: "Disque presque plein", body: "Il reste \(ByteFormat.string(d.available)) sur « \(d.volumeName) ». Ouvrez MacSpruce › Nettoyage pour libérer de l'espace.")
            } else if !low && freeFraction > 0.13 { diskAlerted = false }
        }
        if let m = SystemMetrics.memory() {
            memoryStrikes = m.pressure > 0.92 ? memoryStrikes + 1 : 0
            if memoryStrikes >= 3, Date().timeIntervalSince(lastMemoryAlert) > 2 * 3600 {
                lastMemoryAlert = Date(); memoryStrikes = 0
                MalwareModel.notify(title: "Mémoire presque saturée", body: "Ouvrez MacSpruce › Performances pour voir les applications les plus gourmandes et en quitter.")
            }
        }
        if let b = SystemMetrics.battery() {
            let low = b.percent <= 20 && !b.isPluggedIn
            if low && !batteryAlerted {
                batteryAlerted = true
                MalwareModel.notify(title: "Batterie faible", body: "Il reste \(b.percent) %. Branchez votre Mac.")
            } else if b.isPluggedIn || b.percent > 30 { batteryAlerted = false }
        }
    }
}

/// Applications ordinaires ouvertes que l'on peut proposer de quitter (jamais Finder, Dock, MacSpruce ni les processus système).
enum QuitableApp {
    static func find(pid: Int32) -> NSRunningApplication? {
        guard let r = NSRunningApplication(processIdentifier: pid), r.activationPolicy == .regular else { return nil }
        let id = r.bundleIdentifier ?? ""
        if id.hasPrefix("com.apple.finder") || id.hasPrefix("com.apple.dock") || id == Bundle.main.bundleIdentifier { return nil }
        return r
    }
}
