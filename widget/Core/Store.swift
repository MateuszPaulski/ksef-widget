import Foundation

/// Decoded by hand: a missing `sellerName` key is an error, only an explicit null is allowed.
struct IndexEntry: Decodable, Equatable, Sendable {
    let ksefNumber: String
    let invoiceNumber: String
    let issueDate: String
    let sellerNip: String
    let sellerName: String?
    let grossAmount: Double
    let currency: String
    let permanentStorageDate: String
    let invoiceHash: String
    let file: String
    let savedAt: String
}

extension IndexEntry {
    private enum Keys: String, CodingKey {
        case ksefNumber, invoiceNumber, issueDate, sellerNip, sellerName, grossAmount
        case currency, permanentStorageDate, invoiceHash, file, savedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        self.init(
            ksefNumber: try container.decode(String.self, forKey: .ksefNumber),
            invoiceNumber: try container.decode(String.self, forKey: .invoiceNumber),
            issueDate: try container.decode(String.self, forKey: .issueDate),
            sellerNip: try container.decode(String.self, forKey: .sellerNip),
            sellerName: try container.decode(String?.self, forKey: .sellerName),
            grossAmount: try container.decode(Double.self, forKey: .grossAmount),
            currency: try container.decode(String.self, forKey: .currency),
            permanentStorageDate: try container.decode(String.self, forKey: .permanentStorageDate),
            invoiceHash: try container.decode(String.self, forKey: .invoiceHash),
            file: try container.decode(String.self, forKey: .file),
            savedAt: try container.decode(String.self, forKey: .savedAt)
        )
    }

    fileprivate var jsonLine: String {
        JSONValue.object([
            ("ksefNumber", .string(ksefNumber)),
            ("invoiceNumber", .string(invoiceNumber)),
            ("issueDate", .string(issueDate)),
            ("sellerNip", .string(sellerNip)),
            ("sellerName", sellerName.map(JSONValue.string) ?? .null),
            ("grossAmount", .number(grossAmount)),
            ("currency", .string(currency)),
            ("permanentStorageDate", .string(permanentStorageDate)),
            ("invoiceHash", .string(invoiceHash)),
            ("file", .string(file)),
            ("savedAt", .string(savedAt)),
        ]).compact() + "\n"
    }
}

private struct State: Decodable {
    let checkpoint: String
}

let newline = UInt8(ascii: "\n")
let salesIndexName = "sales-index.jsonl"

func readIfExists(_ url: URL) throws -> Data? {
    do {
        return try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return nil
    }
}

func writeAtomic(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
}

func append(_ data: Data, to url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else {
        try data.write(to: url)
        return
    }
    let handle = try FileHandle(forUpdating: url)
    defer { try? handle.close() }
    let end = try handle.seekToEnd()
    // A last line that decodes but lacks its newline is kept as valid; the new line must not join it.
    if end > 0 {
        try handle.seek(toOffset: end - 1)
        if try handle.read(upToCount: 1) != Data([newline]) { try handle.write(contentsOf: Data([newline])) }
    }
    try handle.write(contentsOf: data)
}

/// `positions[i]` is where `items[i]` first occurs among the file's complete non-empty lines; `rawLineCount` counts all of them.
struct JsonLines<T> {
    let items: [T]
    let positions: [Int]
    let rawLineCount: Int
    let duplicates: Int
    let tornLineDropped: Bool
}

/// Splits on the newline byte only: Character-based line splitting also breaks at an unescaped U+2028 inside a JSON string.
/// A final line without "\n" that does not decode is dropped (and, when `truncate`, cut from the file); any other
/// undecodable line throws. Keeps the first item per key. Nil when the file does not exist.
func readJsonLines<T: Decodable>(_ url: URL, name: String, key: (T) -> String, truncate: Bool) throws -> JsonLines<T>? {
    guard let data = try readIfExists(url) else { return nil }
    let decoder = JSONDecoder()
    let lines = data.split(separator: newline, omittingEmptySubsequences: false)
    var items: [T] = []
    var positions: [Int] = []
    var seen = Set<String>()
    var rawLineCount = 0
    var duplicates = 0
    var tornLineDropped = false
    for (offset, line) in lines.enumerated() where !line.isEmpty {
        guard let item = try? decoder.decode(T.self, from: Data(line)) else {
            guard offset == lines.count - 1, data.last != newline else { throw KsefError("Uszkodzony plik \(name), linia \(offset + 1)") }
            tornLineDropped = true
            break
        }
        if seen.insert(key(item)).inserted {
            items.append(item)
            positions.append(rawLineCount)
        } else {
            duplicates += 1
        }
        rawLineCount += 1
    }
    if tornLineDropped, truncate {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(data.lastIndex(of: newline).map { $0 + 1 } ?? 0))
    }
    return JsonLines(
        items: items, positions: positions, rawLineCount: rawLineCount, duplicates: duplicates, tornLineDropped: tornLineDropped
    )
}

