import Foundation

let salesDownloadCeiling = 30
/// A sales invoice that fails this many times in one run ends the step: something is wrong beyond that invoice.
private let salesFailuresPerRun = 3

/// One line of `sales-index.jsonl` (ADR-0019).
struct SalesIndexEntry: Decodable, Equatable {
    let ksefNumber: String
    let invoiceNumber: String
    let issueDate: String
    let buyerType: String
    let buyerId: String?
    let buyerName: String?
    let grossAmount: Double
    let currency: String
    let permanentStorageDate: String
    let invoiceHash: String
    let file: String
    let savedAt: String

    var jsonLine: String {
        var fields: [(String, JSONValue)] = [
            ("ksefNumber", .string(ksefNumber)), ("invoiceNumber", .string(invoiceNumber)), ("issueDate", .string(issueDate)),
            ("buyerType", .string(buyerType)),
        ]
        if let buyerId { fields.append(("buyerId", .string(buyerId))) }
        if let buyerName { fields.append(("buyerName", .string(buyerName))) }
        fields += [
            ("grossAmount", .number(grossAmount)), ("currency", .string(currency)),
            ("permanentStorageDate", .string(permanentStorageDate)), ("invoiceHash", .string(invoiceHash)),
            ("file", .string(file)), ("savedAt", .string(savedAt)),
        ]
        return JSONValue.object(fields).compact() + "\n"
    }
}

struct SalesOutcome: Equatable {
    let saved: Int
    /// The first error or hash mismatch of the step; a ceiling, a rate limit, a quit or an expiring token are not problems.
    let problem: String?
}

/// Downloads the XML of `Subject1` ledger lines that have no sales-index entry, oldest first, never past the
/// ceiling of all downloads in the rolling hour. Never throws. A hash mismatch or a client error (4xx but 401 and 429) skips
/// that invoice for the run, up to three times; any other failure ends the step. The first problem is returned (ADR-0019).
func syncSalesXml(
    ledger: Ledger, store: Store, tokenValidUntil: String, download: @Sendable (String) async throws -> Data,
    now: @Sendable () -> Date, sleep: @Sendable (Int) async -> Void, stopRequested: @Sendable () -> Bool,
    log: @Sendable (String) -> Void
) async -> SalesOutcome {
    var saved = 0
    var failures = 0
    var firstProblem: String?
    func stopped(_ problem: String) -> SalesOutcome {
        log("sales download stopped: \(problem)")
        return SalesOutcome(saved: saved, problem: firstProblem ?? problem)
    }
    if let problem = store.salesIndexProblem { return stopped(problem) }

    /// Records a failure of one invoice; the outcome is non-nil once the run has had too many.
    func skip(_ entry: LedgerEntry, _ error: any Error) -> SalesOutcome? {
        let problem = errorMessage(error)
        failures += 1
        firstProblem = firstProblem ?? problem
        log("sales skipped \(quoted(entry.ksefNumber)): \(problem)")
        return failures >= salesFailuresPerRun ? stopped(problem) : nil
    }

    func storedAt(_ entry: LedgerEntry) -> Int64 { entry.permanentStorageDate.flatMap(KsefTime.millis) ?? .max }
    let candidates = ledger.entries
        .filter { $0.subjectType == .seller && $0.invoiceHash != nil && !store.hasSale($0.ksefNumber) }
        .sorted { (storedAt($0), $0.ksefNumber) < (storedAt($1), $1.ksefNumber) }

    // The purchase step's last download is the previous one: its save time stands for it.
    var lastDownloadAt = store.lastSavedAtMillis
    for entry in candidates {
        if stopRequested() { break }
        guard entry.ksefNumber.wholeMatch(of: ksefNumberPattern) != nil else {
            log("sales skipped \(quoted(entry.ksefNumber)): invalid KSeF number")
            continue
        }
        guard entry.issueDate.wholeMatch(of: issueDatePattern) != nil else {
            log("sales skipped \(quoted(entry.ksefNumber)): invalid issue date")
            continue
        }
        if store.savedSince(now().addingTimeInterval(-Double(hourMillis) / 1000)) >= salesDownloadCeiling { break }
        if let validUntil = KsefTime.millis(tokenValidUntil), validUntil - KsefTime.millis(now()) < tokenMarginMs { break }
        if let last = lastDownloadAt {
            let wait = min(Int64(minDownloadIntervalMs), Int64(minDownloadIntervalMs) - (KsefTime.millis(now()) - last))
            if wait > 0 { await sleep(Int(wait)) }
            if stopRequested() { break }
        }
        lastDownloadAt = KsefTime.millis(now())
        do {
            let bytes = try await download(entry.ksefNumber)
            do {
                try verifyInvoiceHash(bytes, ksefNumber: entry.ksefNumber, expected: entry.invoiceHash ?? "")
            } catch {
                if let outcome = skip(entry, error) { return outcome }
                continue
            }
            try store.saveSale(entry, xml: bytes)
            saved += 1
        } catch is RateLimitError {
            // Transient: the next run continues, so it is no health warning.
            log("sales download stopped: rate limited")
            return SalesOutcome(saved: saved, problem: firstProblem)
        } catch let error as KsefApiError where (400..<500).contains(error.status) && error.status != 401 {
            if let outcome = skip(entry, error) { return outcome }
        } catch {
            return stopped(errorMessage(error))
        }
    }
    return SalesOutcome(saved: saved, problem: firstProblem)
}
