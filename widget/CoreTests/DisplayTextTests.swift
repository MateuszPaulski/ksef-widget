import XCTest
@testable import KsefCore

final class DisplayTextTests: XCTestCase {
    func testDisplayTextRules() {
        XCTAssertEqual(displayText("\u{202E}LTR\u{2066}x\u{2069}\nline2\t**b**", limit: 100), "LTRx line2 **b**")
        XCTAssertEqual(displayText("a\u{2028}b\u{2029}c", limit: 100), "a b c")
        XCTAssertEqual(displayText("  a\u{0001}b  ", limit: 100), "a b")
        XCTAssertEqual(displayText(String(repeating: "x", count: 300), limit: 200), String(repeating: "x", count: 199) + "…")
        XCTAssertEqual(displayText("Zażółć gęślą jaźń", limit: 100), "Zażółć gęślą jaźń")
        XCTAssertEqual(displayText("👨‍👩‍👧", limit: 100), "👨‍👩‍👧")
    }

    func testNothingVisibleLeavesAnEmptyString() {
        for raw in [
            "\u{200E}", "\u{200B}", "\u{200D}\u{FE0F}", "\u{0301}\u{0301}", " \u{00A0}\u{200E} ", "\u{20DD}", "\u{202E}\n\u{2066}", "",
        ] {
            XCTAssertEqual(displayText(raw, limit: 40), "", raw.unicodeScalars.map(\.value).description)
        }
        XCTAssertEqual(displayText("\u{200E}A\u{200D}", limit: 40), "A\u{200D}")
        XCTAssertEqual(displayText("e\u{0301}", limit: 40), "e\u{0301}")
    }

    func testOneClusterCannotCarryAnUnboundedRun() {
        let cluster = "a" + String(repeating: "\u{0301}", count: 500)
        XCTAssertEqual(cluster.count, 1)

        let shown = displayText(cluster, limit: 40)

        XCTAssertLessThanOrEqual(shown.unicodeScalars.count, 40 * 4 + 1)
        XCTAssertEqual(shown.unicodeScalars.first, "a")
        XCTAssertEqual(shown.unicodeScalars.last, "…")
        XCTAssertEqual(displayText(String(repeating: "\u{0301}", count: 500), limit: 40), "")
        XCTAssertEqual(displayText("a" + String(repeating: "\u{0301}", count: 100), limit: 40), "a" + String(repeating: "\u{0301}", count: 100))
    }
}