func readIndexLines(dataDir: URL, truncate: Bool) throws -> JsonLines<IndexEntry>? {
    try readJsonLines(dataDir.appendingPathComponent("index.jsonl"), name: "index.jsonl", key: \.ksefNumber, truncate: truncate)
}

func readIndex(dataDir: URL, truncate: Bool = true) throws -> [IndexEntry] {
    try readIndexLines(dataDir: dataDir, truncate: truncate)?.items ?? []
}

func tornLineNote(_ file: String) -> String { "Usunięto uszkodzoną ostatnią linię pliku \(file)." }

func appendReport(dataDir: URL, day: String, section: String) throws {
    let directory = dataDir.appendingPathComponent("reports")
    let url = directory.appendingPathComponent("\(day).md")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    do {
        // Fails if the file exists, so the header is written only for a new file.
        try Data("# Faktury z KSeF — \(day)\n\n\(section)\n".utf8).write(to: url, options: .withoutOverwriting)
    } catch let error as CocoaError where error.code == .fileWriteFileExists {
        try append(Data("\(section)\n".utf8), to: url)
    }
}

/// Used by one run at a time. Holds both indexes: `index.jsonl` (purchases) and `sales-index.jsonl`, whose
/// save times together make the rolling-hour download count.
final class Store {
    private let dataDir: URL
    private let now: @Sendable () -> Date
    private var saved: Set<String>
    private var savedAtMillis: [Int64]
    private(set) var checkpoint: String?
    private(set) var entries: [IndexEntry]
    /// Per entry, the position of its first line in `index.jsonl`; the announce mark counts those lines, duplicates included.
    private(set) var entryLines: [Int]
    private(set) var indexLineCount: Int
    let duplicates: Int
    let tornLineDropped: Bool
    private var salesSaved: Set<String>
    /// Why `sales-index.jsonl` could not be read; the sales step then stops and purchases are not affected.
    let salesIndexProblem: String?
    let salesTornLineDropped: Bool

    private init(
        dataDir: URL, now: @escaping @Sendable () -> Date, checkpoint: String?, index: JsonLines<IndexEntry>?,
        salesIndex: JsonLines<SalesIndexEntry>?, salesIndexProblem: String?
    ) {
        self.dataDir = dataDir
        self.now = now
        self.checkpoint = checkpoint
        entries = index?.items ?? []
        entryLines = index?.positions ?? []
        indexLineCount = index?.rawLineCount ?? 0
        duplicates = index?.duplicates ?? 0
        tornLineDropped = index?.tornLineDropped ?? false
        saved = Set(entries.map(\.ksefNumber))
        salesSaved = Set((salesIndex?.items ?? []).map(\.ksefNumber))
        self.salesIndexProblem = salesIndexProblem
        salesTornLineDropped = salesIndex?.tornLineDropped ?? false
        savedAtMillis = entries.compactMap { KsefTime.millis($0.savedAt) } + (salesIndex?.items ?? []).compactMap { KsefTime.millis($0.savedAt) }
    }

