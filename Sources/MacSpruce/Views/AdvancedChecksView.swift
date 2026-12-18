import SwiftUI
import MacSpruceCore

/// Audit de persistance + règles de scripts, présentés avec le gabarit Gestionnaire. Lecture seule : rien n'est modifié.
struct AdvancedChecksView: View {
    enum Filter: Hashable { case all, category(AuditCategory), yara }
    @EnvironmentObject var app: AppState
    @ObservedObject var model: AdvancedChecksModel
    var back: () -> Void
    @State private var search = ""
    @State private var filter = Filter.all

    private func count(_ c: AuditCategory) -> Int { model.findings.filter { $0.category == c && $0.risk > .info }.count }
    private var shown: [AuditFinding] {
        let q = search.lowercased()
        return model.findings.filter { f in
            switch filter { case .all: true; case .category(let c): f.category == c; case .yara: false }
        }.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
    }
    private var attention: Int { model.findings.filter { $0.risk > .info }.count + model.yaraMatches.count }

    var body: some View {
        ManagerScaffold(
            title: "Contrôles avancés",
            subtitle: "Persistance (où un programme peut se relancer seul) et règles de scripts. Ce sont des indices à vérifier, pas des verdicts.",
            search: $search, palette: AppSection.protection.palette,
            summary: model.auditRunning ? "Audit en cours…" : "\(attention) point(s) à examiner",
            footnote: "Lecture seule : MacSpruce ne modifie rien ici.",
            actionTitle: filter == .yara ? (model.yaraRunning ? "…" : "Analyser") : (model.auditRunning ? "…" : model.auditDone ? "Relancer" : "Analyser"),
            actionEnabled: filter == .yara ? !model.yaraRunning : !model.auditRunning,
            action: { filter == .yara ? model.runYara() : model.runAudit(items: app.persistence) },
            menus: { EmptyView() },
            side: {
                ManagerSideRow(title: "Persistance", detail: "\(model.findings.filter { $0.risk > .info }.count)", selected: filter == .all) { filter = .all }
                ForEach(AuditCategory.allCases, id: \.self) { c in
                    ManagerSideRow(title: "  " + c.rawValue, detail: "\(count(c))", selected: filter == .category(c)) { filter = .category(c) }
                }
                ManagerSideRow(title: "Règles de scripts", detail: model.yaraDone ? "\(model.yaraMatches.count)" : "—", selected: filter == .yara) { filter = .yara }
            },
            content: { if filter == .yara { yaraContent } else { auditContent } })
    }

    private var auditContent: some View {
        AdaptiveScroll {
            GlassCard(padding: 0) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.auditRunning { ProgressView().padding(16) }
                    else if !model.auditDone {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("L'audit de persistance ne démarre que sur demande.").foregroundStyle(.white)
                            Button("Analyser") { model.runAudit(items: app.persistence) }.buttonStyle(GlassButtonStyle(prominent: true))
                        }.padding(16)
                    }
                    else if shown.isEmpty { Text("Rien de notable : tout est en ordre.").foregroundStyle(.white).padding(16) }
                    ForEach(shown) { f in
                        HStack(alignment: .top, spacing: 12) {
                            badge(f.risk)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                Text(f.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                                Text(f.category.rawValue + (f.path.map { " · " + $0 } ?? "")).font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if f.category == .launch {
                                Button("Gérer") { app.performance.page = .items; app.selection = .performance }.buttonStyle(GlassButtonStyle())
                            }
                            if let p = f.path {
                                Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }.buttonStyle(GlassButtonStyle())
                            }
                        }
                        .padding(14)
                        Divider().overlay(.white.opacity(0.08))
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private var yaraContent: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 12) {
                GlassCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Règles intégrées à MacSpruce (rien à installer)", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        Text("Analyse Téléchargements, Bureau, agents de lancement, /tmp et /Users/Shared avec 6 règles intégrées (scripts qui exécutent du code distant, ouvrent un accès distant, imitent une demande de mot de passe…). Ces règles repèrent des comportements de scripts : elles ne remplacent pas l'antivirus.")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                        if model.yaraRunning { Text(model.yaraStage).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).truncationMode(.middle) }
                        if let m = model.yaraMessage { Text(m).font(.system(size: 12)).foregroundStyle(.yellow) }
                        if model.ignoredCount > 0 {
                            HStack(spacing: 8) {
                                Text("\(model.ignoredCount) fichier(s) ignoré(s)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                                Button("Tout rétablir") { model.clearIgnored() }.buttonStyle(.link).font(.system(size: 11))
                            }
                        }
                    }
                }
                GlassCard(padding: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if model.yaraDone && model.yaraMatches.isEmpty {
                            Text("Aucune correspondance.").foregroundStyle(.white).padding(16)
                        } else if !model.yaraDone && !model.yaraRunning {
                            Text("Appuyez sur « Analyser » pour lancer l'analyse.").foregroundStyle(.white.opacity(0.8)).padding(16)
                        }
                        ForEach(model.yaraMatches) { m in
                            HStack(alignment: .top, spacing: 12) {
                                badge(m.risk)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((m.path as NSString).lastPathComponent).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                    Text(m.explanation).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                                    if !m.evidence.isEmpty {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Ce qui a déclenché la règle :").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                                            ForEach(m.evidence, id: \.self) { e in
                                                Text(e).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.3))).lineLimit(2)
                                            }
                                        }
                                    }
                                    Text(m.kind + (m.size.map { " · " + Fmt.bytes($0) } ?? "") + (m.modified.map { " · modifié " + Fmt.relative($0) } ?? ""))
                                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                                    Text(m.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
                                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                }
                                Spacer()
                                VStack(spacing: 6) {
                                    Button("Mettre en quarantaine") { model.quarantine(m, using: app.malware) }.buttonStyle(GlassButtonStyle(prominent: true))
                                    Button("Ignorer ce fichier") { model.ignore(m) }.buttonStyle(GlassButtonStyle())
                                    Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: m.path)]) }.buttonStyle(GlassButtonStyle())
                                }
                            }
                            .padding(14)
                            Divider().overlay(.white.opacity(0.08))
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func badge(_ r: AuditRisk) -> some View {
        let c: Color = r == .suspicious ? .red : r == .review ? .orange : .gray
        return Text(r.title).font(.system(size: 10, weight: .bold)).padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(c.opacity(0.28))).foregroundStyle(c == .gray ? .white.opacity(0.8) : c)
            .frame(width: 78)
    }
}
