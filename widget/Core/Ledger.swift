import Foundation

private let maxGroszeMagnitude = 1e10  // PLN: keeps amount × 100 exact in a Double
private let groszeTolerance = 0.001
private let ledgerQueryPauseMs = 500  // KSeF allows 8 metadata queries per second; this keeps the ledger at 2

struct LedgerEntry: Decodable, Equatable {
    let ksefNumber: String
    let subjectType: Subject
    let issueDate: String
    let invoiceType: String
    let currency: String
    let netAmount: Double
    let grossAmount: Double
    let vatAmount: Double
    var permanentStorageDate: String? = nil
    var invoiceNumber: String? = nil
    var invoiceHash: String? = nil
    var counterpartyType: String? = nil
    var counterpartyId: String? = nil
    var counterpartyName: String? = nil
}

/// Whole grosze, or nil for a value with more than two decimals, not finite, or ≥ 10¹⁰ PLN in magnitude.
func grosze(_ amount: Double) -> Int64? {
    guard amount.isFinite, abs(amount) < maxGroszeMagnitude else { return nil }
    let scaled = amount * 100
    let whole = scaled.rounded()
    return abs(scaled - whole) <= groszeTolerance ? Int64(whole) : nil
}

/// Throws `Nieprawidłowe metadane faktury <quoted> do podsumowania roku` unless the three amounts are whole grosze,
/// invoiceType is present and issueDate is YYYY-MM-DD.
func ledgerEntry(_ invoice: InvoiceMetadata, subject: Subject) throws -> LedgerEntry {
    guard let netAmount = invoice.netAmount, let vatAmount = invoice.vatAmount, let invoiceType = invoice.invoiceType,
          [netAmount, invoice.grossAmount, vatAmount].allSatisfy({ grosze($0) != nil }),
          invoice.issueDate.wholeMatch(of: issueDatePattern) != nil
    else { throw KsefError("Nieprawidłowe metadane faktury \(quoted(invoice.ksefNumber)) do podsumowania roku") }
    var entry = LedgerEntry(
        ksefNumber: invoice.ksefNumber, subjectType: subject, issueDate: invoice.issueDate, invoiceType: invoiceType,
        currency: invoice.currency, netAmount: netAmount, grossAmount: invoice.grossAmount, vatAmount: vatAmount,
        permanentStorageDate: invoice.permanentStorageDate, invoiceNumber: invoice.invoiceNumber, invoiceHash: invoice.invoiceHash
    )
    switch subject {
    case .buyer:
        (entry.counterpartyType, entry.counterpartyId, entry.counterpartyName) = ("Nip", invoice.seller.nip, invoice.seller.name)
    case .seller:
        if let buyer = invoice.buyer {
            (entry.counterpartyType, entry.counterpartyId, entry.counterpartyName) = (buyer.identifier.type, buyer.identifier.value, buyer.name)
        }
    }
    return entry
}

/// An invoice whose metadata the ledger cannot sum; recorded in ledger-state.json so that it is neither retried nor logged again.
struct SkippedInvoice: Decodable, Equatable {
    let subjectType: Subject
    let ksefNumber: String
}

private struct LedgerState: Decodable {
    let buyer: String?
    let seller: String?
    let completeAt: String?
    let skipped: [SkippedInvoice]?
    let since: Int?

    private enum CodingKeys: String, CodingKey {
        case buyer = "Subject2", seller = "Subject1", completeAt, skipped, since
    }
}

/// True when `ledger-state.json` is readable and has no `since`; an unreadable state is left for `Ledger.open` to report.
func ledgerStateLacksSince(_ dataDir: URL) -> Bool {
    guard let data = try? readIfExists(dataDir.appendingPathComponent("ledger-state.json")),
          let state = try? JSONDecoder().decode(LedgerState.self, from: data) else { return false }
    return state.since == nil
}

/// Used by one run at a time.
final class Ledger {
    private let dataDir: URL
    private var checkpoints: [Subject: String]
    private var known: Set<String>
    private(set) var entries: [LedgerEntry]
    private(set) var completeAt: String?
    private(set) var skipped: [SkippedInvoice]
    /// The first year the ledger covers; nil in a ledger written before ADR-0018.
    private(set) var since: Int?
    let duplicates: Int
    let tornLineDropped: Bool

    private init(
        dataDir: URL, entries: [LedgerEntry], checkpoints: [Subject: String], completeAt: String?, skipped: [SkippedInvoice],
        since: Int?, duplicates: Int, tornLineDropped: Bool
    ) {
        self.dataDir = dataDir
        self.entries = entries
        self.checkpoints = checkpoints
        self.completeAt = completeAt
        self.skipped = skipped
        self.since = since
        self.duplicates = duplicates
        self.tornLineDropped = tornLineDropped
        known = Set(entries.map { Self.key($0.subjectType, $0.ksefNumber) })
            .union(skipped.map { Self.key($0.subjectType, $0.ksefNumber) })
    }

