import AppKit
import CryptoKit
import KsefCore
import SwiftUI
import XCTest

private let NOW = Date(timeIntervalSince1970: 1_797_328_800)  // 2026-12-15T10:00:00Z
private let ALFA = "Nip 5260250991"
private let EVIL = "Nip 7010000001"

private struct Line {
    var subject: String
    var date: String
    var net: Double
    var vat: Double
    var currency = "PLN"
    var type = "Vat"
    var number: String
    var malformedHash = false
    var party: (type: String, id: String, name: String)
}

// The view is hosted in a never-shown window and its layer is cached, as in SettingsRenderTests.
@MainActor
final class SummaryRenderTests: XCTestCase {
    private var counter = 0
    private var hashCounter = 0

    private func cleanUp(_ url: URL) { addTeardownBlock { try? FileManager.default.removeItem(at: url) } }

    private func ksefNumber(_ subject: String, _ date: String) -> String {
        counter += 1
        let nip = subject == "Subject1" ? "5265877635" : "5260250991"
        return "\(nip)-\(date.replacingOccurrences(of: "-", with: ""))-\(String(format: "%06X", counter))123456-AB"
    }

    private func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// Base64 of a SHA-256, the shape KSeF returns and the rows need to link; one per call.
    private func nextHash(malformed: Bool) -> String {
        hashCounter += 1
        return malformed ? "hash\(hashCounter)" : Data(SHA256.hash(data: Data("invoice \(hashCounter)".utf8))).base64EncodedString()
    }

