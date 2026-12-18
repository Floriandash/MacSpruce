import SwiftUI
import QuickLook
import MacSpruceCore

/// Liste détaillée des résultats (nom, chemin, taille, raison), sélection manuelle, confirmation, Corbeille, annulation.
struct ResultsView: View {
    let section: AppSection
    let title: String
    @ObservedObject var session: ScanSession
    var onRescan: () -> Void

    init(section: AppSection, title: String, session: ScanSession, initialFilter: Set<CleanupCategory> = [], onRescan: @escaping () -> Void) {
        self.section = section; self.title = title; self.session = session; self.onRescan = onRescan
        _filter = State(initialValue: initialFilter)
    }

    enum Sort: String, CaseIterable { case size = "Taille", name = "Nom", date = "Date" }
    @State private var confirming = false
    @State private var preview: URL?
    @State private var search = ""
    @State private var filter: Set<CleanupCategory>
    @State private var sort = Sort.size

    var body: some View {
        VStack(spacing: 0) {
            if session.phase == .finished, let r = session.lastResult { finishedBanner(r).padding(.horizontal, 36).padding(.top, 4) }
            if let err = session.errorMessage {
                Text(err).font(.system(size: 12)).foregroundStyle(.yellow).padding(.horizontal, 36)
            }
            ManagerScaffold(
                title: title,
                subtitle: "\(session.items.count) élément(s) — \(Fmt.bytes(session.totalBytes)) au total",
                search: $search, palette: section.palette,
                summary: "\(session.selection.count) sélectionné(s) · \(Fmt.bytes(session.selectedBytes))",
                footnote: session.willDeletePermanently
                    ? "Caches, journaux et temporaires : suppression définitive (régénérables). Fichiers personnels : Corbeille."
                    : "Les éléments seront déplacés vers la Corbeille et resteront restaurables.",
                actionTitle: session.phase == .cleaning ? "…" : "Nettoyer",
                actionEnabled: !session.selection.isEmpty && session.phase != .cleaning,
                action: { confirming = true },
                menus: {
                    Menu("Trier : \(sort.rawValue)") { ForEach(Sort.allCases, id: \.self) { o in Button(o.rawValue) { sort = o } } }
                        .menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
                    Button("Nouvelle analyse", action: onRescan).buttonStyle(GlassButtonStyle())
                },
                side: {
                    if section == .cleanup {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Fichiers système inutiles").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            Text("Fichiers redondants qui encombrent l'espace de stockage et mettent à mal les performances.")
                                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 12).padding(.bottom, 10)
                    }
                    ManagerSideRow(title: "Tout", detail: Fmt.bytes(session.totalBytes), selected: filter.isEmpty) { filter = [] }
                    ForEach(grouped, id: \.0) { c, items in
                        ManagerSideRow(title: c.title, detail: Fmt.bytes(items.reduce(0) { $0 + $1.size }), selected: filter == [c], icon: Self.icon(c)) { filter = [c] }
                    }
                },
                content: { list }
            )
        }
        .sheet(isPresented: $confirming) { ConfirmCleanSheet(session: session, isPresented: $confirming) }
        .quickLookPreview($preview)
    }

    private static func icon(_ c: CleanupCategory) -> String {
        switch c {
        case .userCaches: "clock.arrow.circlepath"; case .userLogs: "doc.text"; case .temporaryFiles: "clock"
        case .developerJunk: "hammer"; case .projectJunk: "shippingbox"; case .oldDownloads: "arrow.down.circle"; case .largeFiles: "externaldrive"
        case .applications: "app"; case .appLeftovers: "trash"
        }
    }

    private var grouped: [(CleanupCategory, [CleanableItem])] {
        let g = Dictionary(grouping: session.items, by: \.category)
        return CleanupCategory.allCases.compactMap { c in g[c].map { (c, $0) } }
    }

    private var shown: [CleanableItem] {
        var r = session.items.filter { filter.isEmpty || filter.contains($0.category) }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { r = r.filter { $0.name.lowercased().contains(q) || $0.url.path.lowercased().contains(q) } }
        switch sort {
        case .size: r.sort { $0.size > $1.size }
        case .name: r.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .date: r.sort { ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast) }
        }
        return r
    }

    @ViewBuilder private var list: some View {
        if shown.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "sparkles").font(.system(size: 40)).foregroundStyle(.white.opacity(0.7))
                Text("Aucun élément à proposer.").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                Spacer()
            }.frame(maxWidth: .infinity)
        } else {
            AdaptiveScroll {
                if filter.count == 1, let c = filter.first {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(c.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        Text(c.explanation).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)
                }
                HStack(spacing: 6) {
                    Text("Sélectionner :").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Menu(selectionLabel) {
                        Button("Tout") { session.selection.formUnion(shown.map(\.id)) }
                        Button("Éléments recommandés") { session.selection = Set(session.items.filter(\.isRecommended).map(\.id)) }
                        Button("Aucun") { session.selection.subtract(shown.map(\.id)) }
                    }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.white)
                    Spacer()
                }
                .padding(.bottom, 8)
                GlassCard(padding: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { item in
                            row(item)
                            Divider().overlay(.white.opacity(0.08))
                        }
                    }
                }
                .padding(.bottom, 16)
            }
        }
    }

    private var selectionLabel: String {
        let ids = Set(shown.map(\.id))
        let n = ids.intersection(session.selection).count
        return n == 0 ? "Aucun" : n == ids.count ? "Tout" : "\(n) sur \(ids.count)"
    }

    private func row(_ item: CleanableItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: Binding(get: { session.selection.contains(item.id) }, set: { on in
                if on { session.selection.insert(item.id) } else { session.selection.remove(item.id) }
            }))
            .toggleStyle(.checkbox).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(item.url.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text(item.reason).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(Fmt.bytes(item.size)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).monospacedDigit()
                if let d = item.lastModified {
                    Text(Fmt.relative(d)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
            }
            Menu {
                Button("Aperçu") { preview = item.url }
                Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            } label: { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.8)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func finishedBanner(_ r: CleanResult) -> some View {
        GlassCard(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: r.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.failures.isEmpty ? .green : .yellow).font(.system(size: 22))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ScanSession.cleanSummary(r)) — \(Fmt.bytes(r.totalBytes))")
                        .foregroundStyle(.white).font(.system(size: 14, weight: .semibold))
                    if !r.failures.isEmpty {
                        Text("\(r.failures.count) élément(s) ignoré(s) : " + r.failures.prefix(3).map(\.reason).joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                    }
                }
                Spacer()
                if r.succeeded.contains(where: { $0.trashedPath != nil }) {
                    Button("Annuler (restaurer)") { session.undoLast() }.buttonStyle(GlassButtonStyle())
                }
            }
        }
    }
}

