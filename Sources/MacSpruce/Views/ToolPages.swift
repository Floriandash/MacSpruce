import SwiftUI
import AppKit
import ImageIO
import MacSpruceCore

// MARK: - Éléments communs

private func tick(_ set: Binding<Set<String>>, _ id: String, allowed: Bool = true) -> some View {
    Toggle("", isOn: Binding(get: { set.wrappedValue.contains(id) },
                             set: { if $0 { if allowed { set.wrappedValue.insert(id) } } else { set.wrappedValue.remove(id) } }))
        .labelsHidden().toggleStyle(.checkbox).disabled(!allowed && !set.wrappedValue.contains(id))
}
private func fileIcon(_ url: URL) -> some View { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28) }
private func short(_ url: URL) -> String { url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }

private struct ToolShell<Content: View>: View {
    let title: String
    let subtitle: String
    let back: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        AdaptiveScroll {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title).font(Typo.hero(34)).foregroundStyle(.white)
                    Spacer()
                }
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                content
            }
            .padding(.horizontal, 36).padding(.bottom, 36).padding(.top, 6)
        }
    }
}

private struct ConfirmTrash: ViewModifier {
    @Binding var confirm: String?
    let id: String
    let count: Int
    let bytes: Int64
    var permanent = false
    let action: () -> Void
    func body(content: Content) -> some View {
        let perm = permanent && ScanSession.autoDeleteEnabled
        content.alert(perm ? "Supprimer \(count) élément(s) ?" : "Placer \(count) élément(s) dans la Corbeille ?", isPresented: Binding(get: { confirm == id }, set: { if !$0 { confirm = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button(perm ? "Supprimer" : "Placer dans la Corbeille", action: action)
        } message: { Text(perm ? "\(Fmt.bytes(bytes)) de traces sans valeur personnelle seront supprimés définitivement." : "\(Fmt.bytes(bytes)) seront placés dans la Corbeille. Vous pourrez les restaurer.") }
    }
}

private struct Thumb: View {
    let url: URL
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else { Color.white.opacity(0.08) }
        }
        .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
        .task {
            let u = url
            image = await Task.detached { () -> NSImage? in
                guard let s = CGImageSourceCreateWithURL(u as CFURL, nil),
                      let t = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 192,
                                                                          kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
                return NSImage(cgImage: t, size: .zero)
            }.value
        }
    }
}

/// Écran d'accueil d'un outil : grand pictogramme, explication, un seul bouton. Rien ne démarre sans clic.
private struct ScanPrompt: View {
    let symbol: String
    let colors: [Color]
    let title: String
    let text: String
    var button = "Analyser"
    let action: () -> Void
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 54, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 120, height: 120)
                    .background(RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .shadow(color: colors[0].opacity(0.5), radius: 24, y: 10)
                Text(title).font(Typo.hero(38)).foregroundStyle(.white).padding(.top, 8)
                Text(text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                    .frame(maxWidth: 520).fixedSize(horizontal: false, vertical: true)
                Button(button, action: action).buttonStyle(GlassButtonStyle(prominent: true)).padding(.top, 6)
            }
            .padding(40)
        }
    }
}

private struct FolderBar: View {
    let folder: URL?
    let busy: Bool
    let progress: String
    let choose: () -> Void
    let rescan: () -> Void
    let cancel: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button(folder == nil ? "Choisir un dossier…" : "Changer de dossier…", action: choose).buttonStyle(GlassButtonStyle(prominent: folder == nil)).disabled(busy)
            if let folder {
                Text(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(1).truncationMode(.middle)
                Button("Analyser à nouveau", action: rescan).buttonStyle(GlassButtonStyle()).disabled(busy)
            }
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
                Text(progress).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Button("Arrêter", action: cancel).buttonStyle(GlassButtonStyle())
            }
        }
    }
}

// MARK: - Doublons

