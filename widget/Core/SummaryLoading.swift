import Foundation

/// What a loaded summary was built from. The window shows the cached content until this changes.
public struct SummaryStamp: Equatable, Sendable {
    public let runsFinished: Int
    /// Bumped by every exclusion toggle, which changes the content without a run.
    public let edits: Int
    public let settings: Settings

    public init(runsFinished: Int, edits: Int, settings: Settings) {
        self.runsFinished = runsFinished
        self.edits = edits
        self.settings = settings
    }
}

/// Never while a run is in progress: the ledger is being appended to. A toggle made during a run is stored at once and
/// shown when the run ends.
public func summaryNeedsLoad(wanted: SummaryStamp, loaded: SummaryStamp?, loading: SummaryStamp?, runInProgress: Bool) -> Bool {
    !runInProgress && wanted != loaded && wanted != loading
}

public func summaryStatusText(runInProgress: Bool, hasContent: Bool) -> String? {
    if runInProgress { return "Trwa pobieranie — podsumowanie odświeży się po jego zakończeniu." }
    return hasContent ? nil : "Wczytywanie podsumowania…"
}

public func canOpenSummary(state: SettingsState) -> Bool { state.settings != nil }

/// The checkbox on a summary row. Only purchase rows carry it; for any other row nothing is written. True when it wrote.
@discardableResult
public func setExclusion(of row: InvoiceRow, excluded: Bool, url: URL) throws -> Bool {
    guard row.excludable else { return false }
    try setEstimateExclusion(row.id, excluded: excluded, url: url)
    return true
}

/// Shown above the content when the exclusion list could not be written, until the next successful toggle or the reload after a run.
public func exclusionWriteNotice(_ error: any Error) -> SummaryNotice {
    let reason = displayText(errorMessage(error), limit: 200)
    return SummaryNotice(text: "Nie udało się zapisać zmiany „Pomiń w szacunku”: \(reason)", tone: .error)
}

/// `setExclusion`, with the failure turned into the notice the window shows; nil when nothing went wrong.
public func storeExclusion(of row: InvoiceRow, excluded: Bool, url: URL) -> SummaryNotice? {
    do {
        try setExclusion(of: row, excluded: excluded, url: url)
        return nil
    } catch {
        return exclusionWriteNotice(error)
    }
}

/// A run that stopped before the sales step says nothing about it, so the previous problem stands.
public func nextSalesProblem(previous: String?, after summary: RunSummary?) -> String? {
    guard let summary, summary.status == .complete else { return previous }
    return summary.salesProblem
}

/// The ledger step runs in every complete run that is not a dry run; any other run says nothing about it.
/// A new problem replaces the old one; only a step that completed clears it, so a rate-limited or stopped step keeps it.
public func nextLedgerProblem(previous: String?, after summary: RunSummary?) -> String? {
    guard let summary, summary.status == .complete, summary.checked == nil else { return previous }
    if let problem = summary.ledgerProblem { return problem }
    return summary.ledgerCompleted ? nil : previous
}

/// The sales invoices that failed in this session: the union of every run's skipped numbers, kept in memory only.
public func nextSalesFailed(previous: Set<String>, after summary: RunSummary?) -> Set<String> {
    previous.union(summary?.salesSkipped ?? [])
}
