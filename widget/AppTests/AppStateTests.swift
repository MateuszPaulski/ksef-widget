import Foundation
import KsefCore
import XCTest

@MainActor
final class AppStateTests: XCTestCase {
    private let failure = exclusionWriteNotice(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "brak uprawnień"]))

    func testAFailedExclusionWriteIsKeptUntilASuccessfulToggle() {
        let state = AppState()

        state.exclusionChanged(failure: failure)
        XCTAssertEqual(state.exclusionNotice, failure)

        state.exclusionChanged(failure: nil)
        XCTAssertNil(state.exclusionNotice)
    }

    func testTheReloadAfterARunClearsIt() {
        let state = AppState()
        state.exclusionChanged(failure: failure)

        state.runBegan()
        XCTAssertEqual(state.exclusionNotice, failure)
        state.runEnded(nil)

        XCTAssertNil(state.exclusionNotice)
    }

    func testNoSalesFailuresAreRememberedAtStartOrAfterARunThatNeverReachedKsef() {
        let state = AppState()
        XCTAssertEqual(state.salesFailedBefore, [])

        state.runBegan()
        state.runEnded(nil)

        XCTAssertEqual(state.salesFailedBefore, [])
        XCTAssertNil(state.ledgerProblem)
    }
}
