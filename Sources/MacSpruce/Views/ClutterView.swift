import SwiftUI
import MacSpruceCore

/// Fichiers personnels volumineux / anciens. Rien n'est jamais pré-sélectionné.
struct ClutterView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: ScanSession
    @AppStorage("clutter.root") private var rootPath = FileManager.default.homeDirectoryForCurrentUser.path
    @AppStorage("clutter.mode") private var mode = Mode.large.rawValue
    @AppStorage("clutter.minMB") private var minMB = 100

    enum Mode: String, CaseIterable { case large, oldDownloads }

    var body: some View {
        switch session.phase {
        case .idle:
            ModuleIntroLayout(section: .clutter, action: run) { options }
        case .scanning:
            ScanningView(section: .clutter, status: session.status, fraction: session.fraction, startedAt: session.startedAt) { session.cancel() }
        case .results, .cleaning, .finished:
            ResultsView(section: .clutter, title: mode == Mode.large.rawValue ? "Fichiers volumineux" : "Anciens téléchargements",
                        session: session, onRescan: { session.reset() })
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $mode) {
                Text("Fichiers volumineux").tag(Mode.large.rawValue)
                Text("Anciens téléchargements").tag(Mode.oldDownloads.rawValue)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 360)

            if mode == Mode.large.rawValue {
                HStack(spacing: 10) {
                    Button {
                        pickFolder()
                    } label: {
                        Label((rootPath as NSString).lastPathComponent, systemImage: "folder.fill")
                            .frame(minWidth: 180, alignment: .leading)
                    }
                    .buttonStyle(GlassButtonStyle())
                    Stepper("Plus de \(minMB) Mo", value: $minMB, in: 10...10_000, step: 50)
                        .foregroundStyle(.white).font(.system(size: 13))
                }
            } else {
                Text("Fichiers du dossier Téléchargements non modifiés depuis plus de 90 jours.")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
            }
            Text("macOS peut vous demander l'autorisation d'accéder à ces dossiers : elle sert uniquement à lister les fichiers. Rien n'est sélectionné d'office.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: 440, alignment: .leading)
        }
        .padding(.top, 8)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: rootPath)
        panel.prompt = "Choisir"
        if panel.runModal() == .OK, let url = panel.url { rootPath = url.path }
    }

    private func run() {
        let policy = app.policy
        let min = Int64(minMB) * 1024 * 1024
        if mode == Mode.large.rawValue {
            let root = URL(fileURLWithPath: rootPath)
            session.start { report in
                report("Recherche dans « \(root.lastPathComponent) »…")
                return try await LargeFileScanner(minimumSize: min, policy: policy).scan(root: root)
            }
        } else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            let cutoff = Date().addingTimeInterval(-90 * 86400)
            session.start { report in
                report("Analyse du dossier Téléchargements…")
                return try await LargeFileScanner(minimumSize: 1, policy: policy)
                    .scan(root: downloads, olderThan: cutoff, category: .oldDownloads)
            }
        }
    }
}
