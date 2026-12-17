import XCTest
@testable import KsefCore

private actor Posted {
    private(set) var messages: [(String, String)] = []
    func add(_ title: String, _ body: String) { messages.append((title, body)) }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func add(_ line: String) { lock.withLock { stored.append(line) } }
    var all: [String] { lock.withLock { stored } }
}

final class CredentialValidityTests: XCTestCase {
    private let expiry = instant("2026-12-26T18:29:26Z")
    private let stamp = "26.12.2026 19:29"
    private let tail = ". Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji."
    private let advice = "Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj."

    private func storedCertificate() throws -> (url: URL, folder: URL, fingerprint: String) {
        let folder = try temporaryDirectory()
        let pem = try XadesVector.load("xades-rsa").certificatePem
        let url = folder.appendingPathComponent("ksef-auth.crt")
        try pem.write(to: url, atomically: true, encoding: .utf8)
        return (url, folder, try Certificate(pem: pem).fingerprint)
    }

    private func validity(_ now: String) throws -> CredentialValidity {
        let url = try storedCertificate().url
        return try XCTUnwrap(credentialValidity(certificateURL: url, now: instant(now)))
    }

    func testDaysLeftCountsWarsawCalendarDays() throws {
        let url = try storedCertificate().url
        let cases: [(String, Int, Bool)] = [
            ("2026-11-25T22:59:59Z", 31, false), ("2026-11-25T23:00:00Z", 30, false),
            ("2026-11-26T10:00:00Z", 30, false), ("2026-12-25T22:30:00Z", 1, false),
            ("2026-12-25T23:30:00Z", 0, false), ("2026-12-26T18:29:26Z", 0, true),
            ("2026-12-27T12:00:00Z", -1, true),
        ]
        for (now, days, expired) in cases {
            let v = try XCTUnwrap(credentialValidity(certificateURL: url, now: instant(now)), now)
            XCTAssertEqual(v.daysLeft, days, now)
            XCTAssertEqual(v.expired, expired, now)
        }
    }

    func testMenuLines() throws {
        let cases: [(String, String?)] = [
            ("2026-11-25T10:00:00Z", nil),
            ("2026-11-26T10:00:00Z", "Certyfikat KSeF wygasa za 30 dni (\(stamp))"),
            ("2026-12-24T10:00:00Z", "Certyfikat KSeF wygasa za 2 dni (\(stamp))"),
            ("2026-12-25T10:00:00Z", "Certyfikat KSeF wygasa jutro (\(stamp))"),
            ("2026-12-26T10:00:00Z", "Certyfikat KSeF wygasa dziś (\(stamp))"),
            ("2026-12-26T19:00:00Z", "Certyfikat KSeF wygasł \(stamp)"),
        ]
        for (now, line) in cases {
            XCTAssertEqual(credentialMenuLine(try validity(now)), line, now)
        }
        let v = CredentialValidity(
            kind: .certificate, validUntil: instant("2027-07-01T10:00:00Z"), fingerprint: "f", daysLeft: 1, expired: false
        )
        XCTAssertEqual(credentialMenuLine(v), "Certyfikat KSeF wygasa jutro (01.07.2027 12:00)")
    }

    func testSettingsLines() throws {
        let cases: [(String, String, CredentialTone)] = [
            ("2026-11-25T10:00:00Z", "Ważny do \(stamp)", .normal),
            ("2026-11-26T10:00:00Z", "Ważny do \(stamp) — wygasa za 30 dni. \(advice)", .warning),
            ("2026-12-25T10:00:00Z", "Ważny do \(stamp) — wygasa jutro. \(advice)", .warning),
            ("2026-12-26T10:00:00Z", "Ważny do \(stamp) — wygasa dziś. \(advice)", .warning),
            ("2026-12-26T19:00:00Z", "Wygasł \(stamp) — pobieranie nie działa. \(advice)", .expired),
        ]
        for (now, text, tone) in cases {
            XCTAssertEqual(credentialSettingsLine(try validity(now)), CredentialLine(text: text, tone: tone), now)
        }
    }

    func testSnapshotNoticeAndExpiredReason() throws {
        XCTAssertNil(credentialSnapshotNotice(try validity("2026-11-25T10:00:00Z")))
        XCTAssertEqual(
            credentialSnapshotNotice(try validity("2026-11-26T10:00:00Z")),
            "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
        )
        XCTAssertEqual(
            credentialSnapshotNotice(try validity("2026-12-26T10:00:00Z")),
            "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
        )
        XCTAssertEqual(
            credentialSnapshotNotice(try validity("2026-12-26T19:00:00Z")),
            "Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
        )
        XCTAssertEqual(
            expiredCredentialReason(expiry),
            "Certyfikat KSeF wygasł 26.12.2026 19:29. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach."
        )
    }

    func testReadsTheCertificateWithoutTheKey() throws {
        let stored = try storedCertificate()
        let v = try XCTUnwrap(credentialValidity(certificateURL: stored.url, now: instant("2026-11-26T10:00:00Z")))
        XCTAssertEqual(KsefTime.millis(v.validUntil), KsefTime.millis(expiry))
        XCTAssertEqual(v.fingerprint, stored.fingerprint)
        XCTAssertNil(credentialValidity(certificateURL: stored.folder.appendingPathComponent("missing.crt"), now: expiry))
        let junk = stored.folder.appendingPathComponent("junk.crt")
        try "x".write(to: junk, atomically: true, encoding: .utf8)
        XCTAssertNil(credentialValidity(certificateURL: junk, now: expiry))
    }