struct DuplicatesPage: View {
    @ObservedObject var m: ToolsModel
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Détecteur de doublons",
                  subtitle: "Choisissez le dossier à analyser. Seuls les fichiers au contenu strictement identique (empreinte SHA-256) sont regroupés. Le plus ancien de chaque groupe est conservé ; les copies cochées vont dans la Corbeille. Un exemplaire au moins reste toujours décoché.",
                  back: back) {
            FolderBar(folder: m.dupFolder, busy: m.dupBusy, progress: m.dupProgress, choose: m.pickDuplicateFolder, rescan: m.scanDuplicates, cancel: m.cancelDuplicates)
            if m.dupScanned && m.dupGroups.isEmpty && !m.dupBusy { Text("Aucun doublon trouvé dans ce dossier.").foregroundStyle(.white) }
            ForEach(m.dupGroups) { g in
                GlassCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(g.files.count) copies · \(Fmt.bytes(g.size)) chacune · \(Fmt.bytes(g.wastedBytes)) récupérables")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                        ForEach(g.files) { f in
                            HStack(spacing: 10) {
                                tick($m.dupSelection, f.id, allowed: m.canToggleDup(g, f))
                                fileIcon(f.url)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.url.lastPathComponent).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                                    Text(short(f.url) + (f.modified.map { " · modifié \(Fmt.relative($0))" } ?? ""))
                                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                if !m.dupSelection.contains(f.id) { Text("Conservé").font(.system(size: 10, weight: .semibold)).foregroundStyle(.green) }
                                Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }.buttonStyle(GlassButtonStyle())
                            }
                        }
                    }
                }
            }
            if let msg = m.dupMessage { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
            if !m.dupGroups.isEmpty {
                HStack {
                    Text("\(m.dupChosen.count) copie(s) cochée(s) · \(Fmt.bytes(m.dupChosenBytes))").foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Placer dans la Corbeille") { m.confirm = "dup" }.buttonStyle(GlassButtonStyle(prominent: true)).disabled(m.dupChosen.isEmpty)
                }
            }
        }
        .overlay { if m.dupFolder == nil { ScanPrompt(symbol: "doc.on.doc.fill", colors: [Color(hex: 0xB28BFF), Color(hex: 0x6A4DFF)], title: "Détecteur de doublons", text: "Choisissez un dossier : MacSpruce regroupe les fichiers au contenu strictement identique. Un exemplaire est toujours conservé.", button: "Choisir un dossier…") { m.pickDuplicateFolder() } } }
        .modifier(ConfirmTrash(confirm: $m.confirm, id: "dup", count: m.dupChosen.count, bytes: m.dupChosenBytes) { m.trashDuplicates() })
    }
}

// MARK: - Images similaires

struct SimilarImagesPage: View {
    @ObservedObject var m: ToolsModel
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Images similaires",
                  subtitle: "Choisissez le dossier d'images à analyser. MacSpruce compare l'aspect visuel des images (pas leur nom) et regroupe les séries proches. La meilleure image de chaque série (la plus définie) est conservée ; les autres, cochées, vont dans la Corbeille. Vérifiez toujours les séries avant de valider.",
                  back: back) {
            FolderBar(folder: m.simFolder, busy: m.simBusy, progress: m.simProgress, choose: m.pickSimilarFolder, rescan: m.scanSimilar, cancel: m.cancelSimilar)
            if m.simScanned && m.simGroups.isEmpty && !m.simBusy { Text("Aucune série d'images similaires trouvée.").foregroundStyle(.white) }
            ForEach(m.simGroups) { g in
                GlassCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(g.images.count) images · \(Fmt.bytes(g.reclaimableBytes)) récupérables").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(g.images) { i in
                                    VStack(spacing: 4) {
                                        Thumb(url: i.url)
                                            .overlay(alignment: .topLeading) { tick($m.simSelection, i.id, allowed: m.canToggleSim(g, i)).padding(4).background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 5)).padding(4) }
                                        Text(i.url.lastPathComponent).font(.system(size: 10)).foregroundStyle(.white).lineLimit(1).frame(width: 96)
                                        Text("\(i.width)×\(i.height) · \(Fmt.bytes(i.bytes))").font(.system(size: 9)).foregroundStyle(.white.opacity(0.6))
                                        Text(m.simSelection.contains(i.id) ? " " : "Conservée").font(.system(size: 9, weight: .semibold)).foregroundStyle(.green)
                                    }
                                    .onTapGesture(count: 2) { NSWorkspace.shared.activateFileViewerSelecting([i.url]) }
                                }
                            }
                        }
                    }
                }
            }
            if let msg = m.simMessage { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
            if !m.simGroups.isEmpty {
                HStack {
                    Text("\(m.simChosenCount) image(s) cochée(s) · \(Fmt.bytes(m.simChosenBytes)) · double-clic sur une image pour l'afficher dans le Finder")
                        .foregroundStyle(.white.opacity(0.85)).font(.system(size: 12))
                    Spacer()
                    Button("Placer dans la Corbeille") { m.confirm = "sim" }.buttonStyle(GlassButtonStyle(prominent: true)).disabled(m.simChosenCount == 0)
                }
            }
        }
        .overlay { if m.simFolder == nil { ScanPrompt(symbol: "photo.on.rectangle.angled", colors: [Color(hex: 0xFFB454), Color(hex: 0xFF5F6D)], title: "Images similaires", text: "Choisissez un dossier d'images : MacSpruce regroupe les photos qui se ressemblent pour vous laisser garder la meilleure.", button: "Choisir un dossier…") { m.pickSimilarFolder() } } }
        .modifier(ConfirmTrash(confirm: $m.confirm, id: "sim", count: m.simChosenCount, bytes: m.simChosenBytes) { m.trashSimilar() })
    }
}

