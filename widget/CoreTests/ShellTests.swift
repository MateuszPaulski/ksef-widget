import XCTest
@testable import KsefCore

final class ShellTests: XCTestCase {
    private let now = instant("2026-11-26T14:00:00Z")
    private let at = instant("2026-11-26T13:00:41Z")

    private func settings(verified: Bool) -> Settings {
        Settings(nip: "5265877635", environment: .test, startDate: "2026-02-01", dataDir: "/tmp/x", verified: verified)
    }

    private func status(_ status: RunStatus = .complete) -> SnapshotStatus {
        SnapshotStatus(updatedAt: at, status: status, reason: nil)
    }

    func testLoadSettingsState() throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("settings.json")
        XCTAssertEqual(loadSettingsState(url), .missing)

        try "garbage".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(loadSettingsState(url), .broken)

        try SettingsFile.save(settings(verified: true), to: url)
        XCTAssertEqual(loadSettingsState(url), .ready(settings(verified: true)))
        XCTAssertEqual(loadSettingsState(url).settings, settings(verified: true))
        XCTAssertTrue(loadSettingsState(url).isConfigured)
        XCTAssertNil(SettingsState.broken.settings)
        XCTAssertTrue(SettingsState.broken.isConfigured)
        XCTAssertFalse(SettingsState.missing.isConfigured)
    }

    func testShouldFetch() {
        XCTAssertFalse(shouldFetch(state: .missing, lastRunAt: nil, now: now))
        XCTAssertFalse(shouldFetch(state: .ready(settings(verified: false)), lastRunAt: nil, now: now))

        // A damaged settings file still reaches the run, which reports it.
        XCTAssertTrue(shouldFetch(state: .broken, lastRunAt: nil, now: now))
        XCTAssertTrue(shouldFetch(state: .broken, lastRunAt: now.addingTimeInterval(-60 * 60), now: now))
        XCTAssertFalse(shouldFetch(state: .broken, lastRunAt: now.addingTimeInterval(-59 * 60), now: now))

        let verified = SettingsState.ready(settings(verified: true))
        XCTAssertFalse(shouldFetch(state: verified, lastRunAt: now.addingTimeInterval(-59 * 60), now: now))
        XCTAssertTrue(shouldFetch(state: verified, lastRunAt: now.addingTimeInterval(-60 * 60), now: now))
        XCTAssertTrue(shouldFetch(state: verified, lastRunAt: nil, now: now))
    }

    func testMenuStatus() {
        let verified = SettingsState.ready(settings(verified: true))
        XCTAssertEqual(
            menuStatus(state: .missing, gateRunning: false, snapshot: nil),
            MenuStatus(line: "Nie skonfigurowano — otwórz Ustawienia…", canFetch: false, configured: false, showsOutcome: false)
        )
        XCTAssertEqual(
            menuStatus(state: .ready(settings(verified: false)), gateRunning: false, snapshot: nil),
            MenuStatus(line: "Sprawdź połączenie w Ustawieniach, aby zacząć pobieranie", canFetch: false, configured: true, showsOutcome: false)
        )
        XCTAssertEqual(
            menuStatus(state: verified, gateRunning: true, snapshot: status()),
            MenuStatus(line: "Pobieranie w toku…", canFetch: false, configured: true, showsOutcome: false)
        )
        XCTAssertEqual(
            menuStatus(state: verified, gateRunning: false, snapshot: status()),
            MenuStatus(line: "Ostatnio 26.11 14:00 — zakończone", canFetch: true, configured: true, showsOutcome: true)
        )
        XCTAssertEqual(
            menuStatus(state: .broken, gateRunning: false, snapshot: nil),
            MenuStatus(line: "Jeszcze nie pobierano", canFetch: false, configured: true, showsOutcome: false)
        )
    }

    func testMenuStatusKeepsTheStatusLineWording() {
        let verified = SettingsState.ready(settings(verified: true))
        for outcome in [RunStatus.complete, .partial, .failed] {
            let snapshot = status(outcome)
            XCTAssertEqual(
                menuStatus(state: verified, gateRunning: false, snapshot: snapshot).line, menuStatusLine(.idle(snapshot))
            )
        }
        XCTAssertEqual(menuStatus(state: .broken, gateRunning: false, snapshot: status(.failed)).showsOutcome, true)
        XCTAssertEqual(menuStatus(state: .missing, gateRunning: true, snapshot: nil).line, menuStatusLine(.running))
    }

    @MainActor
    func testTheGateRecordsItsStart() async {
        let gate = RunGate()
        XCTAssertNil(gate.startedAt)
        var during: Date?
        let before = Date()

        _ = await gate.runIfIdle { during = gate.startedAt }

        let started = try? XCTUnwrap(during)
        XCTAssertNotNil(started)
        XCTAssertGreaterThanOrEqual(started ?? .distantPast, before)
        XCTAssertLessThanOrEqual(started ?? .distantFuture, Date())
        XCTAssertNil(gate.startedAt)
    }

    @MainActor
    func testPasswordCacheIgnoresAReadStartedBeforeAForget() {
        let cache = PasswordCache()
        XCTAssertEqual(cache.generation, 0)

        cache.forget()
        cache.store("old", readAt: 0)
        XCTAssertNil(cache.value())

        cache.store("new", readAt: 1)
        XCTAssertEqual(cache.value(), "new")

        cache.forget()
        XCTAssertNil(cache.value())
        XCTAssertEqual(cache.generation, 2)
    }

    @MainActor
    func testUnattendedRunsNeverReadTheKeychain() async {
        for trigger in ["manual", "verified"] { XCTAssertTrue(isAttended(trigger: trigger), trigger) }
        // The launch read has already run (and may have been declined) when the launch tick fires: asking again would be a second prompt.
        for trigger in ["launch", "schedule", "wake"] { XCTAssertFalse(isAttended(trigger: trigger), trigger) }

        let reads = Locked(0)
        let read: @Sendable () async throws -> String = {
            reads.update { $0 += 1 }
            return "secret"
        }
        let cache = PasswordCache()
        for trigger in ["launch", "schedule", "wake"] {
            do {
                _ = try await keyPasswordForRun(trigger: trigger, cache: cache, read: read)
                XCTFail("\(trigger) must not read the Keychain")
            } catch {
                XCTAssertEqual(errorMessage(error), keychainNeedsConfirmation)
            }
        }
        XCTAssertEqual(keychainNeedsConfirmation, "Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF.")
        XCTAssertEqual(reads.value, 0)
        XCTAssertNil(cache.value())

        let manual = try? await keyPasswordForRun(trigger: "manual", cache: cache, read: read)
        XCTAssertEqual(manual, "secret")
        XCTAssertEqual(reads.value, 1)
        XCTAssertEqual(cache.value(), "secret")

        for trigger in ["schedule", "wake", "manual"] {
            let cached = try? await keyPasswordForRun(trigger: trigger, cache: cache, read: read)
            XCTAssertEqual(cached, "secret", trigger)
        }
        XCTAssertEqual(reads.value, 1)
    }

    @MainActor
    func testAFailedSaveRefillsTheCacheFromTheKeychain() async {
        let reads = Locked(0)
        let cache = PasswordCache()
        cache.store("stale", readAt: cache.generation)

        await refreshPasswordCache(cache, saved: false, typed: "typed") {
            reads.update { $0 += 1 }
            return "from the keychain"
        }

        XCTAssertEqual(cache.value(), "from the keychain")
        XCTAssertEqual(reads.value, 1)
    }

    @MainActor
    func testAFailedSaveWithAFailingKeychainLeavesTheCacheEmpty() async {
        let cache = PasswordCache()
        cache.store("stale", readAt: cache.generation)

        await refreshPasswordCache(cache, saved: false, typed: "typed") { throw KsefError("declined") }

        XCTAssertNil(cache.value())
    }

    @MainActor
    func testASuccessfulSaveCachesTheTypedPasswordWithoutReading() async {
        let reads = Locked(0)
        let cache = PasswordCache()
        cache.store("old", readAt: cache.generation)

        await refreshPasswordCache(cache, saved: true, typed: "typed") {
            reads.update { $0 += 1 }
            return "from the keychain"
        }

        XCTAssertEqual(cache.value(), "typed")
        XCTAssertEqual(reads.value, 0)
    }

    @MainActor
    func testAReadStartedBeforeAForgetIsNotCached() async throws {
        let cache = PasswordCache()
        let read: @Sendable () async throws -> String = {
            await MainActor.run { cache.forget() }
            return "old"
        }

        let password = try await keyPasswordForRun(trigger: "manual", cache: cache, read: read)

        XCTAssertEqual(password, "old")
        XCTAssertNil(cache.value())
    }

    func testVersionLine() {
        XCTAssertEqual(versionLine(["CFBundleShortVersionString": "1.0", "KSeFBuild": "a1b2c3d-dirty"]), "Wersja 1.0 (a1b2c3d-dirty)")
        XCTAssertEqual(versionLine(nil), "Wersja 1.0 (dev)")
    }
}
