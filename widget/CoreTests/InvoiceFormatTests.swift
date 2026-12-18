import XCTest
@testable import KsefCore

final class InvoiceFormatTests: XCTestCase {
    func testFormatDecimal() {
        let cases: [(String, Int, String)] = [
            ("12345.60", 2, "12\u{00A0}345,60"),
            ("1230", 2, "1230,00"),
            ("0.00000001", 2, "0,00000001"),
            ("-3", 2, "-3,00"),
            ("2.5", 0, "2,5"),
            ("12345.6", 0, "12\u{00A0}345,6"),
            ("1.00", 0, "1"),
        ]
        for (input, minimum, expected) in cases {
            XCTAssertEqual(formatDecimal(input, minFractionDigits: minimum), expected, input)
        }
        for input in ["1e309", "NaN", "12,5", "01.5", ".5", "", "1.123456789"] {
            XCTAssertNil(formatDecimal(input, minFractionDigits: 2), input)
        }
    }

    func testFormatDecimalMatchesFormatAmount() throws {
        for value in ["0.00", "0.13", "1230.00", "12345.67", "1234567.89", "-12345.68", "-0.13", "-0.00", "53.63", "-53.63"] {
            let formatted = try XCTUnwrap(formatDecimal(value, minFractionDigits: 2), value)
            XCTAssertEqual(formatted + " PLN", formatAmount(try XCTUnwrap(Double(value)), "PLN"), value)
        }
    }

    func testDatesAndTimes() {
        XCTAssertEqual(plainDate("2026-12-10"), "10.12.2026")
        for input in ["2026-13-01", "2026-12-32", "10.12.2026"] { XCTAssertNil(plainDate(input), input) }
        XCTAssertEqual(warsawDateTime("2026-12-10T08:30:00Z"), "10.12.2026 09:30")
        XCTAssertEqual(warsawDateTime("2026-07-01T22:15:00.1234567+00:00"), "02.07.2026 00:15")
        XCTAssertNil(warsawDateTime("x"))
    }

    func testAnImpossibleCalendarDateIsNotADate() {
        for input in ["2026-02-31", "2026-04-31", "2025-02-29", "2100-02-29"] { XCTAssertNil(plainDate(input), input) }
        XCTAssertEqual(plainDate("2028-02-29"), "29.02.2028")
        XCTAssertEqual(plainDate("2000-02-29"), "29.02.2000")
        XCTAssertEqual(plainDate("2026-04-30"), "30.04.2026")
        for input in ["2026-02-31T10:00:00", "2026-04-31T10:00", "2025-02-29T10:00:00"] { XCTAssertNil(invoiceDateTime(input), input) }
        XCTAssertEqual(invoiceDateTime("2028-02-29T10:00:00"), "29.02.2028 10:00")
    }

    func testAZonelessDateTimeIsShownAsWritten() {
        XCTAssertEqual(invoiceDateTime("2026-12-10T08:30:00"), "10.12.2026 08:30")
        XCTAssertEqual(invoiceDateTime("2026-12-10T08:30"), "10.12.2026 08:30")
        XCTAssertEqual(invoiceDateTime("2026-07-01T23:59:59.1234567"), "01.07.2026 23:59")
        XCTAssertEqual(invoiceDateTime("2026-12-10T08:30:00Z"), "10.12.2026 09:30")
        XCTAssertEqual(invoiceDateTime("2026-07-01T22:15:00+00:00"), "02.07.2026 00:15")
        for input in [
            "2026-13-10T08:30:00", "2026-12-32T08:30:00", "2026-12-10T24:30:00", "2026-12-10T08:60:00", "2026-12-10T08:30:60",
            "2026-12-10T08:30:00.", "2026-12-10 08:30:00", "2026-12-10T8:30:00", "2026-12-10", "x",
        ] {
            XCTAssertNil(invoiceDateTime(input), input)
        }
    }

    func testGroupAccount() {
        XCTAssertEqual(groupAccount("PL00123456789012345678901234"), "PL00 1234 5678 9012 3456 7890 1234")
        XCTAssertEqual(groupAccount("12345678901234567890123456"), "12 3456 7890 1234 5678 9012 3456")
        XCTAssertNil(groupAccount("pl00 12"))
    }
}
