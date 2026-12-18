import Foundation

public struct RunOptions: Sendable {
    public var settings: Settings
    public var certificateURL: URL
    public var keyURL: URL
    public var keyPassword: String
    public var transport: any HTTPTransport
    public var sleep: @Sendable (Int) async -> Void  // milliseconds
    public var now: @Sendable () -> Date
    public var notify: @Sendable (String, String) async throws -> Void
    /// When set, called instead of `notify` with the KSeF numbers of the new invoices the notification announces.
    public var notifyInvoices: (@Sendable (String, String, [String]) async throws -> Void)?
    public var log: @Sendable (String) -> Void
    public var snapshotURL: URL
    public var dryRun: Bool
    /// Where the announce mark lives; nil announces without remembering.
    public var announceMarkURL: URL?
    public var stopRequested: @Sendable () -> Bool
    /// Called right after the snapshot is written, so the widget can reload before the sales step ends.
    public var snapshotWritten: (@Sendable () -> Void)?
    /// KSeF numbers of sales invoices that failed in earlier runs; the sales step tries them after all others.
    public var salesFailedBefore: Set<String>

    public init(
        settings: Settings, certificateURL: URL, keyURL: URL, keyPassword: String, transport: any HTTPTransport,
        sleep: @escaping @Sendable (Int) async -> Void, now: @escaping @Sendable () -> Date,
        notify: @escaping @Sendable (String, String) async throws -> Void, log: @escaping @Sendable (String) -> Void,
        snapshotURL: URL, dryRun: Bool = false, announceMarkURL: URL? = nil,
        stopRequested: @escaping @Sendable () -> Bool = { false }, snapshotWritten: (@Sendable () -> Void)? = nil,
        salesFailedBefore: Set<String> = [], notifyInvoices: (@Sendable (String, String, [String]) async throws -> Void)? = nil
    ) {
        self.settings = settings
        self.certificateURL = certificateURL
        self.keyURL = keyURL
        self.keyPassword = keyPassword
        self.transport = transport
        self.sleep = sleep
        self.now = now
        self.notify = notify
        self.notifyInvoices = notifyInvoices
        self.log = log
        self.snapshotURL = snapshotURL
        self.dryRun = dryRun
        self.announceMarkURL = announceMarkURL
        self.stopRequested = stopRequested
        self.snapshotWritten = snapshotWritten
        self.salesFailedBefore = salesFailedBefore
    }
}

