import XCTest
@testable import KsefCore

private let A = "2222222222-20261201-000001123456-AB"

final class SummaryLoadingTests: XCTestCase {
    private func settings(_ rate: Int? = 120) -> Settings {
        Settings(nip: "5265877635", environment: .prod, startDate: "2026-01-01", dataDir: "/tmp/x", verified: true, ryczaltRatePermille: rate)
    }

    private func stamp(runs: Int = 1, edits: Int = 0, _ settings: Settings? = nil) -> SummaryStamp {
        SummaryStamp(runsFinished: runs, edits: edits, settings: settings ?? self.settings())
    }

    func testTheSummaryLoadsOnceForAKeyAndAgainWhenAnythingItDependsOnChanges() {
        let current = stamp()
        XCTAssertTrue(summaryNeedsLoad(wanted: current, loaded: nil, loading: nil, runInProgress: false))
        XCTAssertFalse(summaryNeedsLoad(wanted: current, loaded: current, loading: nil, runInProgress: false))
        XCTAssertFalse(summaryNeedsLoad(wanted: current, loaded: nil, loading: current, runInProgress: false))

        XCTAssertTrue(summaryNeedsLoad(wanted: stamp(runs: 2), loaded: current, loading: nil, runInProgress: false), "a run finished")
        XCTAssertTrue(summaryNeedsLoad(wanted: stamp(edits: 1), loaded: current, loading: nil, runInProgress: false), "an exclusion changed")
        XCTAssertTrue(summaryNeedsLoad(wanted: stamp(settings(85)), loaded: current, loading: nil, runInProgress: false), "a setting changed")
        XCTAssertTrue(summaryNeedsLoad(wanted: stamp(runs: 2), loaded: current, loading: current, runInProgress: false), "a load for an older key is in flight")
    }

    func testNothingLoadsWhileARunIsInProgress() {
        XCTAssertFalse(summaryNeedsLoad(wanted: stamp(), loaded: nil, loading: nil, runInProgress: true))
        XCTAssertFalse(summaryNeedsLoad(wanted: stamp(edits: 1), loaded: stamp(), loading: nil, runInProgress: true))
    }

    func testTheStatusTextNamesAnInProgressRunOrTheLoad() {
        let running = "Trwa pobieranie — podsumowanie odświeży się po jego zakończeniu."
        XCTAssertEqual(summaryStatusText(runInProgress: true, hasContent: true), running)
        XCTAssertEqual(summaryStatusText(runInProgress: true, hasContent: false), running)
        XCTAssertEqual(summaryStatusText(runInProgress: false, hasContent: false), "Wczytywanie podsumowania…")
        XCTAssertNil(summaryStatusText(runInProgress: false, hasContent: true))
    }

    func testTheSummaryOpensOnlyWithReadySettings() {
        XCTAssertTrue(canOpenSummary(state: .ready(settings())))
        XCTAssertTrue(canOpenSummary(state: .ready(Settings(nip: "1", environment: .test, startDate: "2026-01-01", dataDir: "/x", verified: false))))
        XCTAssertFalse(canOpenSummary(state: .missing))
        XCTAssertFalse(canOpenSummary(state: .broken))
    }

    func testOnlyAPurchaseRowCanBeExcluded() throws {
        let file = try temporaryDirectory().appendingPathComponent("app/estimate-exclusions.json")
        func row(excludable: Bool) -> InvoiceRow { InvoiceRow(id: A, text: "t", amount: "1,00 PLN", url: nil, excludable: excludable, excluded: false) }

        XCTAssertFalse(try setExclusion(of: row(excludable: false), excluded: true, url: file))
        XCTAssertFalse(exists(file))

        XCTAssertTrue(try setExclusion(of: row(excludable: true), excluded: true, url: file))
        XCTAssertEqual(readEstimateExclusions(file).excluded, [A])
        XCTAssertTrue(try setExclusion(of: row(excludable: true), excluded: false, url: file))
        XCTAssertEqual(readEstimateExclusions(file).excluded, [])
    }

    func testAFailedExclusionWriteGivesAnErrorNotice() throws {
        let blocker = try temporaryDirectory().appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker)
        let row = InvoiceRow(id: A, text: "t", amount: "1,00 PLN", url: nil, excludable: true, excluded: false)

        let notice = try XCTUnwrap(storeExclusion(of: row, excluded: true, url: blocker.appendingPathComponent("estimate-exclusions.json")))

