import Foundation
import KsefCore
import Observation

/// What the windows observe. The run's start time stays in the gate; the health facts read it there.
@MainActor @Observable
final class AppState {
    private(set) var runInProgress = false
    private(set) var runFinishedCount = 0
    private(set) var salesProblem: String?
    private(set) var ledgerProblem: String?
    @ObservationIgnored private(set) var salesFailedBefore: Set<String> = []
    private(set) var summary: SummaryContent?
    private(set) var exclusionNotice: SummaryNotice?
    @ObservationIgnored private var loaded: SummaryStamp?
    @ObservationIgnored private var loading: SummaryStamp?
    @ObservationIgnored private var edits = 0

    func runBegan() { runInProgress = true }

    func runEnded(_ summary: RunSummary?) {
        runInProgress = false
        salesProblem = nextSalesProblem(previous: salesProblem, after: summary)
        ledgerProblem = nextLedgerProblem(previous: ledgerProblem, after: summary)
        salesFailedBefore = nextSalesFailed(previous: salesFailedBefore, after: summary)
        exclusionNotice = nil
        runFinishedCount += 1
    }

    /// `failure` is what `storeExclusion` returned: a successful toggle clears an earlier one.
    func exclusionChanged(failure: SummaryNotice?) {
        edits += 1
        exclusionNotice = failure
    }

    func loadSummaryIfNeeded(settings: Settings, paths: AppPaths) {
        let wanted = SummaryStamp(runsFinished: runFinishedCount, edits: edits, settings: settings)
        guard summaryNeedsLoad(wanted: wanted, loaded: loaded, loading: loading, runInProgress: runInProgress) else { return }
        loading = wanted
        let exclusions = paths.estimateExclusions
        let problem = salesProblem
        let ledgerProblem = ledgerProblem
        Task { [weak self] in
            let content = await Task.detached {
                loadSummary(settings: settings, now: Date(), exclusionsURL: exclusions, salesProblem: problem, ledgerProblem: ledgerProblem)
            }.value
            self?.finishLoading(content, for: wanted)
        }
    }

    // A newer request replaced `loading`: this result is for a key that is no longer current.
    private func finishLoading(_ content: SummaryContent, for stamp: SummaryStamp) {
        guard loading == stamp else { return }
        summary = content
        loaded = stamp
        loading = nil
    }
}
