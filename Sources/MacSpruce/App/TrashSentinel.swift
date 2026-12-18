import AppKit
import SwiftUI
import MacSpruceCore

/// Quand une application est jetée à la Corbeille, propose de supprimer proprement ses restes (préférences, caches, données).
/// La détection se fait après coup (FSEvents) ; rien n'est supprimé sans votre accord, et tout va à la Corbeille (restaurable).
@MainActor
final class TrashSentinel {
    static let enabledKey = "trashSentinel"
    private let trash: TrashService
    private let activity: ActivityModel
    private var watcher: FolderWatcher?
    private var handled = Set<String>()
    private var pending = Set<String>()
    private var debounce: Task<Void, Never>?
    private var busy = false
    /// Ouvre MacSpruce sur le Désinstallateur avec l'application jetée et ses restes.
    var onUninstall: ((InstalledApp, [CleanableItem]) -> Void)?

    init(trash: TrashService, activity: ActivityModel) { self.trash = trash; self.activity = activity }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    private var trashPath: String { NSHomeDirectory() + "/.Trash" }

    func apply() {
        watcher?.stop(); watcher = nil
        guard Self.isEnabled else { return }
        let w = FolderWatcher(paths: [trashPath], latency: 1.0, includeDirectories: true) { [weak self] paths in
            Task { @MainActor in self?.enqueue(paths) }
        }
        w.start()
        watcher = w
    }

    private func enqueue(_ paths: [String]) {
        let trash = trashPath
        for p in paths where p.hasSuffix(".app") && (p as NSString).deletingLastPathComponent == trash { pending.insert(p) }
        guard !pending.isEmpty else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.process()
        }
    }

    private func process() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let batch = pending.filter { FileManager.default.fileExists(atPath: $0) && !handled.contains($0) }
        pending = []
        for path in batch.sorted() {
            handled.insert(path)
            let url = URL(fileURLWithPath: path)
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty else { continue }
            let lower = id.lowercased()
            if lower.hasPrefix("com.apple.") || lower == Bundle.main.bundleIdentifier?.lowercased() { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
            let app = InstalledApp(url: url, name: name, bundleID: id)
            let leftovers = await Task.detached(priority: .utility) { await LeftoverFinder.find(for: app) }.value
            let items = leftovers.filter { $0.isRecommended && $0.size > 0 }   // correspondance exacte sur l'identifiant uniquement
            let total = items.reduce(Int64(0)) { $0 + $1.size }
            guard !items.isEmpty, total > 0 else { continue }
            ask(app: app, items: items, total: total)
        }
    }

    private var panel: NSPanel?
    private var queue: [(InstalledApp, [CleanableItem], Int64)] = []

    private func ask(app: InstalledApp, items: [CleanableItem], total: Int64) {
        queue.append((app, items, total))
        if panel == nil { showNext() }
    }

    private func showNext() {
        guard !queue.isEmpty else { return }
        let (app, items, total) = queue.removeFirst()
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        // Position de l'icône MacSpruce dans la barre d'état (centre horizontal et bas de la barre).
        let statusFrame = NSApp.windows.first { String(describing: type(of: $0)).contains("StatusBar") && $0.isVisible && $0.frame.height < 60 }?.frame
        let panelWidth: CGFloat = 360
        var originX = (NSScreen.main?.visibleFrame.maxX ?? 1000) - panelWidth - 12
        if let f = statusFrame, let screen = NSScreen.main ?? NSScreen.screens.first {
            originX = min(max(f.midX - panelWidth / 2, screen.frame.minX + 8), screen.frame.maxX - panelWidth - 8)
        }
        let arrowX = (statusFrame?.midX).map { $0 - originX } ?? (panelWidth - 40)
        let view = TrashSentinelPopover(name: app.name, arrowX: arrowX, icon: icon, items: items.map { ($0.name, $0.size) }, total: total,
            ignore: { [weak self] in self?.close() },
            confirm: { [weak self] in
                self?.onUninstall?(app, items)
                self?.close()
            })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = host
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .statusBar; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let screen = NSScreen.main {
            let top = statusFrame?.minY ?? screen.visibleFrame.maxY
            p.setFrameOrigin(NSPoint(x: originX, y: top - size.height + 6))
        }
        p.orderFrontRegardless()
        panel = p
    }

    private func close() {
        panel?.orderOut(nil); panel = nil
        showNext()
    }
}

private struct TrashSentinelPopover: View {
    let name: String
    let arrowX: CGFloat
    let icon: NSImage
    let items: [(String, Int64)]
    let total: Int64
    let ignore: () -> Void
    let confirm: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Désinstallez correctement les applications").font(.system(size: 17, weight: .bold)).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Supprimez les applications placées dans la Corbeille ainsi que tous leurs résidus.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 10) {
                Image(nsImage: icon).resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(name).app").font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                    Text("\(items.count) élément(s) restant(s) · \(ByteFormat.string(total))").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(expanded ? "Masquer" : "Détails") { expanded.toggle(); resize() }.buttonStyle(.link).foregroundStyle(.secondary)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(items.prefix(8).enumerated()), id: \.offset) { _, it in
                        Text("• \(it.0) — \(ByteFormat.string(it.1))").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    if items.count > 8 { Text("… et \(items.count - 8) autre(s)").font(.system(size: 11)).foregroundStyle(.secondary) }
                    Text("Déplacés vers la Corbeille, restaurables depuis « Mon activité ».").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 2)
                }
            }
            HStack {
                Button("Ignorer", action: ignore).buttonStyle(.plain)
                    .padding(.horizontal, 18).padding(.vertical, 7)
                    .background(Capsule().fill(.white)).foregroundStyle(.black).shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                Spacer()
                Button("Désinstaller…", action: confirm).buttonStyle(.plain)
                    .padding(.horizontal, 18).padding(.vertical, 7)
                    .background(Capsule().fill(Color.accentColor)).foregroundStyle(.primary)
            }
        }
        .padding(18)
        .frame(width: 340)
        .overlay(alignment: .topLeading) {
            Triangle().fill(Color(white: 0.94)).frame(width: 20, height: 10).offset(x: arrowX - 10 - 10, y: -9)
        }
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.94)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.black.opacity(0.1), lineWidth: 1))
        .padding(10)
    }

    private func resize() {
        DispatchQueue.main.async {
            guard let w = NSApp.windows.first(where: { $0 is NSPanel && $0.contentView is NSHostingView<TrashSentinelPopover> }),
                  let h = w.contentView as? NSHostingView<TrashSentinelPopover> else { return }
            let new = h.fittingSize
            var f = w.frame
            f.origin.y += f.height - new.height
            f.size = new
            w.setFrame(f, display: true, animate: true)
        }
    }
}

/// Panneau flottant qui accepte les clics même quand MacSpruce n'est pas l'application active.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
        return p
    }
}
