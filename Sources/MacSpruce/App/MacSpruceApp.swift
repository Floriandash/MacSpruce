import SwiftUI
import ServiceManagement
import MacSpruceCore

@main
struct MacSpruceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState()
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue
    @AppStorage("showMenuBar") private var showMenuBar = true

    init() { LegacyMigration.run() }

    private var scheme: ColorScheme? { AppearancePreference(rawValue: appearance)?.colorScheme }

    var body: some Scene {
        Window("MacSpruce", id: "main") {
            RootView()
                .background(OpenWindowInstaller())
                .environmentObject(app)
                .preferredColorScheme(scheme)
                .task {
                    if CommandLine.arguments.contains("--clamav-selftest") { await ClamAVSelfTest.run(); AppQuit.now(); return }
                    if CommandLine.arguments.contains("--updates-check") { await ModulesCheck.updates(); AppQuit.now(); return }
                    if CommandLine.arguments.contains("--modules-check") { await ModulesCheck.run(); AppQuit.now(); return }
                    if let i = CommandLine.arguments.firstIndex(of: "--scan-bench") {
                        await ScanBench.run(mode: CommandLine.arguments.dropFirst(i + 1).first ?? "quick"); AppQuit.now(); return
                    }
                    if OffscreenRenderer.handleArguments(app: app) { AppQuit.now(); return }
                    await UpdateModel.shared.launchCheck()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Analyse") {
                Button("Entretien intelligent") { app.selection = .smartCare; app.runJunkScan(auto: true) }
                    .keyboardShortcut("r", modifiers: [.command])
                Button("Arrêter l'analyse") { app.cleanup.cancel(); app.clutter.cancel() }
                    .keyboardShortcut(".", modifiers: [.command])
            }
        }

        MenuBarExtra("MacSpruce", systemImage: "sparkles", isInserted: $showMenuBar) {
            MenuBarPanel(metrics: app.metrics)
                .environmentObject(app)
                .preferredColorScheme(scheme)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(app).preferredColorScheme(scheme)
        }
    }
}

extension Notification.Name { static let macSpruceOpenURL = Notification.Name("macspruce.openURL") }

/// Ancien nom de l'app (« PureMac ») : reprend les données (signatures ClamAV, journal, réglages) dans le dossier « MacSpruce ».
enum LegacyMigration {
    static func run() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = base.appendingPathComponent("PureMac"), new = base.appendingPathComponent("MacSpruce")
        if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new) }
    }
}