// MARK: - Confidentialité

struct PrivacyPage: View {
    @ObservedObject var m: ToolsModel
    @EnvironmentObject var app: AppState
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Confidentialité",
                  subtitle: "Historiques, cookies et listes de documents récents. Les favoris, mots de passe et extensions ne sont jamais touchés. Ces traces sont supprimées après confirmation. Quittez d'abord le navigateur concerné. macOS protège les données des navigateurs : sans l'accès complet au disque, MacSpruce ne voit rien ici.",
                  back: back) {
            HStack {
                Button(m.privacyScanned ? "Analyser à nouveau" : "Analyser") { m.scanPrivacy() }.buttonStyle(GlassButtonStyle(prominent: !m.privacyScanned))
                if !app.access.granted { Button("Accès complet au disque…") { app.access.showGuide = true }.buttonStyle(GlassButtonStyle()) }
            }
            if m.privacyScanned && m.privacyItems.isEmpty { Text("Aucune trace trouvée.").foregroundStyle(.white) }
            let apps = Array(Set(m.privacyItems.map(\.app))).sorted()
            ForEach(apps, id: \.self) { name in
                let items = m.privacyItems.filter { $0.app == name }
                let running = items.first.map { m.isRunning($0.bundleID) } ?? false
                GlassCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            if running { Label("Quittez \(name) pour nettoyer", systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.yellow) }
                            Spacer()
                            Text(Fmt.bytes(items.reduce(0) { $0 + $1.size })).foregroundStyle(.white.opacity(0.8)).font(.system(size: 12))
                        }
                        ForEach(items) { i in
                            HStack(spacing: 10) {
                                tick($m.privacySelection, i.id, allowed: !running)
                                Text(i.kind).foregroundStyle(.white)
                                Text(i.url.lastPathComponent).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(Fmt.bytes(i.size)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                            }
                        }
                    }
                }
            }
            if let msg = m.privacyMessage { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
            if !m.privacyItems.isEmpty {
                HStack {
                    Text("\(m.privacyChosen.count) élément(s) · \(Fmt.bytes(m.privacyChosen.reduce(0) { $0 + $1.size }))").foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Effacer les traces") { m.confirm = "privacy" }.buttonStyle(GlassButtonStyle(prominent: true)).disabled(m.privacyChosen.isEmpty)
                }
            }
        }
        .modifier(ConfirmTrash(confirm: $m.confirm, id: "privacy", count: m.privacyChosen.count, bytes: m.privacyChosen.reduce(0) { $0 + $1.size }, permanent: true) { m.cleanPrivacy() })
        .overlay { if !m.privacyScanned { ScanPrompt(symbol: "hand.raised.slash.fill", colors: [Color(hex: 0xFF5FA2), Color(hex: 0x8A4DFF)], title: "Confidentialité", text: "Repérez l'historique, les cookies et les documents récents laissés par vos navigateurs et par macOS. Rien n'est supprimé avant votre confirmation.") { m.scanPrivacy() } } }
    }
}

// MARK: - Pièces jointes Mail