/// Never throws: every failure ends up in the returned summary, the report, the notification and the snapshot.
public func run(_ options: RunOptions) async -> RunSummary {
    let settings = options.settings
    let now = options.now
    let log = options.log
    let dataDir = URL(fileURLWithPath: settings.dataDir)
    let startedAt = now()
    var saved: [InvoiceMetadata] = []
    var recoveredCount = 0
    var recoverUntilMillis: Int64?
    var shrink: IndexShrink?
    func isRecovered(_ invoice: InvoiceMetadata, until cutoff: Int64?) -> Bool {
        guard let cutoff, let stored = KsefTime.millis(invoice.permanentStorageDate) else { return false }
        return stored <= cutoff
    }
    var summary: RunSummary
    var openedStore: Store?
    var folderChecked = false
    var ledgerCompleted = false
    var quitStopped = false
    var reportNotes: [String] = []
    var salesProblem: String?
    var salesSkipped: [String] = []
    var ledgerProblem: String?
    var syncLedgerAfterAnnouncing: (() async -> Bool)?
    var syncSalesAfterSnapshot: (() async -> Void)?

    do {
        var folderVersion = try checkDataFolder(dataDir, settings: settings)
        folderChecked = true
        if folderVersion == nil && !options.dryRun {
            folderVersion = try stampFolderWithoutMarker(dataDir, settings: settings)
        }
        let upgradeLedger = ledgerNeedsRebuild(dataDir, formatVersion: folderVersion)
        let store = try Store.open(dataDir: dataDir, now: now, truncate: !options.dryRun, log: log)
        openedStore = store
        if store.tornLineDropped && !options.dryRun { reportNotes.append(tornLineNote("index.jsonl")) }
        if store.salesTornLineDropped && !options.dryRun { reportNotes.append(tornLineNote(salesIndexName)) }
        // Before the rewind sets one: invoices an earlier run saved but did not announce are new unless that run left a recovery open.
        let openedRecoverUntilMillis = store.recoverUntil.flatMap(KsefTime.millis)
        // Before the rewind, which can throw: a failed run must still list and announce what an earlier run saved.
        if !options.dryRun, let markURL = options.announceMarkURL {
            let unannounced = unannouncedEntries(
                store.entries, entryLines: store.entryLines, lineCount: store.indexLineCount, mark: readAnnounceMark(markURL),
                dataDir: dataDir, log: log
            )
            if let unannounced {
                // A recovery run that died after saving leaves re-downloaded invoices beyond the mark: they are still not new.
                let carried = unannounced.map { InvoiceMetadata($0) }
                saved = carried.filter { !isRecovered($0, until: openedRecoverUntilMillis) }
                recoveredCount = carried.count - saved.count
            } else {
                // Before the download, so invoices saved by a run that dies lie beyond the mark and are announced next time.
                saveAnnounceMark(indexLines: store.indexLineCount, dataDir: dataDir, to: markURL, log: log)
            }
        }
        if !options.dryRun {
            shrink = try store.rewindIfIndexShrank(start: "\(settings.startDate)T00:00:00Z")
            if let shrink {
                log("index has \(shrink.found) entries, state expects \(shrink.expected): checkpoint rewound")
                reportNotes.append(indexShrinkNote(shrink))
            }
            recoverUntilMillis = store.recoverUntil.flatMap(KsefTime.millis)
        }
        // After the unannounced entries are read: a wrong key must still announce what an earlier run saved.
        let credentials = try loadCredentials(certificateURL: options.certificateURL, keyURL: options.keyURL, password: options.keyPassword)
        let http = KsefHTTP(apiBase: settings.environment.apiBase, transport: options.transport, sleep: options.sleep)
        let accessToken: AccessToken
        do {
            accessToken = try await authenticate(
                http: http, credentials: credentials, nip: settings.nip, environment: settings.environment, now: now, sleep: options.sleep
            )
        } catch {
            if let notAfter = credentials.certificate.notAfter, now() >= notAfter {
                log("login failed with an expired certificate: \(errorMessage(error))")
                throw KsefError(expiredCredentialReason(notAfter))
            }
            throw error
        }
        let query: (Subject) -> Query = { subject in
            { window, pageOffset in
                try await queryMetadata(http: http, token: accessToken.token, subject: subject, window: window, pageOffset: pageOffset)
            }
        }
        let from = store.checkpoint ?? "\(settings.startDate)T00:00:00Z"

        if options.dryRun {
            let (invoices, _) = try await listWindow(query(.buyer), nextWindow(from: from, now: now()))
            let notSaved = invoices.filter { !store.has($0.ksefNumber) }.count
            log("dry run: \(invoices.count) invoices in the first window, \(notSaved) not yet saved")
            return RunSummary(
                startedAt: startedAt, status: .complete, reason: nil, failureKey: nil, saved: [],
                checked: DryRunCounts(listed: invoices.count, notSaved: notSaved)
            )
        }

        let outcome = try await syncInvoices(SyncDeps(
            from: from,
            store: store,
            query: query(.buyer),
            download: { try await downloadInvoice(http: http, token: accessToken.token, ksefNumber: $0) },
            tokenValidUntil: accessToken.validUntil,
            now: now,
            sleep: options.sleep,
            onSaved: { if isRecovered($0, until: recoverUntilMillis) { recoveredCount += 1 } else { saved.append($0) } },
            stopRequested: options.stopRequested,
            // The sales downloads of the last hour are unknown: leave their ceiling free so that both sides stay within the limit.
            hourlyCap: store.salesIndexProblem == nil ? maxDownloadsPerHour : maxDownloadsPerHour - salesDownloadCeiling
        ))
        let (status, reason): (RunStatus, String?) = switch outcome {
        case .complete: (.complete, nil)
        case .partial(let reason): (.partial, reason)
        }
        quitStopped = outcome == .partial(quitStopReason)
        if outcome == .complete {
            syncLedgerAfterAnnouncing = {
                if upgradeLedger {
                    do {
                        _ = try upgradeLedgerFolder(dataDir, settings: settings, since: warsawYear(now()) - 1, log: log)
                    } catch {
                        log("ledger stopped: \(errorMessage(error))")
                        ledgerProblem = errorMessage(error)
                        return false
                    }
                }
                return await updateLedger(
                    dataDir: dataDir, query: query, tokenValidUntil: accessToken.validUntil, now: now, sleep: options.sleep, log: log,
                    stopRequested: options.stopRequested, onTornLine: {
                        let section = "\(reportHeading(startedAt))\n\n\(tornLineNote("ledger.jsonl"))"
                        do {
                            try appendReport(dataDir: dataDir, day: warsawDay(startedAt), section: section)
                        } catch {
                            log("could not write the report: \(errorMessage(error))")
                        }
                    },
                    onProblem: { ledgerProblem = $0 }
                )
            }
            syncSalesAfterSnapshot = {
                do {
                    let outcome = await syncSalesXml(
                        ledger: try Ledger.open(dataDir: dataDir, truncate: false), store: store, tokenValidUntil: accessToken.validUntil,
                        failedBefore: options.salesFailedBefore,
                        download: { try await downloadInvoice(http: http, token: accessToken.token, ksefNumber: $0) },
                        now: now, sleep: options.sleep, stopRequested: options.stopRequested, log: log
                    )
                    salesProblem = outcome.problem
                    salesSkipped = outcome.skipped
                } catch {
                    salesProblem = errorMessage(error)
                    log("sales download stopped: \(errorMessage(error))")
                }
            }
        }
        summary = RunSummary(startedAt: startedAt, status: status, reason: reason, failureKey: nil, saved: saved, checked: nil)
    } catch {
        // An API error message embeds volatile response text; the status alone identifies the failure.
        let failureKey = (error as? KsefApiError).map { "KSeF \($0.status)" } ?? errorMessage(error)
        summary = RunSummary(startedAt: startedAt, status: .failed, reason: errorMessage(error), failureKey: failureKey, saved: saved, checked: nil)
    }

    if options.dryRun { return summary }

    let recovered = recoveredCount
    if recovered > 0 { reportNotes.append(recoveredNote(recovered)) }
    let recoveryNotifies = (shrink != nil || recovered > 0) && summary.status != .failed

    // A lasting failure would otherwise notify at every hourly run: stay quiet when the snapshot on disk already
    // holds the same failure from today. New invoices saved by this run are always announced.
    let repeatedFailure = summary.status == .failed && summary.saved.isEmpty
        && isRepeatedFailure(summary.failureKey, snapshotURL: options.snapshotURL, now: now())

    var announced = summary.saved.isEmpty
    let quietQuit = quitStopped && summary.saved.isEmpty && recovered == 0 && shrink == nil
    let notifies = !quietQuit && (summary.status != .complete || !summary.saved.isEmpty || recoveryNotifies)
    if notifies || !reportNotes.isEmpty {
        do {
            try appendReport(
                dataDir: dataDir, day: warsawDay(startedAt), section: formatReportSection(summary, settings.environment, notes: reportNotes)
            )
            announced = true
        } catch {
            log("could not write the report: \(errorMessage(error))")
        }
        if notifies {
            if repeatedFailure { log("repeated failure, notification skipped") }
            let notification = recoveryNotifies
                ? formatRecoveryNotification(
                    shrink: shrink, recovered: recovered, newInvoices: summary.saved.count, status: summary.status, reason: summary.reason
                )
                : formatNotification(summary)
            // Never the numbers of a failed run: its notification reports the failure, and recovered invoices are not in `saved`.
            let numbers = summary.status == .failed ? [] : summary.saved.prefix(notificationInvoiceCap).map(\.ksefNumber)
            let send: @Sendable (String, String) async throws -> Void
            if let notifyInvoices = options.notifyInvoices {
                send = { title, message in try await notifyInvoices(title, message, numbers) }
            } else {
                send = options.notify
            }
            if !repeatedFailure, let notification,
               await notifyLogging(notification.title, notification.message, notify: send, log: log) {
                announced = true
            }
        }
    }
    if let markURL = options.announceMarkURL, let openedStore, announced {
        saveAnnounceMark(indexLines: openedStore.indexLineCount, dataDir: dataDir, to: markURL, log: log)
    }

    // After the announcement: the ledger can take minutes when rate-limited, and a quit in that window must not
    // leave saved invoices unannounced.
    if let syncLedgerAfterAnnouncing { ledgerCompleted = await syncLedgerAfterAnnouncing() }

    // A fresh updatedAt would make the relaunch after a reinstall wait an hour (RunSchedule.lastRunAt).
    if !quitStopped {
        let finishedAt = now()
        var invoices: [WidgetInvoice] = []
        do {
            invoices = try readIndex(dataDir: dataDir, truncate: false).map { widgetInvoice($0, settings.environment) }
        } catch {
            log("could not read the index for the widget: \(errorMessage(error))")
        }
        let credential = snapshotCredential(certificateURL: options.certificateURL, now: finishedAt)
        writeSnapshotLogging(
            buildSnapshot(
                status: summary.status, reason: summary.reason, failureKey: summary.failureKey, invoices: invoices, now: finishedAt,
                yearSummary: folderChecked ? yearSummary(dataDir: dataDir, ledgerCompleted: ledgerCompleted, now: finishedAt) : nil,
                credentialNotice: credential.notice, credentialExpired: credential.expired, limit: settings.visibleInvoiceCount
            ),
            to: options.snapshotURL, log: log
        )
        options.snapshotWritten?()
    }

    // Last: it can take minutes on a backfill, and the snapshot does not depend on it.
    if let syncSalesAfterSnapshot { await syncSalesAfterSnapshot() }
    summary.salesProblem = salesProblem
    summary.salesSkipped = salesSkipped
    summary.ledgerProblem = ledgerProblem
    summary.ledgerCompleted = ledgerCompleted
    log("status=\(summary.status.rawValue) saved=\(summary.saved.count)\(recovered > 0 ? " recovered=\(recovered)" : "")\(summary.reason.map { " reason=\($0)" } ?? "")")
    return summary
}