    /// `truncate` false never writes: a dropped torn last line stays in the file.
    static func open(dataDir: URL, truncate: Bool = true) throws -> Ledger {
        let lines: JsonLines<LedgerEntry>? = try readJsonLines(
            dataDir.appendingPathComponent("ledger.jsonl"), name: "ledger.jsonl", key: { Self.key($0.subjectType, $0.ksefNumber) }, truncate: truncate
        )
        let entries = lines?.items ?? []
        var checkpoints: [Subject: String] = [:]
        var completeAt: String?
        var skipped: [SkippedInvoice] = []
        var since: Int?
        if let data = try readIfExists(dataDir.appendingPathComponent("ledger-state.json")) {
            guard let state = try? JSONDecoder().decode(LedgerState.self, from: data) else {
                throw KsefError("Uszkodzony plik ledger-state.json")
            }
            checkpoints[.buyer] = state.buyer
            checkpoints[.seller] = state.seller
            completeAt = state.completeAt
            skipped = state.skipped ?? []
            since = state.since
        }
        return Ledger(
            dataDir: dataDir, entries: entries, checkpoints: checkpoints, completeAt: completeAt, skipped: skipped,
            since: since, duplicates: lines?.duplicates ?? 0, tornLineDropped: lines?.tornLineDropped ?? false
        )
    }

    func checkpoint(_ subject: Subject) -> String? { checkpoints[subject] }

    func has(_ subject: Subject, _ ksefNumber: String) -> Bool { known.contains(Self.key(subject, ksefNumber)) }

    /// Not `append`: a method of that name would shadow the free `append(_:to:)`.
    func add(_ entry: LedgerEntry) throws {
        var fields: [(String, JSONValue)] = [
            ("ksefNumber", .string(entry.ksefNumber)),
            ("subjectType", .string(entry.subjectType.rawValue)),
            ("issueDate", .string(entry.issueDate)),
            ("invoiceType", .string(entry.invoiceType)),
            ("currency", .string(entry.currency)),
            ("netAmount", .number(entry.netAmount)),
            ("grossAmount", .number(entry.grossAmount)),
            ("vatAmount", .number(entry.vatAmount)),
        ]
        let optional: [(String, String?)] = [
            ("permanentStorageDate", entry.permanentStorageDate), ("invoiceNumber", entry.invoiceNumber),
            ("invoiceHash", entry.invoiceHash), ("counterpartyType", entry.counterpartyType),
            ("counterpartyId", entry.counterpartyId), ("counterpartyName", entry.counterpartyName),
        ]
        for (key, value) in optional { if let value { fields.append((key, .string(value))) } }
        let line = JSONValue.object(fields).compact() + "\n"
        try append(Data(line.utf8), to: dataDir.appendingPathComponent("ledger.jsonl"))
        entries.append(entry)
        known.insert(Self.key(entry.subjectType, entry.ksefNumber))
    }

    func writeCheckpoint(_ subject: Subject, _ value: String) throws {
        var updated = checkpoints
        updated[subject] = value
        try writeState(checkpoints: updated, completeAt: completeAt, since: since, skipped: skipped)
        checkpoints = updated
    }

    func writeCompleteAt(_ instant: Date) throws {
        let value = KsefTime.iso(instant)
        try writeState(checkpoints: checkpoints, completeAt: value, since: since, skipped: skipped)
        completeAt = value
    }

    func setSince(_ year: Int) throws {
        try writeState(checkpoints: checkpoints, completeAt: completeAt, since: year, skipped: skipped)
        since = year
    }

    func skip(_ subject: Subject, _ ksefNumber: String) throws {
        let updated = skipped + [SkippedInvoice(subjectType: subject, ksefNumber: ksefNumber)]
        try writeState(checkpoints: checkpoints, completeAt: completeAt, since: since, skipped: updated)
        skipped = updated
        known.insert(Self.key(subject, ksefNumber))
    }

    private func writeState(checkpoints: [Subject: String], completeAt: String?, since: Int?, skipped: [SkippedInvoice]) throws {
        var fields: [(String, JSONValue)] = []
        for subject in [Subject.buyer, .seller] {
            if let checkpoint = checkpoints[subject] { fields.append((subject.rawValue, .string(checkpoint))) }
        }
        if let completeAt { fields.append(("completeAt", .string(completeAt))) }
        if let since { fields.append(("since", .number(Double(since)))) }
        if !skipped.isEmpty {
            let items = skipped.map {
                JSONValue.object([("subjectType", .string($0.subjectType.rawValue)), ("ksefNumber", .string($0.ksefNumber))])
            }
            fields.append(("skipped", .array(items)))
        }
        try writeAtomic(Data((JSONValue.object(fields).compact() + "\n").utf8), to: dataDir.appendingPathComponent("ledger-state.json"))
    }

    private static func key(_ subject: Subject, _ ksefNumber: String) -> String { "\(subject.rawValue) \(ksefNumber)" }
}

