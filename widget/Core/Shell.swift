import Foundation

public enum SettingsState: Equatable, Sendable {
    case missing, broken
    case ready(Settings)

    public var settings: Settings? {
        if case .ready(let settings) = self { settings } else { nil }
    }

    public var isConfigured: Bool {
        if case .missing = self { false } else { true }
    }
}

public func loadSettingsState(_ url: URL) -> SettingsState {
    do {
        return try SettingsFile.load(url).map(SettingsState.ready) ?? .missing
    } catch {
        return .broken
    }
}

/// A damaged settings file is due like a verified one: the run is where it gets reported.
public func shouldFetch(state: SettingsState, lastRunAt: Date?, now: Date) -> Bool {
    switch state {
    case .missing: return false
    case .ready(let settings) where !settings.verified: return false
    default: return RunSchedule.isDue(lastRunAt: lastRunAt, now: now)
    }
}

public struct MenuStatus: Equatable {
    public let line: String
    public let canFetch: Bool
    public let configured: Bool
    /// The line is the last run's outcome, so the menu need not repeat a failure or a partial run as an issue.
    public let showsOutcome: Bool
}

public func menuStatus(state: SettingsState, gateRunning: Bool, snapshot: SnapshotStatus?) -> MenuStatus {
    let menuState: MenuState
    switch state {
    case .missing: menuState = .notConfigured
    case .broken: menuState = .idle(snapshot)
    case .ready(let settings): menuState = settings.verified ? .idle(snapshot) : .notVerified
    }
    let displayed: MenuState = gateRunning ? .running : menuState
    var showsOutcome = false
    if case .idle(let status) = displayed { showsOutcome = status != nil }
    return MenuStatus(
        line: menuStatusLine(displayed),
        canFetch: (state.settings?.verified ?? false) && !gateRunning,
        configured: state.isConfigured,
        showsOutcome: showsOutcome
    )
}

public let keychainNeedsConfirmation = "Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF."

/// Scheduled and wake runs are unattended: nobody is at the Mac to answer a Keychain prompt. So is the launch run, which
/// follows the launch read: when the owner declined it, asking again would be a second prompt.
public func isAttended(trigger: String) -> Bool {
    ["manual", "verified"].contains(trigger)
}

/// The key password lives in memory only while the app runs. `generation` changes on `forget()`, so a read that
/// started before a credential change cannot put the old password back.
@MainActor
public final class PasswordCache {
    public private(set) var generation = 0
    private var password: String?

    public init() {}

    public func value() -> String? { password }

    public func store(_ password: String, readAt generation: Int) {
        guard generation == self.generation else { return }
        self.password = password
    }

    public func forget() {
        generation += 1
        password = nil
    }
}

/// Attended triggers return the cached password or read the store, which may prompt. Unattended ones never read.
@MainActor
public func keyPasswordForRun(
    trigger: String, cache: PasswordCache, read: @Sendable () async throws -> String
) async throws -> String {
    if let cached = cache.value() { return cached }
    guard isAttended(trigger: trigger) else { throw KsefError(keychainNeedsConfirmation) }
    let generation = cache.generation
    let password = try await read()
    cache.store(password, readAt: generation)
    return password
}

/// After a save that included credentials. The Keychain is the source of truth: a saved password is the typed one, and
/// after a failed save the item may be unchanged, so it is read again (the owner is at the settings window). A failed
/// read leaves the cache empty.
@MainActor
public func refreshPasswordCache(
    _ cache: PasswordCache, saved: Bool, typed: String, read: @Sendable () async throws -> String
) async {
    cache.forget()
    if saved {
        cache.store(typed, readAt: cache.generation)
    } else {
        let generation = cache.generation
        if let password = try? await read() { cache.store(password, readAt: generation) }
    }
}

public func versionLine(_ info: [String: Any]?) -> String {
    let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
    let build = info?["KSeFBuild"] as? String ?? "dev"
    return "Wersja \(version) (\(build))"
}
