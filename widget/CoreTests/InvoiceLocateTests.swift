import CryptoKit
import XCTest
@testable import KsefCore

private let number = "1234567890-20261210-ABCDEF012345-01"
private let ownNip = "2234567890"
private let sellerNip = "1234567890"

private func F(_ label: String, _ value: String) -> InvoiceField { InvoiceField(label: label, value: value, monospaced: false) }

private final class ResultBox: @unchecked Sendable {
    var result: InvoiceOpenResult?
}

final class InvoiceLocateTests: XCTestCase {
    private var root: URL!
    private var dir: URL!

    override func setUpWithError() throws {
        root = try temporaryDirectory()
        let created = root.appendingPathComponent("a/data")
        try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
        dir = URL(fileURLWithPath: created.path)
    }

    private func settings(nip: String = ownNip) -> Settings {
        Settings(nip: nip, environment: .test, startDate: "2026-11-01", dataDir: dir.path, verified: true)
    }

    private func hash(_ data: Data) -> String { Data(SHA256.hash(data: data)).base64EncodedString() }

    private func monthFolder(_ top: String, _ ksefNumber: String = number, issueDate: String = "2026-12-10") -> URL {
        dir.appendingPathComponent(top).appendingPathComponent(String(issueDate.prefix(4)))
            .appendingPathComponent(String(issueDate.dropFirst(5).prefix(2)))
    }

