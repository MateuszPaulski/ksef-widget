import AppKit
import KsefCore

private let quitWaitTenths = 80

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var statusMenu: StatusMenu?
    private var settingsWindow: SettingsWindowController?
    private var scheduler: NSBackgroundActivityScheduler?
    private var iconTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var quitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        let state = model.settingsState
        let configured = state.isConfigured
        let verified = state.settings?.verified ?? false
        logger.notice("launch configured=\(configured) verified=\(verified)")

        let settingsWindow = SettingsWindowController(
            app: model, didChange: { [weak self] in self?.statusMenu?.refreshIcon() }, didVerify: { [weak self] in self?.tick("verified") }
        )
        self.settingsWindow = settingsWindow
        statusMenu = StatusMenu(
            content: { [unowned self] in menuContent() },
            fetchNow: { [unowned self] in fetch("manual") },
            openSettings: { settingsWindow.show() },
            openInvoiceFolder: { [unowned self] in openInvoiceFolder() },
            openLink: { [unowned self] in openLink($0) },
            refreshFacts: { [unowned self] in refreshHealth() }
        )
        startIconTimer()
        startScheduler()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.tick("wake") }
        }

        guard configured else {
            settingsWindow.show()
            return
        }
        Task { await prepareConfiguredLaunch(state) }
    }

    // A run in progress is asked to stop at its next invoice, and the app quits when it has, or after 8 seconds: the
    // installer waits 10. What was saved but not announced by then is announced by the next run (the announce mark).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.gate.isRunning else { return .terminateNow }
        guard !quitting else { return .terminateLater }
        quitting = true
        logger.notice("quit requested during a run")
        model.gate.stopSignal.request()
        Task {
            var tenths = 0
            while model.gate.isRunning, tenths < quitWaitTenths {
                try? await Task.sleep(for: .milliseconds(100))
                tenths += 1
            }
            logger.notice("quit after waiting \(Double(tenths) / 10, format: .fixed(precision: 1), privacy: .public) s for the run")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // A widget click starts the app with the row's URL. Only allow-listed KSeF links are opened. Logs never carry
    // the full URL: it contains a NIP.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(openLink)
    }

    private func openLink(_ url: URL) {
        if KsefLink.isAllowed(url) {
            NSWorkspace.shared.open(url)
            logger.notice("opened host=\(url.host ?? "", privacy: .public)")
        } else {
            logger.notice("ignored URL scheme=\(url.scheme ?? "", privacy: .public) host=\(url.host ?? "", privacy: .public)")
        }
    }

    // An accessory app has no menu bar, but the settings window still needs Cmd+V for the password field.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edycja")
        edit.addItem(withTitle: "Cofnij", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Wytnij", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopiuj", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Wklej", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Zaznacz wszystko", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        let mainMenu = NSMenu()
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    private func startScheduler() {
        let scheduler = NSBackgroundActivityScheduler(identifier: "local.ksef-daily-fetch.app.tick")
        scheduler.interval = 900
        scheduler.tolerance = 300
        scheduler.repeats = true
        scheduler.qualityOfService = .utility
        scheduler.schedule { [weak self] completion in
            Task { @MainActor in self?.tick("schedule") }
            completion(.finished)
        }
        self.scheduler = scheduler
    }

    // The icon follows the health model, which has time-based issues (a stuck run, stale data), so it is re-checked
    // without waiting for an event. The timer reads local files and the notification settings only.
    private func startIconTimer() {
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshHealth() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        iconTimer = timer
    }

    private func refreshHealth() {
        Task {
            if model.settingsState.isConfigured { await model.refreshNotificationSettings() }
            statusMenu?.refreshIcon()
        }
    }

    // The Keychain and the invoice folder are read here, while the owner is at the Mac, so a permission prompt
    // after a rebuild never appears inside an unattended run.
    private func prepareConfiguredLaunch(_ state: SettingsState) async {
        await model.refreshNotificationSettings()
        let dataDir = state.settings?.dataDir
        let generation = model.passwords.generation
        let password = await Task.detached { () -> Result<String, Error> in
            if let dataDir {
                let url = URL(fileURLWithPath: dataDir)
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                _ = try? FileManager.default.contentsOfDirectory(atPath: url.path)
            }
            return Result { try KeychainSecretStore().readKeyPassword() }
        }.value
        switch password {
        case .success(let password): model.passwords.store(password, readAt: generation)
        case .failure(let error): logger.notice("password not read at launch: \(errorMessage(error), privacy: .public)")
        }
        tick("launch")
    }

    private func tick(_ trigger: String) {
        let lastRunAt = RunSchedule.lastRunAt(snapshot: model.paths.snapshot, lastRunEnd: model.lastRunEnd)
        guard shouldFetch(state: model.settingsState, lastRunAt: lastRunAt, now: Date()) else { return }
        logger.notice("tick trigger=\(trigger, privacy: .public) due=true")
        fetch(trigger)
    }

    private func fetch(_ trigger: String) {
        Task {
            let ran = await model.gate.runIfIdle {
                statusMenu?.refreshIcon()
                await model.fetch(trigger: trigger)
            }
            if !ran { logger.notice("fetch skipped trigger=\(trigger, privacy: .public) busy=true") }
            statusMenu?.refreshIcon()
        }
    }

    private func openInvoiceFolder() {
        guard let settings = model.settingsState.settings else { return }
        let url = URL(fileURLWithPath: settings.dataDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    private func menuContent() -> MenuContent {
        let now = Date()
        let snapshot = SnapshotFile.load(from: model.paths.snapshot)
        let status = menuStatus(
            state: model.settingsState, gateRunning: model.gate.isRunning, snapshot: readSnapshotStatus(model.paths.snapshot)
        )
        let facts = model.healthFacts(now: now)
        return MenuContent(
            status: status,
            menu: MenuModel.make(snapshot, facts: facts, now: now, showsOutcome: status.showsOutcome),
            iconWarns: iconWarns(health(snapshot, facts: facts, now: now)),
            version: versionLine(Bundle.main.infoDictionary)
        )
    }
}
