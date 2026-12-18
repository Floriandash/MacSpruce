import Cocoa
import FinderSync

/// Extension Finder : menu contextuel « Analyser avec MacSpruce » / « Désinstaller avec MacSpruce ».
/// Elle ne fait rien d'elle-même : elle transmet la demande à l'app via macspruce:// ; c'est l'app qui agit.
@objc(MacSpruceFinderSync)
final class MacSpruceFinderSync: FIFinderSync {
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        let menu = NSMenu(title: "")
        let scan = NSMenuItem(title: "Analyser avec MacSpruce", action: #selector(scanSelection(_:)), keyEquivalent: "")
        scan.target = self
        menu.addItem(scan)
        let items = FIFinderSyncController.default().selectedItemURLs() ?? []
        if items.count == 1, items[0].pathExtension == "app" {
            let un = NSMenuItem(title: "Désinstaller avec MacSpruce", action: #selector(uninstallSelection(_:)), keyEquivalent: "")
            un.target = self
            menu.addItem(un)
        }
        return menu
    }

    private func send(_ action: String, _ urls: [URL]) {
        var c = URLComponents(); c.scheme = "macspruce"; c.host = action
        c.queryItems = urls.prefix(50).map { URLQueryItem(name: "path", value: $0.path) }
        if let u = c.url { NSWorkspace.shared.open(u) }
    }

    @objc func scanSelection(_ sender: Any?) { send("scan", FIFinderSyncController.default().selectedItemURLs() ?? []) }
    @objc func uninstallSelection(_ sender: Any?) { send("uninstall", Array((FIFinderSyncController.default().selectedItemURLs() ?? []).prefix(1))) }
}
