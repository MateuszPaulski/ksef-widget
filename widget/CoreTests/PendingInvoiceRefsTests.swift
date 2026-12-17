import XCTest
@testable import KsefCore

final class PendingInvoiceRefsTests: XCTestCase {
    private func refs(_ suffixes: String...) -> [InvoiceRef] {
        suffixes.map { InvoiceRef(side: .purchase, ksefNumber: "1234567890-20261210-ABCDEF012345-\($0)", knownViewUrl: nil) }
    }

    func testAClickBeforeTheWindowIsKeptAndShownOnceItExists() {
        var pending = PendingInvoiceRefs()
        XCTAssertNil(pending.receive(refs("01", "02")))
        XCTAssertEqual(pending.ready(), refs("01", "02"))
        XCTAssertNil(pending.ready())
    }

    func testALaterClickReplacesAKeptOne() {
        var pending = PendingInvoiceRefs()
        XCTAssertNil(pending.receive(refs("01")))
        XCTAssertNil(pending.receive(refs("02")))
        XCTAssertEqual(pending.ready(), refs("02"))
    }

    func testAClickAfterTheWindowExistsIsShownAtOnce() {
        var pending = PendingInvoiceRefs()
        XCTAssertNil(pending.ready())
        XCTAssertEqual(pending.receive(refs("01")), refs("01"))
        XCTAssertNil(pending.ready())
    }
}
