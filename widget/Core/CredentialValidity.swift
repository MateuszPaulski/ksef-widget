import Foundation

public enum CredentialKind: Sendable { case certificate }

public struct CredentialValidity: Equatable, Sendable {
    public let kind: CredentialKind
    public let validUntil: Date
    public let fingerprint: String
    /// Warsaw calendar days from today to the expiry date; 0 = today.
    public let daysLeft: Int
    /// `now >= validUntil`.
    public let expired: Bool
}

public enum CredentialTone: Sendable { case normal, warning, expired }

public struct CredentialLine: Equatable, Sendable {
    public let text: String
    public let tone: CredentialTone

    public init(text: String, tone: CredentialTone) {
        self.text = text
        self.tone = tone
    }
}

private let warningDays = 30
private let renewalAdvice = "Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj."

func credentialValidity(certificate: Certificate, now: Date) -> CredentialValidity? {
    guard let validUntil = certificate.notAfter else { return nil }
    let today = warsawCalendar.startOfDay(for: now)
    let lastDay = warsawCalendar.startOfDay(for: validUntil)
    return CredentialValidity(
        kind: .certificate, validUntil: validUntil, fingerprint: certificate.fingerprint,
        daysLeft: warsawCalendar.dateComponents([.day], from: today, to: lastDay).day ?? 0,
        expired: now >= validUntil
    )
}

/// Reads the stored certificate without the key or its password; nil when missing or unreadable.
public func credentialValidity(certificateURL: URL, now: Date) -> CredentialValidity? {
    guard let pem = try? String(contentsOf: certificateURL, encoding: .utf8),
          let certificate = try? Certificate(pem: pem)
    else { return nil }
    return credentialValidity(certificate: certificate, now: now)
}

private func expiryStamp(_ date: Date) -> String {
    let day = warsawDay(date)
    return "\(day.suffix(2)).\(day.dropFirst(5).prefix(2)).\(day.prefix(4)) \(warsawTime(date).prefix(5))"
}

private func isWarning(_ v: CredentialValidity) -> Bool { v.expired || v.daysLeft <= warningDays }

private func whenPhrase(_ daysLeft: Int) -> String {
    switch daysLeft {
    case 0: "dziś"
    case 1: "jutro"
    default: "za \(daysLeft) dni"
    }
}

public func credentialMenuLine(_ v: CredentialValidity) -> String? {
    guard isWarning(v) else { return nil }
    let stamp = expiryStamp(v.validUntil)
    return v.expired ? "Certyfikat KSeF wygasł \(stamp)" : "Certyfikat KSeF wygasa \(whenPhrase(v.daysLeft)) (\(stamp))"
}

public func credentialSettingsLine(_ v: CredentialValidity) -> CredentialLine {
    let stamp = expiryStamp(v.validUntil)
    if v.expired {
        return CredentialLine(text: "Wygasł \(stamp) — pobieranie nie działa. \(renewalAdvice)", tone: .expired)
    }
    guard isWarning(v) else { return CredentialLine(text: "Ważny do \(stamp)", tone: .normal) }
    return CredentialLine(text: "Ważny do \(stamp) — wygasa \(whenPhrase(v.daysLeft)). \(renewalAdvice)", tone: .warning)
}

func credentialSnapshotNotice(_ v: CredentialValidity) -> String? {
    guard isWarning(v) else { return nil }
    return "Certyfikat KSeF \(v.expired ? "wygasł" : "wygasa") \(expiryStamp(v.validUntil)) — wybierz nowy w Ustawieniach."
}

func expiredCredentialReason(_ validUntil: Date) -> String {
    "Certyfikat KSeF wygasł \(expiryStamp(validUntil)). Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach."
}

private struct ReminderState: Decodable {
    let fingerprint: String
    let threshold: Int
}

/// One notification per threshold (30, 7, 1 days) and certificate. The state is written only after the
/// notification was posted, so a failed one is retried at the next run and a posted one never repeats.
public func remindCredentialExpiry(
    certificateURL: URL, stateURL: URL, now: Date,
    notify: @Sendable (String, String) async throws -> Void, log: @Sendable (String) -> Void
) async {
    guard let validity = credentialValidity(certificateURL: certificateURL, now: now), !validity.expired,
          validity.daysLeft <= warningDays, let body = credentialMenuLine(validity),
          let due = [1, 7, 30].first(where: { validity.daysLeft <= $0 })
    else { return }
    let previous = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(ReminderState.self, from: $0) }
    if let previous, previous.fingerprint == validity.fingerprint, previous.threshold <= due { return }
    do {
        try await notify("KSeF: certyfikat wkrótce wygaśnie", body + ". Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji.")
    } catch {
        log("could not show the credential reminder: \(errorMessage(error))")
        return
    }
    let state = JSONValue.object([("fingerprint", .string(validity.fingerprint)), ("threshold", .number(Double(due)))]).compact() + "\n"
    do {
        try writePrivately(Data(state.utf8), to: stateURL)
    } catch {
        log("could not save the credential reminder: \(errorMessage(error))")
    }
    log("credential reminder sent threshold=\(due)")
}
