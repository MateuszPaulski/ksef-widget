import Foundation
import KsefCore
import os
import WidgetKit

let logger = Logger(subsystem: "local.ksef-daily-fetch.app", category: "app")

private struct SetupError: LocalizedError {
    let errorDescription: String?
}

/// State shared by the menu, the scheduler and the settings window.
@MainActor
final class AppModel {
    let paths = AppPaths.current
    let gate = RunGate()
    let state = AppState()
    var notificationsAllowed: Bool?
    private(set) var alertStyleNone = false
    private(set) var lastRunEnd: Date?
    let passwords = PasswordCache()
    private let transport = URLSessionTransport()

    var settingsState: SettingsState { loadSettingsState(paths.settings) }

    func refreshNotificationSettings() async {
        let settings = await Notifier.settings()
        notificationsAllowed = settings.allowed
        alertStyleNone = settings.allowed && settings.alertStyleNone
    }

    /// Reads local files only; the notification facts are the last known ones.
    func healthFacts(now: Date) -> HealthFacts {
        let configured = settingsState.isConfigured
        let credential = credentialValidity(certificateURL: paths.certificate, now: now).flatMap { validity in
            credentialMenuLine(validity).map { CredentialFact(menuLine: $0, expired: validity.expired) }
        }
        let loginItem: LoginItemFact
        switch LoginItem.status {
        case .enabled: loginItem = .enabled
        case .requiresApproval: loginItem = .needsApproval
        default: loginItem = .off
        }
        return HealthFacts(
            runStartedAt: gate.startedAt, notificationsAllowed: configured ? notificationsAllowed : nil,
            alertStyleNone: configured && alertStyleNone, loginItem: loginItem, credential: credential,
            salesProblem: state.salesProblem, ledgerProblem: state.ledgerProblem
        )
    }

    func refreshPasswordCache(saved: Bool, typed: String) async {
        await KsefCore.refreshPasswordCache(passwords, saved: saved, typed: typed, read: Self.readKeychain)
    }

    // SecItemCopyMatching blocks, and may wait for the owner at a Keychain prompt.
    private static let readKeychain: @Sendable () async throws -> String = {
        try await Task.detached { try KeychainSecretStore().readKeyPassword() }.value
    }

    /// Must run inside the gate: a run writes the same file.
    func rewriteSnapshotRows(_ settings: Settings) async {
        let url = paths.snapshot
        let rewritten = await Task.detached {
            KsefCore.rewriteSnapshotRows(at: url, settings: settings, log: { logger.notice("\($0, privacy: .public)") })
        }.value
        if rewritten { WidgetCenter.shared.reloadTimelines(ofKind: "KsefInvoices") }
    }

    /// Must run inside the gate. A dry run lists the first window and writes nothing.
    func perform(_ settings: Settings, dryRun: Bool, trigger: String) async throws -> RunSummary {
        let keyPassword = try await keyPasswordForRun(trigger: trigger, cache: passwords, read: Self.readKeychain)
        let options = RunOptions(
            settings: settings, certificateURL: paths.certificate, keyURL: paths.key, keyPassword: keyPassword,
            transport: transport, sleep: { try? await Task.sleep(for: .milliseconds($0)) }, now: { Date() },
            notify: { try await Notifier.post($0, $1) }, log: { logger.notice("\($0, privacy: .public)") },
            snapshotURL: paths.snapshot, dryRun: dryRun, announceMarkURL: paths.announceMark,
            stopRequested: { [stopSignal = gate.stopSignal] in stopSignal.isRequested },
            snapshotWritten: { WidgetCenter.shared.reloadTimelines(ofKind: "KsefInvoices") },
            salesFailedBefore: state.salesFailedBefore,
            notifyInvoices: { try await Notifier.post($0, $1, ksefNumbers: $2) }
        )
        return await run(options)
    }

    /// Must run inside the gate.
    func fetch(trigger: String) async {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "KSeF fetch")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        var status = "setup-failed"
        var saved = 0
        var runSummary: RunSummary?
        state.runBegan()
        do {
            guard let settings = try SettingsFile.load(paths.settings) else {
                throw SetupError(errorDescription: menuStatusLine(.notConfigured))
            }
            let summary = try await perform(settings, dryRun: false, trigger: trigger)
            runSummary = summary
            status = summary.status.rawValue
            saved = summary.saved.count
        } catch {
            await reportSetupFailure(
                errorMessage(error), snapshotURL: paths.snapshot, certificateURL: paths.certificate, now: Date(),
                notify: { try await Notifier.post($0, $1) },
                log: { logger.notice("\($0, privacy: .public)") }
            )
        }
        lastRunEnd = Date()
        state.runEnded(runSummary)
        WidgetCenter.shared.reloadTimelines(ofKind: "KsefInvoices")
        await remindCredentialExpiry(
            certificateURL: paths.certificate, stateURL: paths.credentialReminder, now: Date(),
            notify: { try await Notifier.post($0, $1) }, log: { logger.notice("\($0, privacy: .public)") }
        )
        logger.notice("run finished trigger=\(trigger, privacy: .public) status=\(status, privacy: .public) saved=\(saved)")
    }
}
