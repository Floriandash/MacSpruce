import SwiftUI
import MacSpruceCore

@MainActor
final class PermissionsModel: ObservableObject {
    @Published var grants: [PermissionGrant] = []
    @Published var loaded = false
    @Published var loading = false
    @Published var error: String?
    @Published var message: String?
    @Published var selection: Set<String> = []
    @Published var confirm = false

    var chosen: [PermissionGrant] { grants.filter { selection.contains($0.id) } }

    func load() {
        guard !loading else { return }
        loading = true; error = nil
        Task {
            let r = await Task.detached(priority: .utility) { AppPermissions.load() }.value
            grants = r.grants; error = r.error
            selection = selection.intersection(Set(r.grants.map(\.id)))
            loaded = true; loading = false
        }
    }

    func resetChosen() {
        let list = chosen
        Task {
            let ok = await Task.detached { list.filter { AppPermissions.reset($0) }.count }.value
            message = ok == list.count ? "\(ok) autorisation(s) réinitialisée(s) : l'application la redemandera à sa prochaine utilisation."
                                       : "\(ok) sur \(list.count) réinitialisée(s) ; les autres ont échoué."
            selection = []
            loaded = false; load()
        }
    }

    func reset() { grants = []; loaded = false; error = nil; message = nil; selection = [] }
}

/// Autorisations de confidentialité accordées aux applications (Caméra, Micro, Disque complet…). Réinitialisation via tccutil.
struct PermissionsView: View {
    @ObservedObject var model: PermissionsModel
    @State private var search = ""
    @State private var service: String?

    private var services: [String] { Array(Set(model.grants.map(\.service))).sorted { AppPermissions.name(for: $0) < AppPermissions.name(for: $1) } }
    private var shown: [PermissionGrant] {
        let q = search.lowercased()
        return model.grants.filter { (service == nil || $0.service == service) && (q.isEmpty || $0.client.lowercased().contains(q) || appName($0.client).lowercased().contains(q)) }
    }

    private func appURL(_ client: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: client) }
    private func appName(_ client: String) -> String {
        appURL(client).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? (client as NSString).lastPathComponent
    }

    var body: some View {
        ManagerScaffold(
            title: "Autorisations des applications",
            subtitle: model.message ?? model.error ?? "Applications qui ont accès à la caméra, au micro, aux fichiers… Réinitialiser une autorisation la redemande à l'application.",
            search: $search, palette: AppSection.protection.palette,
            summary: "\(model.chosen.count) sélectionnée(s) sur \(model.grants.count)",
            actionTitle: "Réinitialiser", actionEnabled: !model.chosen.isEmpty,
            action: { model.confirm = true },
            menus: {
                Menu("Sélectionner") {
                    Button("Tout (liste affichée)") { model.selection = Set(shown.map(\.id)) }
                    Button("Aucune") { model.selection = [] }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
            },
            side: {
                ManagerSideRow(title: "Toutes", detail: "\(model.grants.count)", selected: service == nil) { service = nil }
                ForEach(services, id: \.self) { s in
                    ManagerSideRow(title: AppPermissions.name(for: s), detail: "\(model.grants.filter { $0.service == s }.count)", selected: service == s) { service = s }
                }
            },
            content: {
                AdaptiveScroll {
                    GlassCard(padding: 0) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if model.loading { ProgressView().padding(16) }
                            else if !model.loaded {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("La liste des autorisations ne se charge que sur demande.").foregroundStyle(.white)
                                    Button("Analyser") { model.load() }.buttonStyle(GlassButtonStyle(prominent: true))
                                }.padding(16)
                            } else if shown.isEmpty {
                                Text(model.error ?? "Aucune autorisation à afficher.").foregroundStyle(.white).padding(16)
                            }
                            ForEach(shown) { g in
                                HStack(spacing: 12) {
                                    Toggle("", isOn: Binding(get: { model.selection.contains(g.id) },
                                                             set: { if $0 { model.selection.insert(g.id) } else { model.selection.remove(g.id) } }))
                                        .labelsHidden().toggleStyle(.checkbox)
                                    if let u = appURL(g.client) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 28, height: 28)
                                    } else {
                                        Image(systemName: "terminal").frame(width: 28, height: 28).foregroundStyle(.white.opacity(0.7))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(appName(g.client)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                        Text(g.client).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(g.serviceName).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                Divider().overlay(.white.opacity(0.08))
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            })
        .alert("Réinitialiser \(model.chosen.count) autorisation(s) ?", isPresented: $model.confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Réinitialiser") { model.resetChosen() }
        } message: {
            Text("Les applications concernées perdent l'accès et le redemanderont. Aucun fichier n'est modifié.")
        }
    }
}
