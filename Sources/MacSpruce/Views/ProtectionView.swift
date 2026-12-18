import SwiftUI
import MacSpruceCore

enum ProtectionPage { case intro, launchItems, history, advanced, permissions }

struct ProtectionView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var malware: MalwareModel
    typealias Page = ProtectionPage
    private var page: Page { get { app.protectionPage } nonmutating set { app.protectionPage = newValue } }
    @State private var showSettings = false
    @ObservedObject private var protection = ProtectionSettingsModel.shared

    var body: some View {
        switch (malware.phase, page) {
        case (.scanning, _): scanning
        case (.done, _): MalwareResultsView(malware: malware)
        case (_, .launchItems): BackgroundItemsView(model: app.performance, back: { page = .intro })
        case (_, .history): DetectionHistoryView(malware: malware, back: { page = .intro })
        case (_, .advanced): AdvancedChecksView(model: app.advanced, back: { page = .intro })
        case (_, .permissions): PermissionsView(model: app.permissions)
        default: intro
        }
    }

    private var intro: some View {
        introLayout.sheet(isPresented: $showSettings) {
            ProtectionSettingsSheet {
                Section("État de la protection") { engineStatus; nativeStatus }
            }
        }
        .onAppear { malware.prewarmEngine() }
        .onChange(of: malware.installation) { _, _ in malware.prewarmEngine() }
    }

    private var introLayout: some View {
        ModuleIntroLayout(section: .protection, buttonTitle: "Analyser", buttonEnabled: malware.canScan,
                          action: { malware.scan() }) {
            VStack(alignment: .leading, spacing: 12) {
                if malware.detecting || malware.installation == nil || !malware.hasSignatures { engineStatus }
                HStack(spacing: 10) {
                    Button("Configurer l'analyse") { showSettings = true }.buttonStyle(GlassButtonStyle()).fixedSize()
                    Menu {
                        Button("Historique (\(malware.history.count))") { page = .history }
                        Button("Contrôles avancés (persistance, scripts)") { page = .advanced }
                        Button("Autorisations des applications") { page = .permissions }
                    } label: { Label("Plus", systemImage: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: Moteur

    @ViewBuilder private var engineStatus: some View {
        if malware.detecting {
            Label("Recherche de ClamAV…", systemImage: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
        } else if let inst = malware.installation {
            VStack(alignment: .leading, spacing: 8) {
                Label(inst.version, systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                if malware.hasSignatures {
                    HStack(spacing: 10) {
                        Text("Signatures du \(malware.signatureDate.map(Fmt.date) ?? "—")")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                        updateButton("Mettre à jour")
                    }
                } else {
                    Text("Les signatures de virus (gratuites) doivent être téléchargées une première fois, depuis les serveurs officiels de ClamAV.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: 440, alignment: .leading)
                    updateButton("Télécharger les signatures", prominent: true)
                }
                if let m = malware.message { Text(m).font(.system(size: 12)).foregroundStyle(.yellow).lineLimit(4) }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let t = malware.toolsMessage { Text(t).font(.system(size: 12)).foregroundStyle(.yellow).lineLimit(4) }
                Label("ClamAV n'est pas installé", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.yellow)
                Text("MacSpruce installe tout seul le moteur libre ClamAV (paquet officiel, sans mot de passe). Si cela a échoué, vérifiez votre connexion puis réessayez :")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: 440, alignment: .leading)
                HStack {
                    Button("Réessayer l'installation") { Task { await malware.ensureTools() } }.buttonStyle(GlassButtonStyle(prominent: true))
                }
            }
        }
    }

    private func updateButton(_ title: String, prominent: Bool = false) -> some View {
        Button {
            malware.updateSignatures()
        } label: {
            if malware.updating { ProgressView().controlSize(.small) } else { Text(title) }
        }
        .buttonStyle(GlassButtonStyle(prominent: prominent)).disabled(malware.updating)
    }

    private var nativeStatus: some View {
        VStack(alignment: .leading, spacing: 5) {
            statusLine("Gatekeeper", app.native?.gatekeeperEnabled)
            statusLine("Intégrité du système (SIP)", app.native?.sipEnabled)
            Label("XProtect " + (app.native?.xprotectVersion.map { "v\($0)" } ?? "—"),
                  systemImage: app.native?.xprotectVersion == nil ? "questionmark.circle" : "checkmark.circle.fill")
            Text(malware.monitoring ? "Surveillance active sur Téléchargements et Bureau : détection après coup, sans blocage de l'exécution."
                 : "Analyse manuelle. Activez la surveillance dans Réglages : elle détecte après coup et ne bloque pas l'exécution.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: 440, alignment: .leading)
        }
        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
        .padding(.top, 4)
    }

    private func statusLine(_ name: String, _ on: Bool?) -> some View {
        Label("\(name) : " + (on == nil ? "inconnu" : on! ? "actif" : "désactivé"),
              systemImage: on == nil ? "questionmark.circle" : on! ? "checkmark.circle.fill" : "xmark.octagon.fill")
    }

    private var scanning: some View {
        VStack(spacing: 18) {
            Spacer()
            VolumetricIllustration(section: .protection, size: 240)
            Text("Recherche de menaces…").font(Typo.hero(36)).foregroundStyle(.white)
            Text(malware.stage.isEmpty
                 ? (malware.total > 0 ? "\(malware.scanned) / \(malware.total) fichiers analysés" : "\(malware.scanned) fichier(s) analysé(s)")
                 : malware.stage)
                .font(.system(size: 15)).foregroundStyle(.white).monospacedDigit()
            ModernProgressBar(fraction: malware.fraction, startedAt: malware.startedAt)
            Text(malware.currentFile).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.6))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 560)
            Spacer()
            StopOrb(section: .protection) { malware.cancel() }.padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Bouton « Stop » rond avec confirmation, comme CleanMyMac.
struct StopOrb: View {
    let section: AppSection
    var onStop: () -> Void
    @State private var confirm = false
    var body: some View {
        PrimaryOrbButton(title: "Stop", palette: section.palette) { confirm = true }
            .alert("Voulez-vous arrêter l'analyse avant la fin du processus ?", isPresented: $confirm) {
                Button("Arrêter", role: .destructive, action: onStop)
                Button("Continuer l'analyse", role: .cancel) {}
            } message: { Text("Si vous interrompez l'analyse, les résultats seront incomplets.") }
    }
}

// MARK: - Résultats

struct MalwareResultsView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var malware: MalwareModel
    @State private var toQuarantine: DetectionRecord?

    var body: some View {
        let summary = malware.summary
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Résultat de l'analyse").font(Typo.hero(40)).foregroundStyle(.white)
                    Spacer()
                    Button("Terminer") { malware.dismissResults() }.buttonStyle(GlassButtonStyle(prominent: true))
                }
                GlassCard {
                    HStack(spacing: 28) {
                        stat("\((summary?.scanned ?? 0) + (summary?.unchanged ?? 0))", (summary?.unchanged ?? 0) > 0 ? "fichiers (dont \(summary?.unchanged ?? 0) inchangés)" : "fichiers analysés")
                        stat("\(malware.current.count)", "menace(s)", highlight: !malware.current.isEmpty)
                        stat("\(summary?.errors ?? 0)", "illisible(s)")
                        stat(String(format: "%.1f s", summary?.duration ?? 0), "durée")
                    }
                }
                if malware.current.isEmpty {
                    GlassCard {
                        Label("Aucune menace connue détectée.", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(.green)
                        Text("Une analyse ne garantit pas l'absence de menaces : elle ne détecte que les signatures connues.")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                if let m = malware.message { Text(m).foregroundStyle(.yellow).font(.system(size: 13)) }
                GlassCard(padding: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(app.persistence.count) élément(s) d'arrière-plan détecté(s)")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            Text("Agents lancés automatiquement : examinez-les et désactivez ceux dont vous n'avez pas besoin.")
                                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                        Button("Examiner") { app.performance.page = .items; app.selection = .performance }
                            .buttonStyle(GlassButtonStyle(prominent: true))
                    }
                }
                ForEach(malware.current) { r in
                    GlassCard(padding: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: r.status == .quarantined ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(r.status == .quarantined ? .green : .red).font(.system(size: 22))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(r.signature).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                Text(r.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                                Text(r.status == .quarantined ? "En quarantaine (restaurable)" : "Non traité")
                                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                            }
                            Spacer()
                            VStack(spacing: 6) {
                                if r.status == .detected {
                                    Button("Mettre en quarantaine") { toQuarantine = r }.buttonStyle(GlassButtonStyle(prominent: true))
                                    Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.path)]) }
                                        .buttonStyle(GlassButtonStyle())
                                } else if r.status == .quarantined {
                                    Button("Restaurer") { malware.restore(r) }.buttonStyle(GlassButtonStyle())
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
        .confirmationDialog("Mettre ce fichier en quarantaine ?", isPresented: Binding(
            get: { toQuarantine != nil }, set: { if !$0 { toQuarantine = nil } }), presenting: toQuarantine) { r in
            Button("Mettre en quarantaine") { malware.quarantine(r) }
            Button("Annuler", role: .cancel) {}
        } message: { r in
            Text("\(r.path)\n\nLe fichier est déplacé (pas supprimé) vers un dossier privé de MacSpruce, sans droit d'exécution. Vous pourrez le restaurer.")
        }
    }

    private func stat(_ value: String, _ label: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 28, weight: .semibold, design: .rounded))
                .foregroundStyle(highlight ? Color.red : .white).monospacedDigit()
            Text(label).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
        }
    }
}

struct DetectionHistoryView: View {
    @ObservedObject var malware: MalwareModel
    var back: () -> Void

    var body: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 16) {
                Text("Historique des détections").font(Typo.hero(38)).foregroundStyle(.white)
                if let m = malware.message { Text(m).foregroundStyle(.yellow).font(.system(size: 13)) }
                GlassCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        if malware.history.isEmpty {
                            Text("Aucune détection enregistrée.").foregroundStyle(.white.opacity(0.8)).padding(16)
                        }
                        ForEach(malware.history) { r in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(r.signature) — \(label(r.status))").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                    Text(r.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.6))
                                        .lineLimit(1).truncationMode(.middle)
                                    Text(Fmt.date(r.date)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                                }
                                Spacer()
                                if r.status == .quarantined { Button("Restaurer") { malware.restore(r) }.buttonStyle(GlassButtonStyle()) }
                            }
                            .padding(14)
                            Divider().overlay(.white.opacity(0.08))
                        }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
    }

    private func label(_ s: DetectionRecord.Status) -> String {
        switch s { case .detected: "détecté"; case .quarantined: "en quarantaine"; case .restored: "restauré" }
    }
}