func yearStart(_ year: Int) -> String { "\(year)-01-01T00:00:00+01:00" }

/// An invoice whose metadata cannot be summed is recorded as skipped and logged, unless its KSeF number is itself
/// malformed: that cannot be recorded safely, so the error stops the ledger.
///
/// Starts at the checkpoint when it is at or after `yearStart(min(year - 1, floorYear ?? year))`, else at `yearStart(floorYear ?? year)` (ADR-0016).
func syncLedger(
    _ subject: Subject, ledger: Ledger, query: Query, year: Int, floorYear: Int? = nil,
    now: @Sendable () -> Date, log: @Sendable (String) -> Void
) async throws -> SyncOutcome {
    let floor = floorYear ?? year
    var from = yearStart(floor)
    if let checkpoint = ledger.checkpoint(subject), let checkpointMillis = KsefTime.millis(checkpoint),
       let resumeMillis = KsefTime.millis(yearStart(min(year - 1, floor))), checkpointMillis >= resumeMillis {
        from = checkpoint
    }
    return try await walkWindows(
        from: from, query: query, now: now,
        process: { invoices in
            for invoice in invoices where !ledger.has(subject, invoice.ksefNumber) {
                let entry: LedgerEntry
                do {
                    entry = try ledgerEntry(invoice, subject: subject)
                } catch let error where invoice.ksefNumber.wholeMatch(of: ksefNumberPattern) != nil {
                    try ledger.skip(subject, invoice.ksefNumber)
                    log("ledger \(subject.rawValue) skipped \(quoted(invoice.ksefNumber)): \(errorMessage(error))")
                    continue
                }
                try ledger.add(entry)
            }
            return nil
        },
        writeCheckpoint: { try ledger.writeCheckpoint(subject, $0) }
    )
}

private struct QuitRequested: Error {}
private struct TokenExpiresSoon: Error {}

/// True once, for the first caller; the token check then applies to every later query of the subject in the run.
private final class FirstQuery: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = true

    func take() -> Bool {
        lock.withLock {
            defer { pending = false }
            return pending
        }
    }
}

/// Never throws; true when both subjects reached the open window and completeAt was written.
/// `onProblem` gets the reason when it stops on an error; a rate limit, a quit and an access token about to expire are expected stops and give none.
/// The first metadata query of each subject goes out whatever the token's remaining time, so that a clock running ahead of KSeF's does not stop the step before it sends anything; a window's later pages are still checked.
/// A truly expired token answers 401 there and becomes the problem. Per subject because a finished subject spends its first query re-polling the open window.
/// Pauses before every metadata query, the first included, so that it stays under KSeF's 8 queries per second.
func updateLedger(
    dataDir: URL, query: (Subject) -> Query, tokenValidUntil: String, now: @escaping @Sendable () -> Date,
    sleep: @escaping @Sendable (Int) async -> Void, log: @Sendable (String) -> Void, stopRequested: @escaping @Sendable () -> Bool = { false },
    onTornLine: @Sendable () -> Void = {}, onProblem: (String) -> Void = { _ in }
) async -> Bool {
    let ledger: Ledger
    do {
        ledger = try Ledger.open(dataDir: dataDir)
    } catch {
        log("ledger stopped: \(errorMessage(error))")
        onProblem(errorMessage(error))
        return false
    }
    if ledger.tornLineDropped {
        log("dropped a torn last line of ledger.jsonl")
        onTornLine()
    }
    if ledger.duplicates > 0 { log("\(ledger.duplicates) duplicate lines in ledger.jsonl") }
    let year = warsawYear(now())
    do {
        if ledger.since == nil { try ledger.setSince(year) }
    } catch {
        log("ledger stopped: \(errorMessage(error))")
        onProblem(errorMessage(error))
        return false
    }
    for subject in [Subject.buyer, .seller] {
        let firstQuery = FirstQuery()
        let unpaced = query(subject)
        let paced: Query = { window, pageOffset in
            await sleep(ledgerQueryPauseMs)
            if stopRequested() { throw QuitRequested() }
            if !firstQuery.take(), tokenExpiresSoon(tokenValidUntil, now: now) { throw TokenExpiresSoon() }
            return try await unpaced(window, pageOffset)
        }
        do {
            if case .partial(let reason) = try await syncLedger(
                subject, ledger: ledger, query: paced, year: year, floorYear: ledger.since, now: now, log: log
            ) {
                log("ledger \(subject.rawValue) stopped: \(reason)")
                return false
            }
        } catch is QuitRequested {
            log("ledger stopped: quit")
            return false
        } catch is TokenExpiresSoon {
            log("ledger stopped: token expires soon")
            return false
        } catch {
            log("ledger \(subject.rawValue) stopped: \(errorMessage(error))")
            onProblem(errorMessage(error))
            return false
        }
    }
    do {
        try ledger.writeCompleteAt(now())
    } catch {
        log("ledger stopped: \(errorMessage(error))")
        onProblem(errorMessage(error))
        return false
    }
    return true
}
