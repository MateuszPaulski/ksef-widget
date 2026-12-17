import Foundation

private let identityFileName = "identity.json"

let currentFormatVersion = 2

private struct FolderIdentity: Decodable {
    let nip: String
    let environment: String
    let formatVersion: Int?
}

private func identityURL(_ dataDir: URL) -> URL { dataDir.appendingPathComponent(identityFileName) }

/// The checkpoint and the index carry no identity, so a folder reused for another NIP or environment would resume
/// from the wrong checkpoint without a word. Returns the folder's format version (a marker without one means 1), or nil
/// when there is no marker; a folder without one passes.
func checkDataFolder(_ dataDir: URL, settings: Settings) throws -> Int? {
    guard let data = try readIfExists(identityURL(dataDir)) else { return nil }
    guard let identity = try? JSONDecoder().decode(FolderIdentity.self, from: data) else {
        throw KsefError("Uszkodzony plik \(identityFileName)")
    }
    let version = identity.formatVersion ?? 1
    guard version <= currentFormatVersion else {
        throw KsefError("Folder faktur zapisała nowsza wersja aplikacji (format \(version)) — zaktualizuj aplikację.")
    }
    guard identity.nip == settings.nip, identity.environment == settings.environment.rawValue else {
        throw KsefError(
            "Folder faktur zawiera dane innego podatnika lub środowiska (NIP \(identity.nip), \(identity.environment)). "
                + "Wybierz inny folder w Ustawieniach."
        )
    }
    return version
}

func writeDataFolderMarker(_ dataDir: URL, settings: Settings) throws {
    let json = JSONValue.object([
        ("nip", .string(settings.nip)), ("environment", .string(settings.environment.rawValue)),
        ("formatVersion", .number(Double(currentFormatVersion))),
    ]).compact() + "\n"
    try writeAtomic(Data(json.utf8), to: identityURL(dataDir))
}

/// Claims the folder for the settings' NIP and environment, or throws when it belongs to another.
public func adoptDataFolder(_ settings: Settings) throws {
    let dataDir = URL(fileURLWithPath: settings.dataDir)
    if try checkDataFolder(dataDir, settings: settings) == nil { try writeDataFolderMarker(dataDir, settings: settings) }
}

/// Renames the ledger files to `ledger-v1.jsonl` and `ledger-state-v1.json` (`-2`, `-3` … while either name is taken), starts
/// a new ledger at `since` before any query, then marks the folder version 2. True when it renamed anything (ADR-0018).
/// A version 1 folder with a moved-aside backup but no ledger files is an upgrade that stopped before its new state: it gets `since` too.
func upgradeLedgerFolder(_ dataDir: URL, settings: Settings, since: Int, log: @Sendable (String) -> Void) throws -> Bool {
    let fileManager = FileManager.default
    func url(_ name: String, _ suffix: String, _ ext: String) -> URL { dataDir.appendingPathComponent("\(name)\(suffix).\(ext)") }
    let files = [("ledger", "jsonl"), ("ledger-state", "json")]
    let present = files.filter { fileManager.fileExists(atPath: url($0.0, "", $0.1).path) }
    let interrupted = present.isEmpty && hasMovedAsideLedger(dataDir)
    if interrupted {
        try Ledger.open(dataDir: dataDir).setSince(since)
        log("ledger upgrade was interrupted; rebuilding from \(since)")
    }
    if !present.isEmpty {
        var suffix = ""
        var attempt = 1
        while files.contains(where: { fileManager.fileExists(atPath: url("\($0.0)-v1", suffix, $0.1).path) }) {
            attempt += 1
            suffix = "-\(attempt)"
        }
        for (name, ext) in present { try fileManager.moveItem(at: url(name, "", ext), to: url("\(name)-v1", suffix, ext)) }
        try Ledger.open(dataDir: dataDir).setSince(since)
        log("ledger moved aside as ledger-v1\(suffix); rebuilding from \(since)")
    }
    try writeDataFolderMarker(dataDir, settings: settings)
    return !present.isEmpty
}

private func hasMovedAsideLedger(_ dataDir: URL) -> Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dataDir.path)) ?? []
    return names.contains { ($0.hasPrefix("ledger-v1") && $0.hasSuffix(".jsonl")) || ($0.hasPrefix("ledger-state-v1") && $0.hasSuffix(".json")) }
}
