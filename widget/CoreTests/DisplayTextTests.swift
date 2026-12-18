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

    func testFillerScalarsAloneLeaveAnEmptyStringAndNextToTextStayAsTheyAre() {
        for scalar in ["\u{3164}", "\u{115F}", "\u{1160}", "\u{FFA0}", "\u{2800}"] as [String] {
            let name = scalar.unicodeScalars.map(\.value).description
            XCTAssertEqual(displayText(scalar, limit: 40), "", name)
            XCTAssertEqual(displayText(scalar + scalar + " ", limit: 40), "", name)
            XCTAssertEqual(displayText(scalar + "A", limit: 40), scalar + "A", name)
            XCTAssertEqual(displayText("A" + scalar + "B", limit: 40), "A" + scalar + "B", name)
        }
        XCTAssertEqual(sellerDisplayName("\u{3164}\u{2800}", nip: "5265877635", limit: 40), "NIP 5265877635")
    }

    func testOrdinaryTextStaysVisible() {
        for raw in ["12345", "...", "—", "😀", "👨‍👩‍👧", "🏳️‍🌈", "Zażółć", "한글", "안녕하세요", "⠁"] {
            XCTAssertEqual(displayText(raw, limit: 40), raw, raw)
        }
    }

    func testOneClusterCannotCarryAnUnboundedRun() {
        let cluster = "\u{1F468}" + String(repeating: "\u{200D}\u{1F468}", count: 500)
        XCTAssertEqual(cluster.count, 1)

        let shown = displayText(cluster, limit: 40)

        XCTAssertLessThanOrEqual(shown.unicodeScalars.count, 40 * 4 + 1)
        XCTAssertEqual(shown.unicodeScalars.first, "\u{1F468}")
        XCTAssertEqual(shown.unicodeScalars.last, "…")
        XCTAssertEqual(displayText(String(repeating: "\u{0301}", count: 500), limit: 40), "")
    }

    func testAtMostFourCombiningMarksPerCharacter() {
        let mark = "\u{0301}"
        XCTAssertEqual(displayText("a" + String(repeating: mark, count: 50), limit: 40), "a" + String(repeating: mark, count: 4))
        XCTAssertEqual(displayText("a" + String(repeating: mark, count: 4) + "b", limit: 40), "a" + String(repeating: mark, count: 4) + "b")
        XCTAssertEqual(
            displayText("Z" + String(repeating: mark, count: 200) + "Z" + String(repeating: "\u{20DD}\u{0903}", count: 9), limit: 40),
            "Z" + String(repeating: mark, count: 4) + "Z\u{20DD}\u{0903}\u{20DD}\u{0903}"
        )
        for raw in ["\u{00E9}", "e\u{0301}", "👨‍👩‍👧", "🇵🇱", "🏳️‍🌈", "1️⃣", "Zażółć"] {
            XCTAssertEqual(displayText(raw, limit: 40), raw, raw)
        }
    }

    func testRunsOfBlankCharactersCollapse() {
        XCTAssertEqual(displayText("a" + String(repeating: "\u{3000}", count: 300) + "b", limit: 40), "a\u{3000}b")
        XCTAssertEqual(displayText("a  b", limit: 40), "a b")
        XCTAssertEqual(displayText("a \u{00A0}\t b", limit: 40), "a b")
        XCTAssertEqual(displayText("12\u{00A0}345,60 PLN", limit: 40), "12\u{00A0}345,60 PLN")
        XCTAssertEqual(displayText("a b", limit: 40), "a b")
    }

    func testIsolated() {
        XCTAssertEqual(isolated("a"), "\u{2068}a\u{2069}")
    }

    func testDisplayParagraphs() {
        let footer = displayParagraphs("Dziękujemy za współpracę.\nReklamacje: x\r\n\r\nOstatni", limit: 3500, maxParagraphs: 50)
        XCTAssertEqual(footer.paragraphs, ["Dziękujemy za współpracę.", "Reklamacje: x", "Ostatni"])
        XCTAssertFalse(footer.cut)

        let many = displayParagraphs((0..<60).map { "słowo\($0)" }.joined(separator: "\n"), limit: 3500, maxParagraphs: 50)
        XCTAssertEqual(many.paragraphs.count, 50)
        XCTAssertTrue(many.cut)

        let long = displayParagraphs(String(repeating: "a", count: 4000), limit: 3500, maxParagraphs: 50)
        XCTAssertEqual(long.paragraphs.first?.count, 3500)
        XCTAssertEqual(long.paragraphs.first?.last, "…")
        XCTAssertTrue(long.cut)
    }
}