struct MailAttachmentsPage: View {
    @ObservedObject var m: ToolsModel
    @EnvironmentObject var app: AppState
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Pièces jointes Mail",
                  subtitle: "Pièces jointes que Mail a enregistrées sur ce Mac. Les messages ne sont jamais touchés. Avec un compte IMAP (iCloud, Gmail, Outlook…), Mail retéléchargera une pièce jointe supprimée si vous rouvrez le message ; avec un compte POP, elle peut être définitivement perdue : vérifiez avant de cocher. Ce dossier demande l'accès complet au disque.",
                  back: back) {
            HStack {
                Button(m.mailScanned ? "Analyser à nouveau" : "Analyser") { m.scanMail() }.buttonStyle(GlassButtonStyle(prominent: !m.mailScanned)).disabled(m.mailBusy)
                if m.mailBusy { ProgressView().controlSize(.small) }
                if !app.access.granted { Button("Accès complet au disque…") { app.access.showGuide = true }.buttonStyle(GlassButtonStyle()) }
                Spacer()
                if m.mailScanned { Text("\(m.mailItems.count) fichier(s) · \(Fmt.bytes(m.mailItems.reduce(0) { $0 + $1.size }))").foregroundStyle(.white.opacity(0.75)).font(.system(size: 12)) }
            }
            if m.mailScanned && m.mailItems.isEmpty && !m.mailBusy {
                Text(app.access.granted ? "Aucune pièce jointe locale trouvée." : "Aucune pièce jointe visible : autorisez l'accès complet au disque pour que MacSpruce puisse lire les dossiers de Mail.").foregroundStyle(.white)
            }
            if !m.mailItems.isEmpty {
                HStack(spacing: 10) {
                    TextField("Rechercher un nom de fichier", text: $m.mailQuery).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    Picker("Trier par", selection: $m.mailSort) { ForEach(ToolsModel.MailSort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .frame(width: 190)
                    Button { m.mailAscending.toggle() } label: { Image(systemName: m.mailAscending ? "arrow.up" : "arrow.down") }
                        .buttonStyle(GlassButtonStyle()).help(m.mailAscending ? "Ordre croissant" : "Ordre décroissant")
                    Spacer()
                    Button("Tout cocher") { m.mailSelection.formUnion(m.visibleMail.map(\.id)) }.buttonStyle(.link)
                    Button("Tout décocher") { m.mailSelection = [] }.buttonStyle(.link)
                }
                GlassCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(m.visibleMail.prefix(500)) { it in
                            HStack(spacing: 10) {
                                tick($m.mailSelection, it.id)
                                fileIcon(it.url)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(it.url.lastPathComponent).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                                    Text(it.reason + (it.lastModified.map { " · \(Fmt.relative($0))" } ?? "")).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                                }
                                Spacer()
                                Text(Fmt.bytes(it.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                                Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([it.url]) }.buttonStyle(GlassButtonStyle())
                            }
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            Divider().overlay(.white.opacity(0.07))
                        }
                    }
                }
            }
            if let msg = m.mailMessage { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
            if !m.mailItems.isEmpty {
                HStack {
                    Text("\(m.mailChosen.count) sélectionnée(s) · \(Fmt.bytes(m.mailChosen.reduce(0) { $0 + $1.size }))").foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Placer dans la Corbeille") { m.confirm = "mail" }.buttonStyle(GlassButtonStyle(prominent: true)).disabled(m.mailChosen.isEmpty)
                }
            }
        }
        .modifier(ConfirmTrash(confirm: $m.confirm, id: "mail", count: m.mailChosen.count, bytes: m.mailChosen.reduce(0) { $0 + $1.size }) { m.trashMail() })
        .overlay { if !m.mailScanned { ScanPrompt(symbol: "envelope.fill", colors: [Color(hex: 0x56C2FF), Color(hex: 0x2F6BFF)], title: "Pièces jointes Mail", text: "Retrouvez les pièces jointes que Mail a téléchargées sur ce Mac. Elles restent dans vos e-mails ; Mail les retélécharge à l'ouverture.") { m.scanMail() } } }
    }
}

// MARK: - Instantanés Time Machine