    private func text(_ line: Line, number: String? = nil) -> String {
        let number = number ?? ksefNumber(line.subject, line.date)
        let object: [String: Any] = [
            "ksefNumber": number, "subjectType": line.subject, "issueDate": line.date, "invoiceType": line.type, "currency": line.currency,
            "netAmount": round2(line.net), "grossAmount": round2(line.net + line.vat), "vatAmount": round2(line.vat),
            "permanentStorageDate": "\(line.date)T09:00:00.0000000+00:00", "invoiceNumber": line.number, "invoiceHash": nextHash(malformed: line.malformedHash),
            "counterpartyType": line.party.type, "counterpartyId": line.party.id, "counterpartyName": line.party.name,
        ]
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func settings(_ dir: URL, period: VatPeriod, permille: Int?) -> KsefCore.Settings {
        KsefCore.Settings(
            nip: "5265877635", environment: .prod, startDate: "2025-01-01", dataDir: dir.path, verified: true,
            vatPeriod: period, ryczaltRatePermille: permille
        )
    }

    private func folder(ledger: String?, state: String?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ksef-render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        cleanUp(dir)
        try Data("{\"nip\":\"5265877635\",\"environment\":\"prod\",\"formatVersion\":2}\n".utf8).write(to: dir.appendingPathComponent("identity.json"))
        if let ledger { try Data(ledger.utf8).write(to: dir.appendingPathComponent("ledger.jsonl")) }
        if let state { try Data(state.utf8).write(to: dir.appendingPathComponent("ledger-state.json")) }
        return dir
    }

    private func exclusions(_ numbers: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ksef-render-\(UUID().uuidString).json")
        cleanUp(url)
        let list = numbers.map { "\"\($0)\"" }.joined(separator: ",")
        try Data("{\"excluded\":[\(list)]}\n".utf8).write(to: url)
        return url
    }

    private func supplier(_ id: String, _ name: String) -> (type: String, id: String, name: String) { ("Nip", id, name) }

    // MARK: content

    private func realistic() throws -> SummaryContent {
        let alfa = supplier("5260250991", "Dostawca Alfa Sp. z o.o.")
        let gamma = supplier("7740001451", "Serwer Gamma GmbH")
        let beta = supplier("5252674811", "Hurtownia Beta S.A.")
        var ledger = ""
        var excluded = ""
        for month in 1...12 {
            let date = "2026-\(String(format: "%02d", month))-12"
            let alfaNumber = ksefNumber("Subject2", date)
            if month == 12 { excluded = alfaNumber }
            ledger += text(Line(subject: "Subject2", date: date, net: 1000 + Double(month) * 10, vat: (1000 + Double(month) * 10) * 0.23, number: "FV/OP/\(month)/2026", party: alfa), number: alfaNumber)
            ledger += text(Line(subject: "Subject2", date: date, net: 49.9, vat: 0, currency: "EUR", number: "H\(month)0022", party: gamma))
            if month % 3 == 0 {
                ledger += text(Line(subject: "Subject2", date: date, net: 300.5, vat: 69.12, number: "ALG/\(month)", party: beta))
            }
            ledger += text(Line(subject: "Subject1", date: date, net: 9000, vat: 2070, number: "FS/\(month)/2026", party: ("Nip", "5213456789", "Klient Jeden Sp. z o.o.")))
            if month % 3 == 1 {
                ledger += text(Line(subject: "Subject1", date: date, net: 1500, vat: 345, number: "FS/\(month)/B", party: ("Nip", "1132654892", "Pracownia Zielona")))
            }
        }
        ledger += text(Line(subject: "Subject2", date: "2026-07-20", net: -100, vat: -23, type: "Kor", number: "KOR/OP/7/2026", party: alfa))
        for (offset, name) in ["Drukarnia Delta Sp. z o.o.", "Kawiarnia Epsilon", "Kurier Zeta S.A.", "Biuro Eta Sp. z o.o."].enumerated() {
            ledger += text(Line(
                subject: "Subject2", date: "2026-06-0\(offset + 1)", net: 40 + Double(offset), vat: 9.2, number: "DR/\(offset + 1)",
                party: supplier("810000001\(offset + 1)", name)
            ))
        }
        for month in [9, 10, 11, 12] {
            let date = "2025-\(String(format: "%02d", month))-10"
            ledger += text(Line(subject: "Subject2", date: date, net: 900, vat: 207, number: "FV/OP/\(month)/2025", party: alfa))
            ledger += text(Line(subject: "Subject1", date: date, net: 7000, vat: 1610, number: "FS/\(month)/2025", party: ("Nip", "5213456789", "Klient Jeden Sp. z o.o.")))
        }
        let dir = try folder(ledger: ledger, state: "{\"completeAt\":\"2026-12-15T09:00:00.000Z\",\"since\":2025}\n")
        return loadSummary(settings: settings(dir, period: .monthly, permille: 120), now: NOW, exclusionsURL: try exclusions([excluded]), salesProblem: nil)
    }

    /// 60 wide characters with a believable amount inside: the real one must stay visible next to it.
    private let fakeAmountNumber = String(repeating: "Ｗ", count: 21) + " · 12,00 PLN " + String(repeating: "Ｗ", count: 26)

    private func hostile() throws -> SummaryContent {
        let names = [
            "**Evil** [x](https://e.example)", "\u{202E}LTR override", String(repeating: "Bardzo Długa Nazwa ", count: 11),
            "Nazwa\nw dwóch\nliniach",
        ]
        var ledger = ""
        for (offset, name) in names.enumerated() {
            let party = ("Nip", "70100000\(String(format: "%02d", offset + 1))", name)
            ledger += text(Line(
                subject: "Subject2", date: "2026-03-0\(offset + 1)", net: offset == 0 ? 1_234_567.89 : 800, vat: offset == 0 ? 283_950.61 : 184,
                number: "FV/**\(offset)** [x](https://e.example)\u{202E}", party: party
            ))
        }
        ledger += text(Line(subject: "Subject2", date: "2026-03-15", net: 40, vat: 0, currency: "EUR", number: fakeAmountNumber, malformedHash: true, party: ("Nip", "7010000001", names[0])))
        ledger += text(Line(subject: "Subject2", date: "2026-03-16", net: 25, vat: 0, currency: "USD", number: "US/1", party: ("Nip", "7010000002", names[1])))
        let duplicated = text(Line(subject: "Subject1", date: "2026-03-20", net: 5000, vat: 1150, number: "FS/1", party: ("None", "", "")), number: "5265877635-20260320-000001123456-AB")
        ledger += duplicated + duplicated
        ledger += text(Line(subject: "Subject1", date: "2026-02-20", net: 3000, vat: 690, number: "FS/2", party: ("VatUe", "DE123456789", "**Kunde** GmbH")))
        let state = "{\"completeAt\":\"2026-12-15T09:00:00.000Z\",\"since\":2026,\"skipped\":[{\"subjectType\":\"Subject2\",\"ksefNumber\":\"5260250991-20260301-000009123456-AB\"}]}\n"
        let dir = try folder(ledger: ledger, state: state)
        return loadSummary(
            settings: settings(dir, period: .quarterly, permille: nil), now: NOW, exclusionsURL: nil,
            salesProblem: "Brak połączenia z KSeF: **timeout** [x](https://e.example)"
        )
    }

    private func pending() throws -> SummaryContent {
        loadSummary(settings: settings(try folder(ledger: nil, state: nil), period: .monthly, permille: 120), now: NOW, exclusionsURL: nil, salesProblem: nil)
    }

    private func pendingWithLedgerProblem() throws -> SummaryContent {
        loadSummary(
            settings: settings(try folder(ledger: nil, state: nil), period: .monthly, permille: 120), now: NOW, exclusionsURL: nil,
            salesProblem: nil, ledgerProblem: "KSeF odpowiedział 500 na POST /invoices/query/metadata: Wewnętrzny błąd serwera"
        )
    }

    private func unavailable() throws -> SummaryContent {
        let good = text(Line(subject: "Subject2", date: "2026-03-01", net: 1, vat: 0, number: "FV/1", party: supplier("5260250991", "Dostawca Alfa")))
        let dir = try folder(ledger: good + "{\"ksefNumber\":\n" + good, state: "{\"completeAt\":\"2026-12-15T09:00:00.000Z\",\"since\":2026}\n")
        return loadSummary(settings: settings(dir, period: .monthly, permille: 120), now: NOW, exclusionsURL: nil, salesProblem: nil)
    }

    // MARK: renders

    func testRenderRealistic() throws {
        let content = try realistic()
        XCTAssertEqual(content.years.map(\.year), [2026, 2025])
        let first = try XCTUnwrap(content.years.first)
        XCTAssertEqual(first.suppliers.first?.id, ALFA)
        XCTAssertEqual(first.suppliers.first?.invoices.filter(\.excluded).count, 1)
        XCTAssertEqual(first.captionNote, "* zawiera faktury pominięte w szacunku.")
        XCTAssertEqual(first.suppliers.last?.name, "Pozostali dostawcy")
        let rows = content.years.flatMap { $0.suppliers + $0.clients }.flatMap(\.invoices)
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(rows.filter { $0.url == nil }.map(\.text), [])
        try render(content, name: "summary-realistic")
    }

    func testRenderRealisticDark() throws {
        try render(try realistic(), name: "summary-realistic-dark", appearance: .darkAqua)
    }

    func testRenderHostile() throws {
        let content = try hostile()
        XCTAssertEqual(content.notices.count, 4)
        XCTAssertEqual(fakeAmountNumber.count, 60)
        let evil = try XCTUnwrap(content.years.first?.suppliers.first { $0.id == EVIL })
        XCTAssertTrue(evil.invoices.contains { $0.amount == "40,00 EUR" && $0.text.contains("12,00 PLN") })
        let unlinked = content.years.flatMap { $0.suppliers + $0.clients }.flatMap(\.invoices).filter { $0.url == nil }
        XCTAssertEqual(unlinked.map(\.amount), ["40,00 EUR"])  // the fake-amount row, expanded in the render
        try render(content, name: "summary-hostile", expanded: [EVIL])
    }

    func testRenderHostileDark() throws {
        try render(try hostile(), name: "summary-hostile-dark", expanded: [EVIL], appearance: .darkAqua)
    }

    func testRenderExclusionWriteError() throws {
        let notice = exclusionWriteNotice(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Nie można zapisać pliku estimate-exclusions.json: brak uprawnień"]))
        XCTAssertEqual(notice.tone, .error)
        try render(try realistic(), name: "summary-exclusion-error", exclusionNotice: notice)
    }

    func testRenderPending() throws {
        let content = try pending()
        XCTAssertEqual(content.years, [])
        try render(content, name: "summary-pending")
    }

    func testRenderLedgerProblem() throws {
        let content = try pendingWithLedgerProblem()
        XCTAssertEqual(content.notices.map(\.tone), [.warning, .warning])
        XCTAssertEqual(content.notices.last?.text, "Podsumowanie nie zostało zaktualizowane: KSeF odpowiedział 500 na POST /invoices/query/metadata: Wewnętrzny błąd serwera")
        try render(content, name: "summary-ledger-problem")
    }

    func testRenderUnavailable() throws {
        let content = try unavailable()
        XCTAssertEqual(content.notices.first?.tone, .error)
        try render(content, name: "summary-unavailable")
    }

    private func render(
        _ content: SummaryContent, name: String, expanded: Set<String> = [ALFA], appearance: NSAppearance.Name = .aqua,
        exclusionNotice: SummaryNotice? = nil
    ) throws {
        guard let directory = ProcessInfo.processInfo.environment["SETTINGS_RENDER_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SETTINGS_RENDER_DIR to render PNGs")
        }
        let body = SummaryBody(content: content, loadingText: nil, exclusionNotice: exclusionNotice, expanded: expanded, toggleExclusion: { _, _ in }, open: { _ in }, openInvoice: { _ in })
            .frame(width: 760)
            .background(Color(nsColor: .windowBackgroundColor))
        let view = NSHostingView(rootView: body)
        let size = view.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 300)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