    private func remind(_ stored: (url: URL, folder: URL, fingerprint: String), _ now: String, posted: Posted, lines: Lines) async {
        await remindCredentialExpiry(
            certificateURL: stored.url, stateURL: stored.folder.appendingPathComponent("credential-reminder.json"),
            now: instant(now), notify: { await posted.add($0, $1) }, log: { lines.add($0) }
        )
    }

    func testRemindsOncePerThreshold() async throws {
        let stored = try storedCertificate()
        let state = stored.folder.appendingPathComponent("credential-reminder.json")
        let posted = Posted()
        let lines = Lines()
        let steps: [(String, Int)] = [
            ("2026-11-26T10:00:00Z", 1), ("2026-11-26T11:00:00Z", 1), ("2026-12-10T10:00:00Z", 1),
            ("2026-12-19T10:00:00Z", 2), ("2026-12-20T10:00:00Z", 2), ("2026-12-25T10:00:00Z", 3),
            ("2026-12-26T10:00:00Z", 3), ("2026-12-26T19:00:00Z", 3),
        ]
        for (index, (now, count)) in steps.enumerated() {
            await remind(stored, now, posted: posted, lines: lines)
            let messages = await posted.messages
            XCTAssertEqual(messages.count, count, now)
            if index == 0 {
                XCTAssertEqual(try String(contentsOf: state, encoding: .utf8), "{\"fingerprint\":\"\(stored.fingerprint)\",\"threshold\":30}\n")
                XCTAssertEqual(try permissions(state), 0o600)
            }
        }
        let messages = await posted.messages
        XCTAssertEqual(messages.map(\.0), Array(repeating: "KSeF: certyfikat wkrótce wygaśnie", count: 3))
        XCTAssertEqual(messages.map(\.1), [
            "Certyfikat KSeF wygasa za 30 dni (\(stamp))" + tail,
            "Certyfikat KSeF wygasa za 7 dni (\(stamp))" + tail,
            "Certyfikat KSeF wygasa jutro (\(stamp))" + tail,
        ])
        XCTAssertEqual(lines.all, (["30", "7", "1"]).map { "credential reminder sent threshold=\($0)" })
    }

    func testAFirstLookAtFiveDaysSendsOneReminder() async throws {
        let stored = try storedCertificate()
        let posted = Posted()
        let lines = Lines()
        for (now, count) in [("2026-12-21T10:00:00Z", 1), ("2026-12-22T10:00:00Z", 1), ("2026-12-25T10:00:00Z", 2)] {
            await remind(stored, now, posted: posted, lines: lines)
            let total = await posted.messages.count
            XCTAssertEqual(total, count, now)
        }
        XCTAssertEqual(
            try String(contentsOf: stored.folder.appendingPathComponent("credential-reminder.json"), encoding: .utf8),
            "{\"fingerprint\":\"\(stored.fingerprint)\",\"threshold\":1}\n"
        )
    }

    func testAFailedNotificationIsRetriedAtTheNextRun() async throws {
        let stored = try storedCertificate()
        let state = stored.folder.appendingPathComponent("credential-reminder.json")
        let lines = Lines()
        await remindCredentialExpiry(
            certificateURL: stored.url, stateURL: state, now: instant("2026-11-26T10:00:00Z"),
            notify: { _, _ in throw KsefError("Powiadomienia są wyłączone") }, log: { lines.add($0) }
        )
        XCTAssertFalse(exists(state))
        XCTAssertEqual(lines.all, ["could not show the credential reminder: Powiadomienia są wyłączone"])
        let posted = Posted()
        await remind(stored, "2026-11-26T11:00:00Z", posted: posted, lines: lines)
        let total = await posted.messages.count
        XCTAssertEqual(total, 1)
        XCTAssertTrue(exists(state))
    }

    func testANewCertificateStartsOver() async throws {
        let stored = try storedCertificate()
        let state = stored.folder.appendingPathComponent("credential-reminder.json")
        try "{\"fingerprint\":\"00\",\"threshold\":1}\n".write(to: state, atomically: true, encoding: .utf8)
        let posted = Posted()
        await remind(stored, "2026-11-26T10:00:00Z", posted: posted, lines: Lines())
        let total = await posted.messages.count
        XCTAssertEqual(total, 1)
        XCTAssertEqual(try String(contentsOf: state, encoding: .utf8), "{\"fingerprint\":\"\(stored.fingerprint)\",\"threshold\":30}\n")
    }

    func testAnUnreadableStateCountsAsEmpty() async throws {
        let stored = try storedCertificate()
        let state = stored.folder.appendingPathComponent("credential-reminder.json")
        try "garbage".write(to: state, atomically: true, encoding: .utf8)
        let posted = Posted()
        await remind(stored, "2026-11-26T10:00:00Z", posted: posted, lines: Lines())
        let total = await posted.messages.count
        XCTAssertEqual(total, 1)
        XCTAssertEqual(try String(contentsOf: state, encoding: .utf8), "{\"fingerprint\":\"\(stored.fingerprint)\",\"threshold\":30}\n")
    }

    func testNothingBeyondThirtyDaysOrWithoutACertificate() async throws {
        let stored = try storedCertificate()
        let state = stored.folder.appendingPathComponent("credential-reminder.json")
        let posted = Posted()
        let lines = Lines()
        await remind(stored, "2026-11-25T10:00:00Z", posted: posted, lines: lines)
        let missing = (url: stored.folder.appendingPathComponent("missing.crt"), folder: stored.folder, fingerprint: "")
        await remind(missing, "2026-12-25T10:00:00Z", posted: posted, lines: lines)
        let total = await posted.messages.count
        XCTAssertEqual(total, 0)
        XCTAssertFalse(exists(state))
        XCTAssertEqual(lines.all, [])
    }
}