struct SnapshotsPage: View {
    @ObservedObject var m: ToolsModel
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Instantanés Time Machine",
                  subtitle: "Instantanés locaux que macOS conserve sur ce disque (restauration de versions de fichiers). macOS les supprime seul quand il manque de place. Les supprimer libère de l'espace, mais vous ne pourrez plus revenir à ces versions locales. macOS n'indique pas la taille de chaque instantané. La suppression demande le mot de passe administrateur.",
                  back: back) {
            HStack {
                Button(m.tmScanned ? "Actualiser" : "Analyser") { m.scanSnapshots() }.buttonStyle(GlassButtonStyle(prominent: !m.tmScanned)).disabled(m.tmBusy)
                if m.tmBusy { ProgressView().controlSize(.small) }
            }
            if let e = m.tmError { Text(e).foregroundStyle(.yellow).font(.system(size: 12)) }
            if m.tmScanned && m.tmDates.isEmpty && m.tmError == nil { Text("Aucun instantané local : rien à supprimer.").foregroundStyle(.white) }
            if !m.tmDates.isEmpty {
                GlassCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(m.tmDates, id: \.self) { d in
                            HStack(spacing: 10) {
                                tick($m.tmSelection, d)
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.white.opacity(0.8))
                                Text(Self.pretty(d)).foregroundStyle(.white)
                                Spacer()
                                Text(d).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
                            }
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            Divider().overlay(.white.opacity(0.07))
                        }
                    }
                }
            }
            if let msg = m.tmMessage { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
            if !m.tmDates.isEmpty {
                HStack {
                    Button("Tout sélectionner") { m.tmSelection = Set(m.tmDates) }.buttonStyle(.link)
                    Text("\(m.tmSelection.count) instantané(s) sélectionné(s)").foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Supprimer (mot de passe requis)") { m.confirm = "tm" }.buttonStyle(GlassButtonStyle(prominent: true)).disabled(m.tmSelection.isEmpty || m.tmBusy)
                }
            }
        }
        .alert("Supprimer \(m.tmSelection.count) instantané(s) local(aux) ?", isPresented: Binding(get: { m.confirm == "tm" }, set: { if !$0 { m.confirm = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { m.deleteSnapshots() }
        } message: { Text("Cette suppression est définitive (elle ne passe pas par la Corbeille). Vos sauvegardes Time Machine sur disque externe ne sont pas concernées.") }
        .overlay { if !m.tmScanned { ScanPrompt(symbol: "clock.arrow.circlepath", colors: [Color(hex: 0x3DDC97), Color(hex: 0x1AA6B7)], title: "Instantanés Time Machine", text: "Listez les instantanés locaux que Time Machine garde sur ce Mac et qui occupent de l'espace. Vos sauvegardes sur disque externe ne sont pas concernées.") { m.scanSnapshots() } } }
    }

    static func pretty(_ d: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"
        guard let date = f.date(from: d) else { return d }
        let o = DateFormatter(); o.dateStyle = .long; o.timeStyle = .medium; o.locale = Locale(identifier: "fr_FR")
        return o.string(from: date)
    }
}

// MARK: - Binaires universels

struct UniversalBinaryPage: View {
    @ObservedObject var m: ToolsModel
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Binaires universels",
                  subtitle: "Certaines applications embarquent deux versions : Apple silicon et Intel. Sur un Mac à puce Apple, la partie Intel est inutile. Seules les applications tierces hors Mac App Store sont proposées. Pour chaque application, MacSpruce travaille sur une copie, retire la partie Intel, la re-signe localement (signature ad hoc), vérifie le résultat, puis place l'original dans la Corbeille (restaurable). Attention : la re-signature peut faire redemander certaines autorisations (accès aux fichiers, trousseau) et peut perturber les mises à jour automatiques de l'application (réinstallez-la au besoin). L'espace n'est libéré qu'une fois la Corbeille vidée.",
                  back: back) {
            HStack {
                Button(m.ubScanned ? "Analyser à nouveau" : "Analyser") { m.scanUniversal() }.buttonStyle(GlassButtonStyle(prominent: !m.ubScanned)).disabled(m.ubBusy)
                if m.ubBusy { ProgressView().controlSize(.small); Text(m.ubStatus).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
            }
            if m.ubScanned && m.ubApps.isEmpty && !m.ubBusy { Text("Aucune application tierce à alléger.").foregroundStyle(.white) }
            if !m.ubApps.isEmpty {
                GlassCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(m.ubApps) { a in
                            HStack(spacing: 10) {
                                tick($m.ubSelection, a.id, allowed: a.blocker == nil)
                                fileIcon(a.url)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).foregroundStyle(.white)
                                    Text(a.blocker ?? "Partie Intel retirable").font(.system(size: 11)).foregroundStyle(a.blocker == nil ? .white.opacity(0.55) : .yellow.opacity(0.9))
                                }
                                Spacer()
                                Text(ByteFormat.string(a.savings)).foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            Divider().overlay(.white.opacity(0.07))
                        }
                    }
                }
                HStack {
                    Text("\(m.ubSelection.count) sélectionnée(s) · \(ByteFormat.string(m.ubApps.filter { m.ubSelection.contains($0.id) }.reduce(0) { $0 + $1.savings }))").foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Alléger…") { m.confirm = "universal" }.buttonStyle(GlassButtonStyle(prominent: true)).disabled(m.ubSelection.isEmpty || m.ubBusy)
                }
            }
            if let msg = m.ubMessage, !msg.isEmpty { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
        }
        .alert("Alléger \(m.ubSelection.count) application(s) ?", isPresented: Binding(get: { m.confirm == "universal" }, set: { if !$0 { m.confirm = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button("Alléger") { m.thinSelected() }
        } message: { Text("Une copie sans la partie Intel est créée, re-signée et vérifiée. L'original est placé dans la Corbeille. Les applications ouvertes sont refusées.") }
        .overlay { if !m.ubScanned { ScanPrompt(symbol: "cpu.fill", colors: [Color(hex: 0xFF8A4D), Color(hex: 0xE5484D)], title: "Binaires universels", text: "Trouvez les applications qui embarquent une version Intel inutile sur votre Mac à puce Apple, et allégez-les.") { m.scanUniversal() } } }
    }
}

// MARK: - Docker et simulateurs

struct DevToolsPage: View {
    @ObservedObject var m: ToolsModel
    let back: () -> Void
    var body: some View {
        ToolShell(title: "Docker et simulateurs",
                  subtitle: "Libérez le cache Docker et supprimez les simulateurs Xcode devenus inutilisables. Les volumes Docker (vos données) ne sont jamais touchés. Ces nettoyages sont définitifs, ils ne passent pas par la Corbeille.",
                  back: back) {
            HStack {
                Button(m.devScanned ? "Actualiser" : "Analyser") { m.scanDev() }.buttonStyle(GlassButtonStyle(prominent: !m.devScanned)).disabled(m.devBusy)
                if m.devBusy { ProgressView().controlSize(.small) }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Docker").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    if let e = m.devError { Text(e).foregroundStyle(.yellow).font(.system(size: 12)) }
                    ForEach(m.devRows) { r in
                        HStack { Text(r.type).foregroundStyle(.white); Spacer()
                            Text("\(r.size) · récupérable : \(r.reclaimable)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
                    }
                    if !m.devRows.isEmpty {
                        Divider().overlay(.white.opacity(0.1))
                        ForEach(DockerTool.Prune.allCases, id: \.self) { k in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(k.title).foregroundStyle(.white)
                                    Text(k.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                                }
                                Spacer()
                                Button("Nettoyer") { m.pendingPrune = k }.buttonStyle(GlassButtonStyle()).disabled(m.devBusy)
                            }
                        }
                    }
                }
            }
            GlassCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Simulateurs Xcode").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text("Occupation : \(ByteFormat.string(m.simSize)). Supprime uniquement les simulateurs inutilisables (runtime absent).").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button("Supprimer les inutilisables") { m.confirm = "sim" }.buttonStyle(GlassButtonStyle()).disabled(m.devBusy || !SimulatorTool.available())
                }
            }
            if let msg = m.devMessage { Text(msg).font(.system(size: 12)).foregroundStyle(.green) }
        }
        .alert("Nettoyer « \(m.pendingPrune?.title ?? "") » ?", isPresented: Binding(get: { m.pendingPrune != nil }, set: { if !$0 { m.pendingPrune = nil } })) {
            Button("Annuler", role: .cancel) { m.pendingPrune = nil }
            Button("Nettoyer", role: .destructive) { if let k = m.pendingPrune { m.runPrune(k) }; m.pendingPrune = nil }
        } message: { Text(m.pendingPrune?.detail ?? "") }
        .alert("Supprimer les simulateurs inutilisables ?", isPresented: Binding(get: { m.confirm == "sim" }, set: { if !$0 { m.confirm = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { m.deleteUnavailableSimulators() }
        } message: { Text("Action définitive. Les simulateurs fonctionnels ne sont pas concernés.") }
        .overlay { if !m.devScanned { ScanPrompt(symbol: "shippingbox.fill", colors: [Color(hex: 0x4DA3FF), Color(hex: 0x6A4DFF)], title: "Docker et simulateurs", text: "Mesurez le cache Docker et les simulateurs Xcode inutilisables, puis nettoyez ce qui est sans danger. Les volumes Docker ne sont jamais touchés.") { m.scanDev() } } }
    }
}
