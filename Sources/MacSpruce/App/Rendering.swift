import SwiftUI
import AppKit

/// Icône de l'application, dessinée en code (aucune image externe).
struct AppIconView: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x2BD4B8), Color(hex: 0x5B1FC0), Color(hex: 0x2A0B66)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(RadialGradient(colors: [.white.opacity(0.45), .clear], center: UnitPoint(x: 0.3, y: 0.12),
                                         startRadius: 0, endRadius: s * 0.75))
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .stroke(.white.opacity(0.35), lineWidth: s * 0.01)
                Glyph.sparkle(CGRect(x: 0, y: 0, width: s * 0.56, height: s * 0.56))
                    .fill(LinearGradient(colors: [.white, Color(white: 0.85)], startPoint: .top, endPoint: .bottom))
                    .frame(width: s * 0.56, height: s * 0.56)
                    .shadow(color: .black.opacity(0.35), radius: s * 0.03, y: s * 0.02)
            }
            .padding(s * 0.08)
        }
    }
}

/// Outils de rendu hors écran (vérification visuelle et génération de l'icône), activés par arguments.
@MainActor
enum OffscreenRenderer {
    static func png(of view: some View, size: CGSize, scale: CGFloat = 1, to url: URL, dark: Bool = true) {
        let renderer = ImageRenderer(content: view
            .frame(width: size.width, height: size.height)
            .environment(\.snapshotMode, true)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = scale
        guard let cg = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// `--snapshot <dossier>` : une capture par module. `--render-icon <fichier.png>` : icône 1024 px.
    static func handleArguments(app: AppState) -> Bool {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            png(of: AppIconView().frame(width: 1024, height: 1024), size: CGSize(width: 1024, height: 1024),
                to: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5)) // laisser les métriques arriver
            for (n, s) in AppSection.allCases.enumerated() {
                app.selection = s
                png(of: RootView().environmentObject(app), size: CGSize(width: 1240, height: 800),
                    to: dir.appendingPathComponent(String(format: "%02d-%@.png", n, s.rawValue)))
            }
            app.selection = .tools
            for id in ["dupes", "similar", "privacy", "mail", "universal", "dev", "tm"] {
                app.tools.openTool = id
                png(of: RootView().environmentObject(app), size: CGSize(width: 1240, height: 800),
                    to: dir.appendingPathComponent("tool-\(id).png"))
            }
            app.tools.openTool = nil
            png(of: MenuBarPanel(metrics: app.metrics).environmentObject(app), size: CGSize(width: 400, height: 330),
                to: dir.appendingPathComponent("menubar.png"))
            app.selection = .smartCare
            png(of: RootView().environmentObject(app), size: CGSize(width: 1240, height: 800),
                to: dir.appendingPathComponent("light-smartCare.png"), dark: false)
            return true
        }
        return false
    }
}
