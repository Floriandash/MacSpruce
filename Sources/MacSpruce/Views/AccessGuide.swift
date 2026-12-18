import SwiftUI
import MacSpruceCore

/// État de l'accès complet au disque, revérifié au retour dans l'application et pendant le guide.
@MainActor
final class AccessModel: ObservableObject {
    @Published var granted = FullDiskAccess.isGranted()
    @Published var showGuide = false
    private var timer: Timer?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        if !granted && !UserDefaults.standard.bool(forKey: "fdaPrompted") {
            UserDefaults.standard.set(true, forKey: "fdaPrompted")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.showGuide = true }
        }
    }

    @Published var relaunching = false

    func refresh() {
        let now = FullDiskAccess.isGranted()
        let justGranted = now && !granted && showGuide
        granted = now
        // Accès tout juste accordé pendant le guide : relance automatique (les analyses voient alors les dossiers protégés).
        if justGranted && !relaunching {
            relaunching = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.relaunch() }
        }
    }

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
    func stopPolling() { timer?.invalidate(); timer = nil }

    func openSettings() {
        if let u = URL(string: FullDiskAccess.settingsURL) { NSWorkspace.shared.open(u) }
    }
    func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    /// Quitte puis rouvre l'application : un processus indépendant attend la fin de celle-ci avant de la relancer.
    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                       "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path]
        p.standardOutput = nil; p.standardError = nil
        try? p.run()
        relaunching = true
        AppQuit.now()
        // Filet de sécurité : si la fermeture normale est bloquée, on quitte quand même.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { exit(0) }
    }
}

/// Guide en 3 étapes pour autoriser l'accès complet au disque.
struct AccessGuideSheet: View {
    @ObservedObject var access: AccessModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: access.granted ? "checkmark.shield.fill" : "lock.shield.fill")
                    .font(.system(size: 34)).foregroundStyle(access.granted ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(access.granted ? "Accès complet au disque accordé" : "Autoriser l'accès complet au disque")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Nécessaire pour analyser et nettoyer Mail, Safari, Messages et les caches protégés.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            if access.granted {
                Text("C'est fait. Si certaines analyses ne voient toujours pas ces dossiers, relancez MacSpruce.")
                    .font(.system(size: 13))
            } else {
                step(1, "Ouvrez les réglages", "Bouton ci-dessous : Réglages Système › Confidentialité et sécurité › Accès complet au disque.")
                step(2, "Ajoutez MacSpruce", "Activez l'interrupteur « MacSpruce » s'il est présent. Sinon, cliquez sur « + » ou glissez-y l'icône affichée par le second bouton.")
                step(3, "Revenez ici", "La détection est automatique. macOS peut demander de quitter puis rouvrir MacSpruce : acceptez. Si MacSpruce est déjà coché mais non reconnu (cas après une nouvelle version de l'app), retirez-le de la liste avec « − » puis ajoutez-le de nouveau.")
                HStack {
                    Button("Ouvrir les réglages") { access.openSettings() }.buttonStyle(.borderedProminent)
                    Button("Afficher MacSpruce dans le Finder") { access.revealApp() }
                }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("En attente de l'autorisation…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                Text("MacSpruce ne lit ces données que localement et n'envoie rien.").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if access.granted {
                    if access.relaunching { ProgressView().controlSize(.small); Text("Relance…").font(.system(size: 12)).foregroundStyle(.secondary) }
                    else { Button("Relancer MacSpruce") { access.relaunch() } }
                }
                Button(access.granted ? "Terminer" : "Plus tard") { access.showGuide = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 520)
        .onAppear { access.refresh(); access.startPolling() }
        .onDisappear { access.stopPolling() }
    }

    private func step(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).frame(width: 24, height: 24)
                .background(Circle().fill(.orange.opacity(0.25)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Bandeau discret affiché tant que l'accès n'est pas accordé.
struct AccessBanner: View {
    @ObservedObject var access: AccessModel
    var body: some View {
        if !access.granted {
            GlassCard(padding: 14) {
                HStack {
                    Label("Accès complet au disque non accordé : certaines analyses sont limitées.", systemImage: "lock.shield")
                        .foregroundStyle(.white).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button("Autoriser") { access.showGuide = true }.buttonStyle(GlassButtonStyle(prominent: true))
                }
            }
        }
    }
}

struct AccessSheet: ViewModifier {
    @ObservedObject var access: AccessModel
    func body(content: Content) -> some View {
        content.sheet(isPresented: $access.showGuide) { AccessGuideSheet(access: access) }
    }
}
