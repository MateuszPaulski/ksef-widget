import XCTest

final class InvoiceStepperTests: XCTestCase {
    func testLabelsAndBounds() {
        let first = InvoiceStepper(count: 3, index: 0)
        XCTAssertEqual(first.label, "1 z 3")
        XCTAssertFalse(first.canGoBack)
        XCTAssertTrue(first.canGoForward)

        let middle = InvoiceStepper(count: 3, index: 1)
        XCTAssertEqual(middle.label, "2 z 3")
        XCTAssertTrue(middle.canGoBack && middle.canGoForward)

        let last = InvoiceStepper(count: 3, index: 2)
        XCTAssertEqual(last.label, "3 z 3")
        XCTAssertTrue(last.canGoBack)
        XCTAssertFalse(last.canGoForward)
    }

    func testOnlyTwoOrMoreAreShown() {
        XCTAssertFalse(InvoiceStepper(count: 0, index: 0).isShown)
        XCTAssertFalse(InvoiceStepper(count: 1, index: 0).isShown)
        XCTAssertTrue(InvoiceStepper(count: 2, index: 0).isShown)
    }
}