    /// `truncate` false never writes: a dropped torn last line stays in the file.
    static func open(
        dataDir: URL, now: @escaping @Sendable () -> Date, truncate: Bool = true, log: @Sendable (String) -> Void = { _ in }
    ) throws -> Store {
        var checkpoint: String?
        if let state = try readIfExists(dataDir.appendingPathComponent("state.json")) {
            guard let decoded = try? JSONDecoder().decode(State.self, from: state) else {
                throw KsefError("Uszkodzony plik state.json")
            }
            checkpoint = decoded.checkpoint
        }
        let index = try readIndexLines(dataDir: dataDir, truncate: truncate)
        if index?.tornLineDropped == true { log("dropped a torn last line of index.jsonl") }
        if let duplicates = index?.duplicates, duplicates > 0 { log("\(duplicates) duplicate lines in index.jsonl") }
        var salesIndex: JsonLines<SalesIndexEntry>?
        var salesIndexProblem: String?
        do {
            salesIndex = try readJsonLines(
                dataDir.appendingPathComponent(salesIndexName), name: salesIndexName, key: \.ksefNumber, truncate: truncate
            )
        } catch {
            salesIndexProblem = errorMessage(error)
        }
        if salesIndex?.tornLineDropped == true { log("dropped a torn last line of \(salesIndexName)") }
        if let duplicates = salesIndex?.duplicates, duplicates > 0 { log("\(duplicates) duplicate lines in \(salesIndexName)") }
        return Store(
            dataDir: dataDir, now: now, checkpoint: checkpoint, index: index, salesIndex: salesIndex, salesIndexProblem: salesIndexProblem
        )
    }

    func has(_ ksefNumber: String) -> Bool { saved.contains(ksefNumber) }

    func hasSale(_ ksefNumber: String) -> Bool { salesSaved.contains(ksefNumber) }

    var lastSavedAtMillis: Int64? { savedAtMillis.max() }

    /// Only saves after `instant` and not after now: a timestamp from the future is no download of the last hour.
    func savedSince(_ instant: Date) -> Int {
        let (threshold, upper) = (KsefTime.millis(instant), KsefTime.millis(now()))
        return savedAtMillis.filter { $0 > threshold && $0 <= upper }.count
    }

    func saveInvoice(_ invoice: InvoiceMetadata, xml: Data) throws {
        let dateParts = invoice.issueDate.split(separator: "-")
        guard dateParts.count >= 2 else { throw KsefError("Nieprawidłowa data wystawienia faktury") }
        let file = "invoices/\(dateParts[0])/\(dateParts[1])/\(invoice.ksefNumber).xml"
        try writeAtomic(xml, to: dataDir.appendingPathComponent(file))
        let savedAt = now()
        let entry = IndexEntry(
            ksefNumber: invoice.ksefNumber, invoiceNumber: invoice.invoiceNumber, issueDate: invoice.issueDate,
            sellerNip: invoice.seller.nip, sellerName: invoice.seller.name, grossAmount: invoice.grossAmount,
            currency: invoice.currency, permanentStorageDate: invoice.permanentStorageDate, invoiceHash: invoice.invoiceHash,
            file: file, savedAt: KsefTime.iso(savedAt)
        )
        try append(Data(entry.jsonLine.utf8), to: dataDir.appendingPathComponent("index.jsonl"))
        saved.insert(invoice.ksefNumber)
        savedAtMillis.append(KsefTime.millis(savedAt))
        entries.append(entry)
        entryLines.append(indexLineCount)
        indexLineCount += 1
    }

    /// The caller has checked the KSeF number and the issue date against their patterns: they become the path.
    func saveSale(_ invoice: LedgerEntry, xml: Data) throws {
        let dateParts = invoice.issueDate.split(separator: "-")
        guard dateParts.count >= 2 else { throw KsefError("Nieprawidłowa data wystawienia faktury") }
        let file = "sales/\(dateParts[0])/\(dateParts[1])/\(invoice.ksefNumber).xml"
        try writeAtomic(xml, to: dataDir.appendingPathComponent(file))
        let savedAt = now()
        let entry = SalesIndexEntry(
            ksefNumber: invoice.ksefNumber, invoiceNumber: invoice.invoiceNumber ?? "", issueDate: invoice.issueDate,
            buyerType: invoice.counterpartyType ?? "None", buyerId: invoice.counterpartyId, buyerName: invoice.counterpartyName,
            grossAmount: invoice.grossAmount, currency: invoice.currency, permanentStorageDate: invoice.permanentStorageDate ?? "",
            invoiceHash: invoice.invoiceHash ?? "", file: file, savedAt: KsefTime.iso(savedAt)
        )
        try append(Data(entry.jsonLine.utf8), to: dataDir.appendingPathComponent(salesIndexName))
        salesSaved.insert(invoice.ksefNumber)
        savedAtMillis.append(KsefTime.millis(savedAt))
    }

    func writeCheckpoint(_ value: String) throws {
        let json = JSONValue.object([("checkpoint", .string(value))]).compact() + "\n"
        try writeAtomic(Data(json.utf8), to: dataDir.appendingPathComponent("state.json"))
        checkpoint = value
    }
}