    /// Writes `bytes` to the derived path (unless `write` is false) and one index line whose hash is of `hashOf ?? bytes`.
    @discardableResult
    private func purchase(
        _ bytes: Data, ksefNumber: String = number, issueDate: String = "2026-12-10", file: String? = nil, hashOf: Data? = nil,
        write: Bool = true
    ) throws -> String {
        let path = monthFolder("invoices", issueDate: issueDate).appendingPathComponent("\(ksefNumber).xml")
        if write {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: path)
        }
        let invoiceHash = hash(hashOf ?? bytes)
        let line = JSONValue.object([
            ("ksefNumber", .string(ksefNumber)), ("invoiceNumber", .string("FV/2026/12/0101")), ("issueDate", .string(issueDate)),
            ("sellerNip", .string(sellerNip)), ("sellerName", .string("Test Sp. z o.o.")), ("grossAmount", .number(123)),
            ("currency", .string("PLN")), ("permanentStorageDate", .string("2026-12-10T09:15:00.1234567+00:00")),
            ("invoiceHash", .string(invoiceHash)), ("file", .string(file ?? "invoices/2026/12/\(ksefNumber).xml")),
            ("savedAt", .string("2026-12-10T10:00:00.000Z")),
        ]).compact() + "\n"
        try append(Data(line.utf8), to: dir.appendingPathComponent("index.jsonl"))
        return invoiceHash
    }

    @discardableResult
    private func sale(_ bytes: Data, ksefNumber: String = number, issueDate: String = "2026-12-10") throws -> String {
        let path = monthFolder("sales", issueDate: issueDate).appendingPathComponent("\(ksefNumber).xml")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: path)
        let invoiceHash = hash(bytes)
        let line = JSONValue.object([
            ("ksefNumber", .string(ksefNumber)), ("invoiceNumber", .string("FV/2026/12/0101")), ("issueDate", .string(issueDate)),
            ("buyerType", .string("Nip")), ("buyerId", .string("5555555550")), ("buyerName", .string("Kupiec")),
            ("grossAmount", .number(123)), ("currency", .string("PLN")),
            ("permanentStorageDate", .string("2026-12-10T09:15:00.1234567+00:00")), ("invoiceHash", .string(invoiceHash)),
            ("file", .string("sales/2026/12/\(ksefNumber).xml")), ("savedAt", .string("2026-12-10T10:00:00.000Z")),
        ]).compact() + "\n"
        try append(Data(line.utf8), to: dir.appendingPathComponent(salesIndexName))
        return invoiceHash
    }

    private func open(_ ref: InvoiceRef, settings: Settings? = nil) -> InvoiceOpenResult {
        openInvoice(ref, settings: settings ?? self.settings())
    }

    private func purchaseRef(_ ksefNumber: String = number, knownViewUrl: URL? = nil) -> InvoiceRef {
        InvoiceRef(side: .purchase, ksefNumber: ksefNumber, knownViewUrl: knownViewUrl)
    }

    private func failure(_ result: InvoiceOpenResult, file: StaticString = #filePath, line: UInt = #line) throws -> InvoiceFailure {
        guard case .failure(let failure) = result else {
            XCTFail("expected a failure, got \(result)", file: file, line: line)
            throw XCTSkip("no failure")
        }
        return failure
    }

    private func document(_ result: InvoiceOpenResult, file: StaticString = #filePath, line: UInt = #line) throws -> InvoiceDocument {
        guard case .document(let document) = result else {
            XCTFail("expected a document, got \(result)", file: file, line: line)
            throw XCTSkip("no document")
        }
        return document
    }

    func testOpensAPurchaseFromTheDerivedPath() throws {
        let invoiceHash = try purchase(invoiceFixture("fa3-vat"))
        let d = try document(open(purchaseRef()))
        let url = invoiceViewUrl(.test, sellerNip: sellerNip, issueDate: "2026-12-10", invoiceHash: invoiceHash)
        XCTAssertEqual(d.ksefNumber, number)
        XCTAssertEqual(d.fileURL.path, dir.path + "/invoices/2026/12/\(number).xml")
        XCTAssertEqual(d.viewUrl, URL(string: url))
        XCTAssertEqual(d.head[0].fields[3], F("Link weryfikacyjny", url))
    }

    func testOpensASaleFromTheSalesFolder() throws {
        let invoiceHash = try sale(invoiceFixture("fa3-vat"))
        let d = try document(open(InvoiceRef(side: .sale, ksefNumber: number, knownViewUrl: nil), settings: settings(nip: sellerNip)))
        XCTAssertEqual(d.ksefNumber, number)
        XCTAssertEqual(d.fileURL.path, dir.path + "/sales/2026/12/\(number).xml")
        XCTAssertEqual(d.viewUrl, URL(string: invoiceViewUrl(.test, sellerNip: sellerNip, issueDate: "2026-12-10", invoiceHash: invoiceHash)))
    }

    func testRefusesUnsafeNumbersAndDates() throws {
        let badNumber = try failure(open(purchaseRef("../../x")))
        XCTAssertEqual(badNumber.kind, .number)
        XCTAssertEqual(badNumber.text, "Nieprawidłowy numer KSeF — nie można otworzyć faktury.")
        XCTAssertNil(badNumber.fileURL)

        let bytes = try invoiceFixture("fa3-vat")
        try purchase(bytes, issueDate: "2026/../..", write: false)
        let slashes = try failure(open(purchaseRef()))
        XCTAssertEqual(slashes.kind, .date)
        XCTAssertEqual(slashes.text, "Nieprawidłowa data faktury w indeksie — nie można otworzyć faktury.")
        XCTAssertNil(slashes.fileURL)

        try FileManager.default.removeItem(at: dir.appendingPathComponent("index.jsonl"))
        try purchase(bytes, issueDate: "2026-13-10", write: false)
        let month = try failure(open(purchaseRef()))
        XCTAssertEqual(month.kind, .date)
        XCTAssertNil(month.fileURL)
    }

    func testNeverReadsTheIndexFileField() throws {
        try purchase(invoiceFixture("fa3-vat"), file: "../../outside.xml")
        let eur = try invoiceFixture("fa3-eur")
        try eur.write(to: root.appendingPathComponent("outside.xml"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("invoices"), withIntermediateDirectories: true)
        try eur.write(to: dir.appendingPathComponent("invoices/outside.xml"))
        XCTAssertTrue(try document(open(purchaseRef())).title.contains("FV/2026/12/0101"))
    }

    func testRefusesASymlinkAtTheDerivedPath() throws {
        let bytes = try invoiceFixture("fa3-vat")
        try purchase(bytes, write: false)
        let elsewhere = dir.appendingPathComponent("elsewhere.xml")
        try bytes.write(to: elsewhere)
        let path = monthFolder("invoices").appendingPathComponent("\(number).xml")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: elsewhere)
        let result = try failure(open(purchaseRef()))
        XCTAssertEqual(result.kind, .notRegular)
        XCTAssertEqual(result.text, "Plik faktury nie jest zwykłym plikiem — podgląd wyłączony.")
        XCTAssertNil(result.fileURL)
    }

    func testAFifoAtTheDerivedPathIsRefusedWithoutBlocking() throws {
        try purchase(invoiceFixture("fa3-vat"), write: false)
        let path = monthFolder("invoices").appendingPathComponent("\(number).xml")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertEqual(mkfifo(path.path, 0o600), 0)
        let finished = expectation(description: "openInvoice returned")
        let box = ResultBox()
        let (ref, settings) = (purchaseRef(), settings())
        DispatchQueue.global().async {
            box.result = openInvoice(ref, settings: settings)
            finished.fulfill()
        }
        let outcome = XCTWaiter().wait(for: [finished], timeout: 5)
        if outcome != .completed {
            // A reader blocked in open(2) needs a writer to let the thread end.
            let writer = Darwin.open(path.path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
        }
        XCTAssertEqual(outcome, .completed, "openInvoice blocked on a FIFO")
        guard outcome == .completed, let result = box.result else { return }
        let refused = try failure(result)
        XCTAssertEqual(refused.kind, .notRegular)
        XCTAssertEqual(refused.text, "Plik faktury nie jest zwykłym plikiem — podgląd wyłączony.")
        XCTAssertNil(refused.fileURL)
    }

    func testTheNotConfiguredFailureHasNoFolderToOpen() {
        let known = URL(string: "https://qr-test.ksef.mf.gov.pl/invoice/x")
        let failure = InvoiceFailure.notConfigured(viewUrl: known)
        XCTAssertEqual(failure.kind, .folder)
        XCTAssertEqual(failure.text, menuStatusLine(.notConfigured))
        XCTAssertEqual(failure.viewUrl, known)
        XCTAssertNil(failure.fileURL)
        XCTAssertNil(failure.folderURL)
    }

    func testMissingFileNotInIndexAndPendingSale() throws {
        let invoiceHash = try purchase(invoiceFixture("fa3-vat"), write: false)
        let missing = try failure(open(purchaseRef()))
        XCTAssertEqual(missing.kind, .missing)
        XCTAssertEqual(missing.text, "Nie znaleziono pliku faktury. Mógł zostać przeniesiony lub usunięty.")
        XCTAssertEqual(missing.viewUrl, URL(string: invoiceViewUrl(.test, sellerNip: sellerNip, issueDate: "2026-12-10", invoiceHash: invoiceHash)))
        XCTAssertEqual(missing.folderURL, dir)

        let other = "1234567890-20261211-ABCDEF012345-01"
        let known = try XCTUnwrap(URL(string: "https://qr-test.ksef.mf.gov.pl/invoice/x"))
        let notInIndex = try failure(open(purchaseRef(other, knownViewUrl: known)))
        XCTAssertEqual(notInIndex.kind, .notInIndex)
        XCTAssertEqual(notInIndex.text, "Tej faktury nie ma w pliku index.jsonl.")
        XCTAssertEqual(notInIndex.viewUrl, known)
        let evil = try XCTUnwrap(URL(string: "https://evil.example/x"))
        XCTAssertNil(try failure(open(purchaseRef(other, knownViewUrl: evil))).viewUrl)

        let pending = try failure(open(InvoiceRef(side: .sale, ksefNumber: number, knownViewUrl: nil)))
        XCTAssertEqual(pending.kind, .salePending)
        XCTAssertEqual(pending.text, "Ta faktura sprzedaży nie została jeszcze pobrana — aplikacja pobiera je stopniowo, do 30 na godzinę.")
        XCTAssertEqual(pending.tone, .warning)
    }

    func testRefusesAFileOverFiveMebibytes() throws {
        let big = Data(count: 10_485_760)
        try purchase(big)
        let tooLarge = try failure(open(purchaseRef()))
        XCTAssertEqual(tooLarge.kind, .tooLarge)
        XCTAssertEqual(tooLarge.text, "Plik faktury jest za duży do podglądu (10,0 MB, limit 5 MB).")

        try FileManager.default.removeItem(at: dir.appendingPathComponent("index.jsonl"))
        try purchase(Data(count: 5_242_880), hashOf: invoiceFixture("fa3-vat"))
        XCTAssertEqual(try failure(open(purchaseRef())).kind, .hash)
    }

    func testAChangedByteFailsTheHashAndIsNeverParsed() throws {
        let original = try invoiceFixture("fa3-vat")
        try purchase(Data("<!DOCTYPE x>".utf8) + original, hashOf: original)
        let result = try failure(open(purchaseRef()))
        XCTAssertEqual(result.kind, .hash)
        XCTAssertEqual(result.text, "Plik faktury ma inny skrót SHA-256 niż zapisany przy pobraniu — podgląd wyłączony.")
    }

    func testAnUnsupportedRootFailsWithBothFallbacks() throws {
        try purchase(Data(#"<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"/>"#.utf8))
        let result = try failure(open(purchaseRef()))
        XCTAssertEqual(result.kind, .unsupported)
        XCTAssertEqual(result.text, "Podgląd nie obsługuje tego rodzaju dokumentu (" + iso("Invoice") + ").")
        XCTAssertNotNil(result.viewUrl)
        XCTAssertNotNil(result.fileURL)
    }

    func testAFolderOfAnotherNipFails() throws {
        try purchase(invoiceFixture("fa3-vat"))
        let other = settings(nip: "5555555550")
        try writeDataFolderMarker(dir, settings: other)
        let expected: String
        do {
            _ = try checkDataFolder(dir, settings: settings())
            return XCTFail("the folder check passed")
        } catch {
            expected = errorMessage(error)
        }
        let result = try failure(open(purchaseRef()))
        XCTAssertEqual(result.kind, .folder)
        XCTAssertEqual(result.text, expected)
    }

    func testAFolderFailureTextIsDisplaySafe() throws {
        try purchase(invoiceFixture("fa3-vat"))
        let hostile = "\u{202E}" + String(repeating: "x", count: 1000)
        let identity = try JSONSerialization.data(withJSONObject: ["nip": "5555555550", "environment": hostile, "formatVersion": 2])
        try identity.write(to: dir.appendingPathComponent("identity.json"))

        let result = try failure(open(purchaseRef()))

        XCTAssertEqual(result.kind, .folder)
        XCTAssertLessThanOrEqual(result.text.count, 300)
        XCTAssertTrue(result.text.hasSuffix("…"))
        XCTAssertFalse(result.text.contains("\u{202E}"))
        XCTAssertTrue(result.text.hasPrefix("Folder faktur zawiera dane innego podatnika lub środowiska (NIP 5555555550, xxx"))
    }

    func testInvoiceRefForViewUrl() throws {
        let invoiceHash = try purchase(invoiceFixture("fa3-vat"))
        let string = invoiceViewUrl(.test, sellerNip: sellerNip, issueDate: "2026-12-10", invoiceHash: invoiceHash)
        let url = try XCTUnwrap(URL(string: string))
        XCTAssertEqual(
            invoiceRef(forViewUrl: url, settings: settings()), InvoiceRef(side: .purchase, ksefNumber: number, knownViewUrl: url)
        )
        let prod = try XCTUnwrap(URL(string: string.replacingOccurrences(of: "qr-test.", with: "qr.")))
        XCTAssertNil(invoiceRef(forViewUrl: prod, settings: settings()))
        let changed = try XCTUnwrap(URL(string: String(string.dropLast()) + (string.last == "A" ? "B" : "A")))
        XCTAssertNil(invoiceRef(forViewUrl: changed, settings: settings()))
        let http = try XCTUnwrap(URL(string: string.replacingOccurrences(of: "https:", with: "http:")))
        XCTAssertNil(invoiceRef(forViewUrl: http, settings: settings()))
    }

    func testInvoiceRefsFromUserInfoKeepOnlyValidNumbers() {
        let n1 = "1234567890-20261210-ABCDEF012345-01", n2 = "1234567890-20261210-ABCDEF012345-02"
        func ref(_ number: String) -> InvoiceRef { InvoiceRef(side: .purchase, ksefNumber: number, knownViewUrl: nil) }
        XCTAssertEqual(invoiceRefs(fromUserInfo: ["ksefNumbers": [n1, "../x", 5, n2, n1 + "\n", " " + n2]]), [ref(n1), ref(n2)])
        XCTAssertEqual(invoiceRefs(fromUserInfo: [:]), [])
        XCTAssertEqual(invoiceRefs(fromUserInfo: ["ksefNumbers": "N1"]), [])
        XCTAssertEqual(invoiceRefs(fromUserInfo: ["other": [n1]]), [])
        let many = (10...69).map { "1234567890-20261210-ABCDEF0123\($0)-01" }
        XCTAssertEqual(many.count, 60)
        XCTAssertEqual(invoiceRefs(fromUserInfo: ["ksefNumbers": many]).map(\.ksefNumber), Array(many.prefix(50)))
    }

    func testInvoiceRefsFromUserInfoCollapseDuplicatesKeepingTheFirstOccurrence() {
        let n1 = "1234567890-20261210-ABCDEF012345-01", n2 = "1234567890-20261210-ABCDEF012345-02", n3 = "1234567890-20261210-ABCDEF012345-03"
        XCTAssertEqual(
            invoiceRefs(fromUserInfo: ["ksefNumbers": [n2, n1, n2, "x", n1, n3, n2]]).map(\.ksefNumber), [n2, n1, n3]
        )
        let distinct = (10...69).map { "1234567890-20261210-ABCDEF0123\($0)-01" }
        let doubled = distinct.flatMap { [$0, $0] }
        XCTAssertEqual(invoiceRefs(fromUserInfo: ["ksefNumbers": doubled]).map(\.ksefNumber), Array(distinct.prefix(50)))
    }

    func testInvoiceRefsFromUserInfoStopAfterTheFirstFiftyDistinctNumbers() {
        let valid = (10...69).map { "1234567890-20261210-ABCDEF0123\($0)-01" }
        let huge = valid + Array(repeating: "not a number", count: 2_000_000)
        let start = ContinuousClock.now
        let refs = invoiceRefs(fromUserInfo: ["ksefNumbers": huge])
        XCTAssertEqual(refs.map(\.ksefNumber), Array(valid.prefix(50)))
        XCTAssertLessThan(start.duration(to: .now), .seconds(0.5))
    }
}
