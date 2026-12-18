import SwiftUI
import MacSpruceCore

/// Réglages de protection partagés entre l'application et la fenêtre Réglages.
@MainActor
final class ProtectionSettingsModel: ObservableObject {
    static let shared = ProtectionSettingsModel()
    @Published var settings = ProtectionSettings.load() { didSet { settings.save() } }
}

struct ProtectionSettingsForm<Extra: View>: View {
    @ObservedObject var model = ProtectionSettingsModel.shared
    @ViewBuilder var extra: Extra

    var body: some View {
        Form {
            extra
            Section("Surveillance") {
                Toggle("Activer la surveillance en temps réel", isOn: $model.settings.realTimeMonitoring)
                Toggle("Détecter les menaces en arrière-plan", isOn: $model.settings.backgroundDetection)
                Text("La surveillance observe Téléchargements et Bureau (FSEvents) et analyse chaque nouveau fichier une fois terminé : elle détecte après coup et ne bloque pas l'ouverture ni l'exécution. L'analyse en arrière-plan lance une analyse rapide par jour. MacSpruce doit rester ouvert (il reste dans la barre de menus) et ClamAV doit être installé. Une notification vous prévient en cas de menace.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Options d'analyse") {
                Toggle("Analyser les images disque DMG", isOn: $model.settings.scanDiskImages)
                Toggle("Analyser les pièces jointes Mail", isOn: $model.settings.scanMailAttachments)
                Toggle("Analyser les archives", isOn: $model.settings.scanArchives)
                Toggle("Analyser les supports externes (USB, disques)", isOn: $model.settings.scanRemovable)
                Toggle("Exclure les fichiers iCloud téléchargés", isOn: $model.settings.excludeICloudDownloaded)
            }
            Section("Mode d'analyse") {
                Picker("Mode", selection: $model.settings.mode) {
                    ForEach(ScanMode.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Vitesse", value: model.settings.mode.speed)
                LabeledContent("Profondeur", value: model.settings.mode.depth)
                Text(model.settings.mode.goal).font(.callout).foregroundStyle(.secondary)
            }
            Section("Liste d'exclusion") {
                if model.settings.exclusions.isEmpty {
                    Text("Aucun élément exclu.").foregroundStyle(.secondary)
                }
                ForEach(model.settings.exclusions, id: \.self) { path in
                    HStack {
                        Text(path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { model.settings.exclusions.removeAll { $0 == path } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Ajouter un dossier ou un fichier…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        for u in panel.urls where !model.settings.exclusions.contains(u.path) { model.settings.exclusions.append(u.path) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension ProtectionSettingsForm where Extra == EmptyView {
    init() { self.init(extra: { EmptyView() }) }
}

struct ProtectionSettingsSheet<Extra: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var extra: Extra
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Réglages de la protection").font(.title3.bold())
                Spacer()
                Button("Terminé") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(16)
            ProtectionSettingsForm(extra: { extra })
        }
        .frame(width: 580, height: 680)
    }
}