        XCTAssertEqual(notice.tone, .error)
        XCTAssertTrue(notice.text.hasPrefix("Nie udało się zapisać zmiany „Pomiń w szacunku”: "), notice.text)
        XCTAssertGreaterThan(notice.text.count, "Nie udało się zapisać zmiany „Pomiń w szacunku”: ".count)
    }

    func testASuccessfulOrIgnoredExclusionLeavesNoNotice() throws {
        let file = try temporaryDirectory().appendingPathComponent("estimate-exclusions.json")
        func row(excludable: Bool) -> InvoiceRow { InvoiceRow(id: A, text: "t", amount: "1,00 PLN", url: nil, excludable: excludable, excluded: false) }

        XCTAssertNil(storeExclusion(of: row(excludable: true), excluded: true, url: file))
        XCTAssertEqual(readEstimateExclusions(file).excluded, [A])
        XCTAssertNil(storeExclusion(of: row(excludable: false), excluded: true, url: file))
    }

    func testTheReasonInTheNoticeIsDisplaySafeAndShort() {
        let notice = exclusionWriteNotice(KsefError("\u{202E}" + String(repeating: "x", count: 300)))

        XCTAssertFalse(notice.text.contains("\u{202E}"))
        XCTAssertEqual(notice.text, "Nie udało się zapisać zmiany „Pomiń w szacunku”: " + String(repeating: "x", count: 199) + "…")
    }

    func testTheSalesProblemFollowsOnlyARunThatReachedTheSalesStep() {
        func summary(_ status: RunStatus, problem: String?) -> RunSummary {
            var summary = RunSummary(startedAt: Date(), status: status, reason: nil, failureKey: nil, saved: [], checked: nil)
            summary.salesProblem = problem
            return summary
        }
        XCTAssertEqual(nextSalesProblem(previous: nil, after: summary(.complete, problem: "X")), "X")
        XCTAssertNil(nextSalesProblem(previous: "X", after: summary(.complete, problem: nil)), "a later complete run clears it")
        XCTAssertEqual(nextSalesProblem(previous: "X", after: summary(.partial, problem: nil)), "X")
        XCTAssertEqual(nextSalesProblem(previous: "X", after: summary(.failed, problem: nil)), "X")
        XCTAssertEqual(nextSalesProblem(previous: "X", after: nil), "X", "a setup failure never reached KSeF")
    }

    func testTheLedgerProblemFollowsOnlyARunThatReachedTheLedgerStep() {
        func summary(_ status: RunStatus, problem: String?, completed: Bool = false, dryRun: Bool = false) -> RunSummary {
            var summary = RunSummary(
                startedAt: Date(), status: status, reason: nil, failureKey: nil, saved: [], checked: dryRun ? DryRunCounts(listed: 0, notSaved: 0) : nil
            )
            summary.ledgerProblem = problem
            summary.ledgerCompleted = completed
            return summary
        }
        XCTAssertEqual(nextLedgerProblem(previous: nil, after: summary(.complete, problem: "X")), "X")
        XCTAssertEqual(nextLedgerProblem(previous: "X", after: summary(.complete, problem: "Y")), "Y", "a new problem replaces it")
        XCTAssertNil(nextLedgerProblem(previous: "X", after: summary(.complete, problem: nil, completed: true)), "a completed step clears it")
        XCTAssertEqual(
            nextLedgerProblem(previous: "X", after: summary(.complete, problem: nil)), "X", "a rate-limited or stopped step keeps it"
        )
        XCTAssertNil(nextLedgerProblem(previous: nil, after: summary(.complete, problem: nil)))
        XCTAssertEqual(nextLedgerProblem(previous: "X", after: summary(.partial, problem: nil)), "X")
        XCTAssertEqual(nextLedgerProblem(previous: "X", after: summary(.failed, problem: nil)), "X")
        XCTAssertEqual(nextLedgerProblem(previous: "X", after: summary(.complete, problem: nil, dryRun: true)), "X", "a dry run never reaches the ledger")
        XCTAssertEqual(nextLedgerProblem(previous: "X", after: nil), "X", "a setup failure never reached KSeF")
        XCTAssertNil(nextLedgerProblem(previous: nil, after: nil))
    }

    func testTheSalesFailuresOfRunsAreKeptAsAUnionAndNeverLostToAStoppedRun() {
        func summary(_ status: RunStatus, skipped: [String]) -> RunSummary {
            var summary = RunSummary(startedAt: Date(), status: status, reason: nil, failureKey: nil, saved: [], checked: nil)
            summary.salesSkipped = skipped
            return summary
        }
        XCTAssertEqual(nextSalesFailed(previous: [], after: summary(.complete, skipped: ["A", "B"])), ["A", "B"])
        XCTAssertEqual(nextSalesFailed(previous: ["A"], after: summary(.complete, skipped: ["B"])), ["A", "B"])
        XCTAssertEqual(nextSalesFailed(previous: ["A"], after: summary(.complete, skipped: [])), ["A"], "a number that now succeeds is saved, so it never comes back")
        XCTAssertEqual(nextSalesFailed(previous: ["A"], after: summary(.partial, skipped: [])), ["A"])
        XCTAssertEqual(nextSalesFailed(previous: ["A"], after: nil), ["A"], "a setup failure never reached KSeF")
    }
}
