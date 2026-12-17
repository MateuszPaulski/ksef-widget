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
}