/// Arrêt réel de MacSpruce (bouton ⏻, mise à jour, outils en ligne de commande). Un « Quitter » ordinaire ne fait que fermer la fenêtre.
enum AppQuit {
    static var forced = false
    static var allowFile: URL { ClamAVPaths.supportDirectory.appendingPathComponent("allow-quit") }
    static func now() { forced = true; NSApp.terminate(nil) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var showMenuBar: Bool { UserDefaults.standard.object(forKey: "showMenuBar") as? Bool ?? true }

    func application(_ application: NSApplication, open urls: [URL]) {
        NotificationCenter.default.post(name: .macSpruceOpenURL, object: urls)
    }

    func applicationWillTerminate(_ notification: Notification) { ClamDaemon.shared.stop() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == AEKeyword(keyAELaunchedAsLogInItem)
        if atLogin && showMenuBar {
            // Lancement à l'ouverture de session : seulement la barre de menus, sans fenêtre ni icône dans le Dock.
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { NSApp.windows.filter(WindowOpener.isMain).forEach { $0.close() } }
        } else {
            // Exécutable SwiftPM lancé hors bundle : forcer une app normale (Dock + fenêtre au premier plan).
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        // Fenêtre fermée : MacSpruce reste dans la barre de menus (sans icône dans le Dock) tant que l'option est active.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let w = n.object as? NSWindow, w.canBecomeMain, self.showMenuBar else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }

    /// Cmd+Q ou « Quitter » du Dock : si la barre de menus est active, MacSpruce ferme sa fenêtre et reste dans la barre de menus.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        let systemShutdown = [AEKeyword(kAEShutDown), AEKeyword(kAERestart), AEKeyword(kAEReallyLogOut)].contains { $0 == reason }
        let fm = FileManager.default
        if AppQuit.forced || !showMenuBar || systemShutdown { return .terminateNow }
        if fm.fileExists(atPath: AppQuit.allowFile.path) { try? fm.removeItem(at: AppQuit.allowFile); return .terminateNow }
        NSApp.windows.filter(WindowOpener.isMain).forEach { $0.close() }
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WindowOpener.show() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuBarPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var metrics: LiveMetrics
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var devices: [ConnectedDevice]? = nil
    @State private var speed: SpeedTest.Result?
    @State private var testing = false
    @State private var speedFailed = false
    private let link = Color(hex: 0x7CC8FF)

    var body: some View {
        let health = app.health
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Santé du Mac :").font(.system(size: 19, weight: .semibold))
                        Text(health.label).font(.system(size: 19, weight: .semibold)).foregroundStyle(Color(hex: 0x6FF0DA))
                    }
                    Text(SystemMetrics.modelName).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Image(systemName: "laptopcomputer").font(.system(size: 38, weight: .light))
                    .foregroundStyle(LinearGradient(colors: [Color(hex: 0xBDF5FF), Color(hex: 0x6FA8FF)], startPoint: .top, endPoint: .bottom))
            }
            .padding(.top, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                card(icon: "internaldrive", title: metrics.disk?.volumeName ?? "Disque") {
                    Text(metrics.disk.map { "Disponible : \(Fmt.bytes($0.available))" } ?? "—")
                        .font(.system(size: 13)).foregroundStyle(Color(hex: 0xF3C14B))
                    Spacer(minLength: 0)
                    action("Libérer") { go(.cleanup) }
                }
                card(icon: "memorychip", title: "Mémoire") {
                    Text(metrics.memory.map { "Pression : \(Fmt.percent($0.pressure))" } ?? "—").font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
                    Spacer(minLength: 0)
                    action("Examiner") { go(.performance) }
                }
                card(icon: batteryIcon, title: "Batterie", trailing: metrics.battery.map { "\($0.percent) %" }) {
                    Text(metrics.battery.map { $0.isCharging ? "Recharge en cours" : $0.isPluggedIn ? "Branché sur secteur" : "Aucune recharge en cours" } ?? "Non détectée")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
                    Spacer(minLength: 0)
                }
                card(icon: "cpu", title: "Processeur") {
                    Text("Charge : \(Fmt.percent(metrics.cpu))").font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).monospacedDigit()
                    Spacer(minLength: 0)
                }
                card(icon: "wifi", title: "Wi-Fi") {
                    Label("\(Fmt.bytes(Int64(metrics.upRate)))/s", systemImage: "arrow.up").font(.system(size: 13)).monospacedDigit()
                    Label("\(Fmt.bytes(Int64(metrics.downRate)))/s", systemImage: "arrow.down").font(.system(size: 13)).monospacedDigit()
                    if let speed {
                        Text("Test : ↓ \(SpeedTest.format(speed.down)) · ↑ \(SpeedTest.format(speed.up))").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                    } else if speedFailed {
                        Text("Test impossible.").font(.system(size: 11)).foregroundStyle(.yellow)
                    }
                    Spacer(minLength: 0)
                    action(testing ? "Test en cours…" : "Tester la vitesse") { runSpeedTest() }.disabled(testing)
                }
                devicesCard
            }
            Divider().overlay(.white.opacity(0.15))
            HStack {
                MacSpruceLogo(size: 30)
                Spacer()
                Button("Ouvrir MacSpruce") { WindowOpener.show(openWindow) }
                    .buttonStyle(.plain).font(.system(size: 14, weight: .medium))
                Spacer()
                Button { WindowOpener.showSettings(openSettings) } label: { Image(systemName: "gearshape.fill").frame(width: 28, height: 28) }
                    .buttonStyle(GlassButtonStyle())
                    .help("Réglages")
            }
        }
        .padding(16)
        .frame(width: 440)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(hex: 0x3B1A8C), Color(hex: 0x1A0B4A)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .onAppear { WindowOpener.open = { openWindow(id: "main") } }
        .task {
            while !Task.isCancelled {
                devices = await BluetoothDevices.read()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private var batteryIcon: String {
        guard let b = metrics.battery else { return "battery.0percent" }
        return b.isCharging ? "battery.100percent.bolt" : b.percent > 75 ? "battery.100percent" : b.percent > 40 ? "battery.50percent" : "battery.25percent"
    }

    private func go(_ section: AppSection) {
        app.selection = section
        WindowOpener.show(openWindow)
    }

    private func runSpeedTest() {
        testing = true; speedFailed = false; speed = nil
        Task {
            let r = await SpeedTest.run()
            speed = r; speedFailed = (r == nil); testing = false
        }
    }

    private var devicesCard: some View {
        card(icon: nil, title: "Appareils connectés") {
            if let devices {
                if devices.isEmpty { Text("Aucun appareil connecté").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
                ForEach(devices.prefix(4)) { d in
                    HStack(spacing: 6) {
                        Image(systemName: Self.deviceIcon(d.name)).frame(width: 18)
                        Text(d.name).font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 4)
                        if let b = d.battery { Text("\(b) %").font(.system(size: 13, weight: .medium)).monospacedDigit() }
                    }
                }
            } else {
                Text("Lecture…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
        }
    }

    private static func deviceIcon(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods") { return "airpodspro" }
        if n.contains("mouse") || n.contains("souris") { return "computermouse" }
        if n.contains("keyboard") || n.contains("clavier") { return "keyboard" }
        if n.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if n.contains("iphone") { return "iphone" }
        return "dot.radiowaves.left.and.right"
    }

    private func card<C: View>(icon: String?, title: String, trailing: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 20)).frame(width: 26).opacity(0.85) }
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let trailing { Text(trailing).font(.system(size: 14, weight: .medium)).monospacedDigit() }
            }
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.1), lineWidth: 1))
    }

    private func action(_ title: String, _ run: @escaping () -> Void) -> some View {
        HStack { Spacer(); Button(title, action: run).buttonStyle(.plain).font(.system(size: 14, weight: .medium)).foregroundStyle(link) }
    }
}

