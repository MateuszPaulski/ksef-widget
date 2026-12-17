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

/// Version 1 is written without `formatVersion`, as the installed build did.
func writeDataFolderMarker(_ dataDir: URL, settings: Settings, formatVersion: Int = currentFormatVersion) throws {
    var fields: [(String, JSONValue)] = [("nip", .string(settings.nip)), ("environment", .string(settings.environment.rawValue))]
    if formatVersion > 1 { fields.append(("formatVersion", .number(Double(formatVersion)))) }
    try writeAtomic(Data((JSONValue.object(fields).compact() + "\n").utf8), to: identityURL(dataDir))
}

/// Marks a folder that has none. Ledger files without a marker were written by a version 1 build, so the marker says 1
/// and the run rebuilds the ledger; stamping them 2 would keep their old lines for good. Returns the version written.
func stampFolderWithoutMarker(_ dataDir: URL, settings: Settings) throws -> Int {
    let version = hasLedgerFiles(dataDir) ? 1 : currentFormatVersion
    try writeDataFolderMarker(dataDir, settings: settings, formatVersion: version)
    return version
}

/// Claims the folder for the settings' NIP and environment, or throws when it belongs to another.
public func adoptDataFolder(_ settings: Settings) throws {
    let dataDir = URL(fileURLWithPath: settings.dataDir)
    if try checkDataFolder(dataDir, settings: settings) == nil { _ = try stampFolderWithoutMarker(dataDir, settings: settings) }
}

/// The one rule (ADR-0018): a folder's ledger is moved aside and rebuilt from the previous year when it was written by
/// a version 1 build, or, in a version 2 folder, when `ledger-state.json` has no `since` (an older build wrote to it).
func ledgerNeedsRebuild(_ dataDir: URL, formatVersion: Int?) -> Bool {
    switch formatVersion {
    case 1: true
    case 2: ledgerStateLacksSince(dataDir)
    default: false
    }
}

private func hasLedgerFiles(_ dataDir: URL) -> Bool {
    ["ledger.jsonl", "ledger-state.json"].contains { FileManager.default.fileExists(atPath: dataDir.appendingPathComponent($0).path) }
}

/// Renames the ledger files to `ledger-v1.jsonl` and `ledger-state-v1.json` (`-2`, `-3` … while a name it needs is taken), starts
/// a new ledger at `since` before any query, then marks the folder version 2. True when it renamed anything (ADR-0018).
/// A version 1 marker is written before the first rename: a version 2 folder rebuilt because its state lost `since` would, after
/// a stop, have no state to show that, and only a version 1 folder is rebuilt without one. The state moves first: a crash
/// between the two renames leaves a ledger without a state, which reads as "w przygotowaniu", and the next run moves the
/// ledger to the backup name that matches the state.
/// A version 1 folder with a moved-aside backup but no ledger files is an upgrade that stopped before its new state: it gets `since` too.
func upgradeLedgerFolder(_ dataDir: URL, settings: Settings, since: Int, log: @Sendable (String) -> Void) throws -> Bool {
    let fileManager = FileManager.default
    func url(_ name: String, _ suffix: String, _ ext: String) -> URL { dataDir.appendingPathComponent("\(name)\(suffix).\(ext)") }
    let files = [("ledger-state", "json"), ("ledger", "jsonl")]
    let present = files.filter { fileManager.fileExists(atPath: url($0.0, "", $0.1).path) }
    if !present.isEmpty {
        try writeDataFolderMarker(dataDir, settings: settings, formatVersion: 1)
        var suffix = ""
        var attempt = 1
        while present.contains(where: { fileManager.fileExists(atPath: url("\($0.0)-v1", suffix, $0.1).path) }) {
            attempt += 1
            suffix = "-\(attempt)"
        }
        for (name, ext) in present { try fileManager.moveItem(at: url(name, "", ext), to: url("\(name)-v1", suffix, ext)) }
        try Ledger.open(dataDir: dataDir).setSince(since)
        log("ledger moved aside as ledger-v1\(suffix); rebuilding from \(since)")
    } else if hasMovedAsideLedger(dataDir) {
        try Ledger.open(dataDir: dataDir).setSince(since)
        log("ledger upgrade was interrupted; rebuilding from \(since)")
    }
    try writeDataFolderMarker(dataDir, settings: settings)
    return !present.isEmpty
}

private func hasMovedAsideLedger(_ dataDir: URL) -> Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dataDir.path)) ?? []
    return names.contains { ($0.hasPrefix("ledger-v1") && $0.hasSuffix(".jsonl")) || ($0.hasPrefix("ledger-state-v1") && $0.hasSuffix(".json")) }
}