private func snapshotCredential(certificateURL: URL?, now: Date) -> (notice: String?, expired: Bool) {
    guard let certificateURL, let validity = credentialValidity(certificateURL: certificateURL, now: now) else { return (nil, false) }
    return (credentialSnapshotNotice(validity), validity.expired)
}

/// For a problem found before a run can start (settings, credential files, Keychain): the same notify-once-a-day
/// rule and a failed snapshot that keeps the previous rows and summary, so the owner's data stays visible. The
/// credential notice is recomputed from the certificate, never copied: it may have expired or been replaced since.
public func reportSetupFailure(
    _ message: String, snapshotURL: URL, certificateURL: URL?, now: Date,
    notify: @Sendable (String, String) async throws -> Void, log: @Sendable (String) -> Void
) async {
    log("setup failed: \(message)")
    if isRepeatedFailure(message, snapshotURL: snapshotURL, now: now) {
        log("repeated failure, notification skipped")
    } else {
        await notifyLogging("KSeF: błąd pobierania faktur", message, notify: notify, log: log)
    }
    let previous = readPreviousRows(snapshotURL)
    let credential = snapshotCredential(certificateURL: certificateURL, now: now)
    writeSnapshotLogging(
        buildSnapshot(
            status: .failed, reason: message, failureKey: message, invoices: previous.invoices, now: now,
            yearSummary: previous.yearSummary, credentialNotice: credential.notice, credentialExpired: credential.expired,
            savedToday: previous.today == warsawDay(now) ? previous.savedToday : nil, limit: visibleInvoicesRange.upperBound
        ),
        to: snapshotURL, log: log
    )
}

private func saveAnnounceMark(indexLines: Int, dataDir: URL, to url: URL, log: @Sendable (String) -> Void) {
    do {
        try writeAnnounceMark(AnnounceMark(dataDir: dataDir.path, indexLines: indexLines), to: url)
    } catch {
        log("could not save the announce mark: \(errorMessage(error))")
    }
}

private func isRepeatedFailure(_ failureKey: String?, snapshotURL: URL, now: Date) -> Bool {
    guard let previous = readPreviousFailure(snapshotURL) else { return false }
    return previous.failureKey == failureKey && previous.today == warsawDay(now)
}

@discardableResult
private func notifyLogging(
    _ title: String, _ message: String, notify: @Sendable (String, String) async throws -> Void, log: @Sendable (String) -> Void
) async -> Bool {
    do {
        try await notify(title, message)
        return true
    } catch {
        log("could not show the notification: \(errorMessage(error))")
        return false
    }
}

private func writeSnapshotLogging(_ snapshot: WidgetSnapshot, to url: URL, log: @Sendable (String) -> Void) {
    do {
        try writeSnapshot(snapshot, to: url)
    } catch {
        log("could not write the widget snapshot: \(errorMessage(error))")
    }
}