/// Ouvre (ou ramène au premier plan) la fenêtre principale, même après sa fermeture ou depuis la barre de menus seule.
enum WindowOpener {
    static var open: (() -> Void)?
    static func isMain(_ w: NSWindow) -> Bool { w.title == "MacSpruce" }

    static func show(_ openWindow: OpenWindowAction? = nil) {
        NSApp.setActivationPolicy(.regular)
        if let w = NSApp.windows.first(where: isMain) { w.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if !NSApp.windows.contains(where: { isMain($0) && $0.isVisible }) {
                if let openWindow { openWindow(id: "main") } else { open?() }
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}

extension WindowOpener {
    /// Ouvre les Réglages même quand MacSpruce n'est que dans la barre de menus (le lien SwiftUI ne fonctionne alors pas).
    static func showSettings(_ openSettings: OpenSettingsAction) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

struct OpenWindowInstaller: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Color.clear.onAppear { WindowOpener.open = { openWindow(id: "main") } } }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0" }
}

@MainActor
final class UpdateModel: ObservableObject {
    static let shared = UpdateModel()
    enum State: Equatable { case idle, checking, upToDate, noRelease, available(ReleaseInfo), installing, failed(String) }
    @Published var state = State.idle
    /// Réglages : vérification au lancement et installation automatique (désactivées par défaut).
    static let checkKey = "autoCheckUpdates", installKey = "autoInstallUpdates"

    func check(silent: Bool = false) async {
        if !silent { state = .checking }
        do {
            guard let r = try await UpdateChecker.latest() else { state = silent ? .idle : .noRelease; return }
            if UpdateChecker.isNewer(r.version, than: AppInfo.version) {
                state = .available(r)
                if silent && UserDefaults.standard.bool(forKey: Self.installKey) { await install(r, silent: true) }
            } else {
                state = silent ? .idle : .upToDate
            }
        } catch {
            state = silent ? .idle : .failed("Impossible de joindre GitHub : \(error.localizedDescription)")
        }
    }

    func install(_ r: ReleaseInfo, silent: Bool = false) async {
        state = .installing
        do {
            let app = try await UpdateInstaller.prepare(r)
            try UpdateInstaller.installAndRelaunch(app)
        } catch {
            state = silent ? .available(r) : .failed(error.localizedDescription)
        }
    }

    func launchCheck() async {
        let d = UserDefaults.standard
        if d.bool(forKey: Self.checkKey) { await check(silent: true) }
    }
}

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("autoClean") private var autoClean = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var sentinel = TrashSentinel.isEnabled
    @State private var healthWatch = HealthWatcher.isEnabled
    @EnvironmentObject var app: AppState
    @ObservedObject private var updater = UpdateModel.shared
    @AppStorage(UpdateModel.checkKey) private var autoCheck = false
    @AppStorage(UpdateModel.installKey) private var autoInstall = false

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Impossible de modifier le lancement à l'ouverture de session : \(error.localizedDescription). L'application doit être dans le dossier Applications."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var body: some View {
        TabView {
            Form {
                Picker("Apparence", selection: $appearance) {
                    ForEach(AppearancePreference.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Afficher MacSpruce dans la barre de menus", isOn: $showMenuBar)
                Text("Fenêtre fermée, MacSpruce reste dans la barre de menus (sans icône dans le Dock). « Quitter » dans le panneau l'arrête complètement.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Lancer MacSpruce à l'ouverture de session (barre de menus seulement)", isOn: Binding(
                    get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Proposer de supprimer les restes d'une application jetée à la Corbeille", isOn: Binding(
                    get: { sentinel }, set: { sentinel = $0; UserDefaults.standard.set($0, forKey: TrashSentinel.enabledKey); app.sentinel.apply() }))
                Text("Détection après coup, avec accord de votre part. Nécessite l'accès complet au disque pour lire la Corbeille.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Prévenir si le disque, la mémoire ou la batterie posent problème", isOn: Binding(
                    get: { healthWatch }, set: { healthWatch = $0; UserDefaults.standard.set($0, forKey: HealthWatcher.enabledKey); app.healthWatcher.apply() }))
                Text("Notifications seulement, tant que MacSpruce tourne (fenêtre fermée comprise). Ce n'est pas un service système : « Quitter complètement » l'arrête.")
                    .font(.caption).foregroundStyle(.secondary)
                AdminHelperSection()
                Button("Quitter complètement MacSpruce") { AppQuit.now() }
            }
            .padding(20)
            .tabItem { Label("Général", systemImage: "gearshape") }

            Form {
                Toggle("Supprimer automatiquement les déchets techniques", isOn: $autoClean)
                Text("Caches, journaux et fichiers temporaires régénérables : supprimés directement par l'Entretien intelligent et le Nettoyage, après vérification de sécurité. Désactivé, tout passe par la Corbeille.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Vos fichiers personnels (gros fichiers, téléchargements, documents) ne sont jamais supprimés automatiquement : sélection, confirmation, puis Corbeille.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
            .tabItem { Label("Nettoyage", systemImage: "sparkles") }

            ProtectionSettingsForm()
                .tabItem { Label("Protection", systemImage: "shield") }

            Form {
                LabeledContent("Version installée", value: AppInfo.version)
                HStack {
                    Button("Rechercher une mise à jour") { Task { await updater.check() } }.disabled(updater.state == .checking)
                    if updater.state == .checking { ProgressView().controlSize(.small) }
                }
                switch updater.state {
                case .upToDate: Label("MacSpruce est à jour.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .noRelease: Text("Aucune version publiée (ou dépôt encore privé : les mises à jour fonctionneront une fois le dépôt public).").foregroundStyle(.secondary)
                case .failed(let m): Text(m).foregroundStyle(.red)
                case .available(let r):
                    Label("Version \(r.version) disponible", systemImage: "arrow.down.circle.fill").foregroundStyle(.blue)
                    if !r.notes.isEmpty { Text(r.notes).font(.caption).lineLimit(6) }
                    HStack {
                        Button("Installer et relancer") { Task { await updater.install(r) } }
                        Button("Télécharger la mise à jour") { NSWorkspace.shared.open(r.zipURL ?? r.pageURL) }
                    }
                    Text("L'installation automatique n'a lieu que si la mise à jour porte la même signature que cette application ; sinon, installez le DMG à la main.")
                        .font(.caption).foregroundStyle(.secondary)
                case .installing:
                    HStack { ProgressView().controlSize(.small); Text("Téléchargement et vérification…") }
                default: EmptyView()
                }
                Toggle("Rechercher les mises à jour au lancement", isOn: $autoCheck)
                Toggle("Installer automatiquement les mises à jour", isOn: $autoInstall).disabled(!autoCheck)

                Text("La recherche interroge uniquement GitHub (releases publiques), à votre demande, sans envoyer d'information personnelle.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
            .tabItem { Label("Mise à jour", systemImage: "arrow.triangle.2.circlepath") }

            AISettingsForm()
                .tabItem { Label("Assistant IA", systemImage: "sparkles") }

            Form {
                LabeledContent("Suppression", value: "Déchets techniques : automatique · Fichiers personnels : Corbeille")
                LabeledContent("Corbeille", value: "Jamais vidée par MacSpruce")
                LabeledContent("Télémétrie", value: "Aucune")
                LabeledContent("Compte", value: "Aucun compte requis")
                LabeledContent("Données envoyées", value: "Aucune, sauf assistant IA activé par vous (à chaque clic)")
            }
            .padding(20)
            .tabItem { Label("Confidentialité", systemImage: "hand.raised") }
        }
        .frame(width: 620, height: 560)
    }
}

/// `MacSpruce --clamav-selftest` : vérifie le vrai ClamAV de bout en bout (fichier de test EICAR, inoffensif).
enum ClamAVSelfTest {
    static func run() async {
        func say(_ s: String) { print(s); fflush(stdout) }
        guard let inst = await ClamAVLocator.locate() else { say("SELFTEST ÉCHEC : ClamAV introuvable"); return }
        say("moteur : \(inst.version)")
        if !ClamAVPaths.hasSignatures() {
            say("téléchargement des signatures…")
            do { _ = try await ClamAVLocator.updateSignatures(inst) } catch { say("SELFTEST ÉCHEC mise à jour : \(error.localizedDescription)"); return }
        }
        say("signatures : \(ClamAVPaths.signatureDate().map { "\($0)" } ?? "?")")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MacSpruceSelfTest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let eicar = "X5O!P%@AP[4\\PZX54(P^)7CC)7}$" + "EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
        try? eicar.write(to: dir.appendingPathComponent("test-eicar.com"), atomically: true, encoding: .utf8)
        try? "bonjour".write(to: dir.appendingPathComponent("propre.txt"), atomically: true, encoding: .utf8)
        do {
            let r = try await ClamAVScanner(installation: inst).scan(paths: [dir])
            say("analysés : \(r.scanned) · menaces : \(r.detections.map { "\(($0.path as NSString).lastPathComponent) → \($0.signature)" })")
            let ok = r.scanned == 2 && r.detections.count == 1 && r.detections[0].path.hasSuffix("test-eicar.com")
            say(ok ? "SELFTEST OK" : "SELFTEST ÉCHEC : résultat inattendu")
        } catch { say("SELFTEST ÉCHEC analyse : \(error.localizedDescription)") }
    }
}

/// `MacSpruce --scan-bench quick|balanced|deep` : chronomètre deux analyses réelles consécutives (le cache est vidé avant).
enum ScanBench {
    static func run(mode: String) async {
        func say(_ s: String) { print(s); fflush(stdout) }
        guard let inst = await ClamAVLocator.locate(), ClamAVPaths.hasSignatures() else { say("ClamAV ou signatures absents"); return }
        var settings = ProtectionSettings()
        settings.mode = ScanMode(rawValue: mode) ?? .quick
        let plan = ScanPlanner.plan(settings)
        if let c = plan.options.cacheFile { try? FileManager.default.removeItem(at: c) }
        say("mode \(settings.mode.rawValue) · \(plan.paths.count) cible(s) · \(plan.options.workers) processus")
        for n in 1...2 {
            do {
                let r = try await ClamAVScanner(installation: inst, options: plan.options).scan(paths: plan.paths)
                say("analyse \(n) : \(String(format: "%.1f", r.duration)) s · analysés \(r.scanned) · inchangés \(r.unchanged) · menaces \(r.detections.count) · illisibles \(r.errors)")
            } catch { say("analyse \(n) échec : \(error.localizedDescription)"); return }
        }
    }
}

/// `MacSpruce --modules-check` : lecture seule, affiche ce que voient Applications, Télescope et Nettoyage cloud sur ce Mac.
enum ModulesCheck {
    static func run() async {
        func say(_ s: String) { print(s); fflush(stdout) }
        let apps = (try? await AppScanner.scan()) ?? []
        say("applications : \(apps.count) · plus lourdes : " + apps.sorted { $0.size > $1.size }.prefix(3).map { "\($0.name) \(ByteFormat.string($0.size))" }.joined(separator: ", "))
        if let a = apps.first {
            let l = await LeftoverFinder.find(for: a)
            say("restes de \(a.name) : \(l.count) · " + l.prefix(3).map { "\($0.url.lastPathComponent) \(ByteFormat.string($0.size))" }.joined(separator: ", "))
        }
        let orph = await OrphanFinder.find(installed: apps, systemIDs: AppScanner.installedIdentifiers())
        say("restes d'apps désinstallées : \(orph.count) · \(ByteFormat.string(orph.reduce(0) { $0 + $1.size })) · " + orph.prefix(5).map { $0.url.lastPathComponent }.joined(separator: ", "))
        let inst = await InstallerFinder.find()
        say("installeurs : \(inst.count) · \(ByteFormat.string(inst.reduce(0) { $0 + $1.size }))")
        let dl = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let t0 = Date()
        if let d = try? await DuplicateFinder.find(in: dl) { say("doublons (Téléchargements) : \(d.count) groupe(s), \(ByteFormat.string(d.reduce(0) { $0 + $1.wastedBytes })) récupérables en \(Int(Date().timeIntervalSince(t0))) s") }
        let t1 = Date()
        if let s = try? await SimilarImageFinder.find(in: dl) { say("images similaires (Téléchargements) : \(s.count) série(s) en \(Int(Date().timeIntervalSince(t1))) s") }
        let pr = PrivacyScanner.scan()
        say("confidentialité : \(pr.count) fichier(s) · " + Set(pr.map { "\($0.app) \($0.kind)" }).sorted().joined(separator: ", "))
        let ml = await MailAttachmentScanner.scan()
        say("pièces jointes Mail : \(ml.count) · \(ByteFormat.string(ml.reduce(0) { $0 + $1.size }))")
        switch await TimeMachineSnapshots.list() { case .success(let d): say("instantanés Time Machine : \(d.count) \(d.prefix(3))"); case .failure(let e): say("instantanés : erreur \(e.localizedDescription)") }
        say("inutilisées (6 mois) : " + UnusedApps.find(apps).prefix(6).map(\.name).joined(separator: ", "))
        if let inv = try? await CloudScanner.inventory() { say("iCloud : \(inv.fileCount) fichiers · total \(ByteFormat.string(inv.totalBytes)) · sur le Mac \(ByteFormat.string(inv.onMacBytes)) · gros : " + inv.largest.prefix(3).map { "\($0.name) \(ByteFormat.string($0.size)) \($0.onMac ? "local" : "cloud")" }.joined(separator: ", ")) }
        let nodes = (try? await DiskScanner.children(of: FileManager.default.homeDirectoryForCurrentUser)) ?? []
        say("dossier personnel : " + nodes.prefix(4).map { "\($0.name) \(ByteFormat.string($0.size))" }.joined(separator: ", "))
        do {
            let p = try await CloudScanner.providers()
            say("cloud : " + p.map { "\($0.name) \(ByteFormat.string($0.localBytes))" }.joined(separator: ", "))
            let f = try await CloudScanner.downloadedICloudFiles()
            say("fichiers iCloud évacuables : \(f.count) · \(ByteFormat.string(f.reduce(0) { $0 + $1.size }))")
        } catch { say("cloud : \(error.localizedDescription)") }
    }
}

extension ModulesCheck {
    /// `MacSpruce --updates-check` : interroge réellement l'App Store et les flux Sparkle pour les applications installées (lecture seule).
    static func updates() async {
        let apps = (try? await AppScanner.scan()) ?? []
        let r = await AppUpdateChecker.check(apps)
        print("apps \(apps.count) · mises à jour \(r.updates.count) · à jour \(r.upToDate.count) · non vérifiables \(r.unknown.count) · échecs \(r.failed.count)")
        for u in r.updates { print(" - \(u.app.name) \(u.app.version ?? "?") → \(u.latestVersion) (\(u.source.label))") }
        fflush(stdout)
    }
}

struct AdminHelperSection: View {
    @ObservedObject private var helper = PrivilegedHelperManager.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Assistant d'administration").font(.headline)
            Text(helper.label).font(.caption).foregroundStyle(.secondary)
            Text("Une seule autorisation, puis plus de mot de passe pour : vider le cache DNS, libérer la mémoire, réindexer Spotlight, supprimer des instantanés Time Machine. Aucune autre commande n'est acceptée, et seul MacSpruce signé avec votre certificat peut l'appeler.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if helper.status == .enabled {
                    Button("Désactiver") { helper.disable() }
                } else {
                    Button(helper.status == .requiresApproval ? "Ouvrir Réglages Système" : "Activer (une seule fois)") { helper.enable() }
                }
            }
            if let m = helper.message { Text(m).font(.caption).foregroundStyle(.red) }
        }
        .onAppear { helper.refresh() }
    }
}
