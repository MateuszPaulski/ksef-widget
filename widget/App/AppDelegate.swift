import AppKit
import KsefCore

private let quitWaitTenths = 80

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var statusMenu: StatusMenu?
    private var windows: WindowPresenter?
    private var pendingClicks = PendingInvoiceRefs()
    private var scheduler: NSBackgroundActivityScheduler?
    private var iconTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var quitting = false

    // An unconfigured launch never reaches the notification centre.
    func applicationWillFinishLaunching(_ notification: Notification) {
        Notifier.setOpenInvoicesHandler { [weak self] refs in self?.openFromNotification(refs) }
        guard model.settingsState.isConfigured else { return }
        Notifier.installDelegate()
    }

    private func openFromNotification(_ refs: [InvoiceRef]) {
        guard let shown = pendingClicks.receive(refs) else {
            logger.notice("notification click before the window exists: kept")
            return
        }
        windows?.showInvoice(shown, at: 0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        let state = model.settingsState
        let configured = state.isConfigured
        let verified = state.settings?.verified ?? false
        logger.notice("launch configured=\(configured) verified=\(verified)")

        let settingsWindow = SettingsWindowController(
            app: model,
            didChange: { [weak self] in
                self?.statusMenu?.refreshIcon()
                self?.windows?.refreshSummaryIfVisible()
            },
            didVerify: { [weak self] in self?.tick("verified") }
        )
        let windows = WindowPresenter(
            settingsWindow: settingsWindow, summaryWindow: SummaryWindowController(
                app: model, openLink: { [unowned self] in openLink($0) }, openInvoice: { [unowned self] in windows?.showInvoice([$0], at: 0) }
            ),
            invoiceWindow: InvoiceWindowController(
                openLink: { [unowned self] in openLink($0) }, openFolder: { [unowned self] _ in openInvoiceFolder() },
                settings: { [unowned self] in model.settingsState.settings }
            )
        )
        self.windows = windows
        if let kept = pendingClicks.ready() { windows.showInvoice(kept, at: 0) }
        statusMenu = StatusMenu(
            content: { [unowned self] in menuContent() },
            builder: MenuItemBuilder(
                fetchNow: { [unowned self] in fetch("manual") },
                openSummary: { windows.showSummary() },
                openSettings: { windows.showSettings() },
                openInvoiceFolder: { [unowned self] in openInvoiceFolder() },
                openLink: { [unowned self] in openLink($0) },
                openInvoice: { windows.showInvoice([$0], at: 0) },
                copyKsefNumber: { PlainTextPasteboard.general.writeKsefNumber($0) }
            ),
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
            windows.showSettings()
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
    // the full URL: it contains a NIP. A link that matches a stored invoice opens the viewer, any other the browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(openWidgetLink)
    }

    private func openWidgetLink(_ url: URL) {
        guard KsefLink.isAllowed(url) else { return openLink(url) }
        guard let settings = model.settingsState.settings else {
            logger.notice("widget link before settings are ready")
            return openLink(url)
        }
        Task {
            let ref = await Task.detached { invoiceRef(forViewUrl: url, settings: settings) }.value
            if let ref {
                windows?.showInvoice([ref], at: 0)
            } else {
                logger.notice("widget link not in the index")
                openLink(url)
            }
        }
    }

    private func openLink(_ url: URL) {
        if KsefLink.isAllowed(url) {
            NSWorkspace.shared.open(url)
            logger.notice("opened host=\(url.host ?? "", privacy: .public)")
        } else {
            logger.notice("ignored URL scheme=\(url.scheme ?? "", privacy: .public) host=\(url.host ?? "", privacy: .public)")
        }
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
            windows?.refreshSummaryIfVisible()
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
        let state = model.settingsState
        let status = menuStatus(
            state: state, gateRunning: model.gate.isRunning, snapshot: readSnapshotStatus(model.paths.snapshot)
        )
        let facts = model.healthFacts(now: now)
        return MenuContent(
            status: status,
            menu: MenuModel.make(snapshot, facts: facts, now: now, showsOutcome: status.showsOutcome),
            iconWarns: iconWarns(health(snapshot, facts: facts, now: now)),
            version: versionLine(Bundle.main.infoDictionary),
            canOpenSummary: canOpenSummary(state: state)
        )
    }
}
