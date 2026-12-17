import Foundation

/// How many complete lines of `index.jsonl` (duplicates included) have been announced for `dataDir` (ADR-0014).
struct AnnounceMark: Equatable, Decodable {
    let dataDir: String
    let indexLines: Int
}

/// Nil when the file is missing, unreadable or holds a negative count; unknown keys are ignored.
func readAnnounceMark(_ url: URL) -> AnnounceMark? {
    guard let data = try? Data(contentsOf: url), let mark = try? JSONDecoder().decode(AnnounceMark.self, from: data),
          mark.indexLines >= 0
    else { return nil }
    return mark
}

func writeAnnounceMark(_ mark: AnnounceMark, to url: URL) throws {
    let json = JSONValue.object([
        ("dataDir", .string(mark.dataDir)), ("indexLines", .number(Double(mark.indexLines))),
    ]).compact() + "\n"
    try writePrivately(Data(json.utf8), to: url)
}

/// The entries first written at or after the mark; nil when the mark is a baseline. A mark that is missing, for another
/// folder or beyond the index is a baseline: nothing older is announced, so installing this version or switching folders
/// does not flood the owner. `entryLines` and `lineCount` are the store's raw line positions, so duplicate lines shift nothing.
func unannouncedEntries(
    _ entries: [IndexEntry], entryLines: [Int], lineCount: Int, mark: AnnounceMark?, dataDir: URL, log: @Sendable (String) -> Void
) -> [IndexEntry]? {
    guard let mark, mark.dataDir == dataDir.path, mark.indexLines <= lineCount else {
        log("announce mark reset to \(lineCount)")
        return nil
    }
    return zip(entries, entryLines).filter { $0.1 >= mark.indexLines }.map(\.0)
}

extension InvoiceMetadata {
    init(_ entry: IndexEntry) {
        self.init(
            ksefNumber: entry.ksefNumber, invoiceNumber: entry.invoiceNumber, issueDate: entry.issueDate,
            permanentStorageDate: entry.permanentStorageDate, seller: Seller(nip: entry.sellerNip, name: entry.sellerName),
            grossAmount: entry.grossAmount, currency: entry.currency, invoiceHash: entry.invoiceHash,
            netAmount: nil, vatAmount: nil, invoiceType: nil
        )
    }
}