/// Confirmation récapitulant exactement les éléments sélectionnés.
struct ConfirmCleanSheet: View {
    @ObservedObject var session: ScanSession
    @Binding var isPresented: Bool

    var body: some View {
        let items = session.selectedItems
        let junkCount = items.filter { $0.context == .junk }.count
        let perm = ScanSession.autoDeleteEnabled && junkCount > 0
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "trash.circle.fill").font(.system(size: 34)).foregroundStyle(.orange)
                VStack(alignment: .leading) {
                    Text(perm ? "Nettoyer \(items.count) élément(s) ?" : "Déplacer \(items.count) élément(s) vers la Corbeille ?").font(.title3.bold())
                    Text(perm ? "\(Fmt.bytes(session.selectedBytes)) — \(junkCount) déchet(s) technique(s) régénérable(s) supprimé(s) définitivement ; les fichiers personnels vont à la Corbeille."
                              : "\(Fmt.bytes(session.selectedBytes)) — rien n'est supprimé définitivement. La Corbeille ne sera pas vidée.")
                        .foregroundStyle(.secondary).font(.callout)
                }
            }
            List(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(item.name).fontWeight(.medium)
                        Spacer()
                        Text(Fmt.bytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Text(item.url.path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(minHeight: 260)
            HStack {
                Text("Chaque élément est revérifié juste avant le déplacement.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Annuler", role: .cancel) { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(perm ? "Nettoyer" : "Déplacer vers la Corbeille") {
                    isPresented = false
                    session.cleanSelected()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 640, height: 480)
    }
}

struct CleanupView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: ScanSession
    @State private var examining: Set<CleanupCategory>?
    @State private var confirming = false

    var body: some View {
        switch session.phase {
        case .idle:
            ModuleIntroLayout(section: .cleanup, action: { app.runJunkScan() }) { EmptyView() }
        case .scanning:
            ScanningView(section: .cleanup, status: session.status, fraction: session.fraction, startedAt: session.startedAt) { session.cancel() }
                .onAppear { examining = nil }
        case .results, .cleaning, .finished:
            if let f = examining {
                ResultsView(section: .cleanup, title: "Fichiers inutiles du système", session: session, initialFilter: f) { app.runJunkScan() }
            } else {
                CleanupDashboard(session: session, examine: { examining = $0 }, clean: { cats in
                    session.selection = Set(session.items.filter { cats.contains($0.category) }.map(\.id))
                    confirming = true
                })
                .sheet(isPresented: $confirming) { ConfirmCleanSheet(session: session, isPresented: $confirming) }
            }
        }
    }
}

/// Synthèse façon CleanMyMac : total, puis une carte par type de fichiers (Examiner / Nettoyer).
struct CleanupDashboard: View {
    @ObservedObject var session: ScanSession
    var examine: (Set<CleanupCategory>) -> Void
    var clean: (Set<CleanupCategory>) -> Void

    private static let system: Set<CleanupCategory> = [.userCaches, .userLogs, .temporaryFiles]

    private func bytes(_ c: Set<CleanupCategory>) -> Int64 { session.items.filter { c.contains($0.category) }.reduce(0) { $0 + $1.size } }

    var body: some View {
        let sys = bytes(Self.system)
        let others = CleanupCategory.allCases.filter { !Self.system.contains($0) && bytes([$0]) > 0 }
        VStack(spacing: 18) {
            if session.phase == .finished, let r = session.lastResult {
                Text("\(ScanSession.cleanSummary(r)) — \(Fmt.bytes(r.totalBytes))").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x9CF5B8))
                    .padding(.top, 14)
            }
            Text(session.items.isEmpty ? "Votre Mac est propre." : "Votre Mac contient \(Fmt.bytes(session.totalBytes)) de fichiers inutiles.")
                .font(Typo.hero(32)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.top, 16)
            if !session.items.isEmpty {
                Button("Examiner tous les fichiers inutiles") { examine([]) }.buttonStyle(GlassButtonStyle())
            }
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 14) {
                if sys > 0 {
                    card(title: "\(Fmt.bytes(sys)) de fichiers système inutiles détectés",
                         text: "Effacez tous les fichiers inutiles générés par le système et les applications.",
                         cats: Self.system, canClean: true, big: true)
                        .frame(maxWidth: 340)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(others) { c in
                        card(title: "\(Fmt.bytes(bytes([c]))) de \(c.title.lowercased()) détecté(s)", text: c.explanation,
                             cats: [c], canClean: c.isTechnicalJunk, big: false)
                    }
                }
            }
            .frame(maxHeight: 440)
            .padding(.horizontal, 28).padding(.bottom, 28)
        }
    }

    private func card(title: String, text: String, cats: Set<CleanupCategory>, canClean: Bool, big: Bool) -> some View {
        let pal = AppSection.cleanup.palette
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [pal.base.opacity(0.6), pal.deep.opacity(0.9)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: big ? 22 : 17, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                Text(text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Examiner") { examine(cats) }.buttonStyle(GlassButtonStyle())
                    if canClean { Button("Nettoyer") { clean(cats) }.buttonStyle(GlassButtonStyle(prominent: true)) }
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, minHeight: big ? 380 : 150, maxHeight: big ? .infinity : 190)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 1))
    }
}
