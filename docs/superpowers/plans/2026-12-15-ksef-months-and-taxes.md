# KSeF Month Breakdown, Tax Estimates and Sales XML Implementation Plan (PR B, F2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:**
- A **Podsumowanie** window shows a month table, the largest suppliers and clients (grouped by identifier, each expandable into its invoices with KSeF links), and the VAT and ryczałt estimates for the current and the previous period.
- The owner can exclude single purchase invoices from the estimates.
- The app stores the XML of sales invoices too, never announced, without ever crowding out purchase downloads.
- To feed this, the ledger moves to v2 lines (counterparty, hash, number, storage date) through a one-time rebuild from the previous year, guarded by a folder `formatVersion`, with dedupe on read and a tolerated torn last line.

**Architecture:**
- **Ledger and files (`KsefCore`, test-first).** The v2 line and buyer decoding come first, then the read-side hardening (P5, P13), then `formatVersion` with the upgrade rebuild (P12, using PR 0's rebuild start), then the two settings (ADR-0015 pattern).
- **Summary.** On-demand summary content with typed grosze totals and estimates, honouring a private exclusion list.
- **Sales.** A last, budget-limited sales XML step in `run()`.
- **Shell and window.** The app gains observable state, one window presenter, a main menu with Close and `App/Views/` (P8). The Podsumowanie window is a thin view over display-ready content, loaded off the main thread and cached until a run finishes (K3).
- **Close.** The TEST E2E confirms the counterparties and the sales XML; docs and one app build follow.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen, XCTest, Foundation, CryptoKit, AppKit, SwiftUI, Observation; macOS 14.0 on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md`. Read sections 1–6, 7.12–7.15, 8, 10 and 11 first. ADR-0018 (ledger v2) and ADR-0019 (sales XML), this PR. ADR-0015 (schema rules), ADR-0016 (rebuild start), ADR-0013 (ledger; never edited).

**Prerequisite:** PR 0 and PR A are merged into this branch's base (`announce` mark, `StopSignal`, `syncLedger(floorYear:)`, `updateLedger(rebuildFrom:)`, `displayText`, `Health`, `MenuModel`, `KsefAppTests` compiling `App/` and `Shared`).

## Global Constraints

**Safety — the owner's app is installed, configured and running with real credentials and real invoice data (orchestrator's hard rules, also in `AGENTS.md`):**
- **Never read, list or touch:**
  - `~/Applications/KSeF.app`, `~/Applications/KSeF-previous.zip`;
  - `~/Library/Application Support/local.ksef-daily-fetch.KsefWidget/`;
  - `~/Library/Application Support/ksef-daily-fetch/`;
  - the owner's invoice folder (default `~/Documents/KSeF`);
  - `~/.config/ksef-daily-fetch/`;
  - the Keychain (never `security`, never `KeychainSecretStore`, never `KSEF_KEYCHAIN_TEST`);
  - `config.json` in the main checkout.

  Work only in the worktree and on the branch the orchestrator gives you for PR B.
- **Never launch, quit, kill or signal the app.** Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity. Never show a real notification.
- **Building.** Test bundles freely. **Build the app exactly once**, in Task 10 Step 4. Never build `-scheme KsefWidget` or `-scheme SnapshotProbe` elsewhere.
- **Network.**
  - Only `https://api-test.ksef.mf.gov.pl/v2`, only from `KsefE2ETests`, with self-signed certificates and random NIPs. Never between 16:00 and 18:00 Europe/Warsaw (check `TZ=Europe/Warsaw date`). Never DEMO or PROD.
  - Each E2E test runs at most twice an hour.
  - `FetchE2ETests` is not run between 27 and 31 December.
- **After Task 10's build:** the filtered `pluginkit … | grep -c "/widget/build/"` prints `0`, after the `/Contents/PlugIns/` sanity check.

**Repository and git:**
- Never push or touch `main`. One `git` command per shell call. Commit with `git commit -F <file outside the worktree>`, with the harness's attribution lines.
- Public repository: nothing personal. Run `git grep -n <your login name>` → nothing before each commit.
- Do not edit specs, other plans, `docs/adr/*` or the existing frozen fixtures (`widget/CoreTests/Fixtures/`, including PR 0's `shapes-2026-12.json`).

**Coding guidelines (every task):**
1. Think first.
2. Simplicity.
3. Surgical changes.
4. Every task ends in a verifiable check.
5. Comments only for what the code cannot show.

**Schema rules (ADR-0015).**
- New fields are optional or defaulted (`decodeIfPresent`); readers ignore unknown keys; writers start from the previous value.
- Every new file gets a load test of its exact shape, an unknown-key test and a round-trip test.
- PR 0's `shapes-2026-12.json` (v1 ledger line and state, settings, identity) must keep loading.

**Swift and build:**
- `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto`.
- Regenerate after adding files: `xcodegen generate --spec widget/project.yml --project widget`.
- `CORE_TESTS`, `WIDGET_TESTS`, `APP_TESTS`, `E2E_BUILD` and `GREEN` are as in the PR 0 plan. App renders use `TEST_RUNNER_SETTINGS_RENDER_DIR`.
- **Counts at the start** (after PR A, per its plan): `KsefCoreTests` 315, `KsefWidgetTests` 67, `KsefAppTests` 10, `KsefE2ETests` 4. If they differ, start from the actual numbers and apply the deltas.

**Money and text:**
- Sums are `Int64` grosze (`grosze(_:)`); formatting is `formatAmount`.
- Negative expectations in tests are written `formatAmount(-x, "PLN")`, never as a literal.
- Amounts ≥ 10 000 are grouped with U+00A0.
- Every name goes through `displayText`, then `Text(verbatim:)`. Every link goes through `KsefLink.isAllowed`.

**Copy:** Polish, exactly as pinned in spec 7.12–7.14 and repeated in the tasks.

## Review Focus

1. **The owner's v1 ledger is never misread.** The upgrade renames it, rebuilds without duplicates, and a rollback still reads the result. Tests: Task 3 (`testTheUpgradeRenamesAndRebuildsFromThePreviousYear`, `testARollbackBuildReadsTheV2Ledger`).
2. **Sales downloads never crowd out purchases.** The ceiling of 30 holds across runs (the rolling hour counts both indexes); the sales step never runs before the purchase announcement or after a partial purchase download. Tests: Task 7.
3. **Exclusions touch only the estimates.** Never the index, the notifications, the year line or the month table. They survive a rebuild. Tests: Task 6 (`testExclusionsChangeOnlyTheEstimate`, `testExclusionsSurviveARebuild`).
4. **A torn last line is truncated with a visible note, while a bad middle line still stops.** Tests: Task 2.
5. **January: the previous period lies in the previous year,** and is covered after the rebuild (`since` = previous year). Tests: Task 5 (`testPreviousPeriodBeforeCoverage`), Task 3.

---

## File structure

```
widget/
  Core/
    KsefClient.swift            # T1: Buyer (lenient)
    Ledger.swift                # T1: v2 line; T2: dedupe, torn line; T3: since, upgrade rebuild
    Store.swift                 # T2: index dedupe, torn line; T7: savedSince counts sales too
    FolderIdentity.swift        # T3: formatVersion
    Run.swift                   # T2: torn-line report note; T3: upgrade; T7: sales step
    YearSummary.swift Totals.swift   # T5: Totals (NEW file) used by the year line and the window
    Settings.swift SettingsSave.swift   # T4
    Summary.swift               # T5 NEW: loadSummary, months, parties, notices; T6: estimates
    Exclusions.swift            # T6 NEW
    SalesSync.swift             # T7 NEW: sales-index, sales XML step
    AppPaths.swift              # T6: estimateExclusions
  Shared/Health.swift           # T7: salesDownload issue
  App/
    AppState.swift WindowPresenter.swift   # T8 NEW (P8)
    Views/SettingsView.swift    # T8: moved from App/ (git mv)
    Views/SummaryView.swift     # T8 NEW
    AppDelegate.swift AppModel.swift StatusMenu.swift SettingsWindow.swift   # T4, T8
  CoreTests/ KsefClientTests, LedgerTests, StoreTests, RunTests, YearSummaryTests, SettingsTests, SettingsSaveTests,
             FolderIdentityTests (NEW), SummaryTests (NEW), ExclusionsTests (NEW), SalesSyncTests (NEW), Support/FakeKsef.swift
  Tests/HealthTests.swift
  AppTests/SettingsRenderTests.swift SummaryRenderTests.swift (NEW)
  E2ETests/ FetchE2ETests.swift SummaryProbeE2ETests.swift Fixtures/fa3-invoice-eu-buyer.xml fa3-invoice-no-buyer-id.xml (NEW)
README.md AGENTS.md
```

---

### Task 1: Buyer metadata and the v2 ledger line

Spec 5.1, 7.13 (Lines). Size: medium. Verified headlessly: fully.

**Files:** Modify `widget/Core/KsefClient.swift`, `widget/Core/Ledger.swift`, `widget/CoreTests/KsefClientTests.swift`, `widget/CoreTests/LedgerTests.swift`, `widget/CoreTests/Support/FakeKsef.swift`.

**Interfaces:**
- Produces:
  ```swift
  public struct Buyer: Codable, Equatable, Sendable {
      struct Identifier: Codable, Equatable, Sendable { let type: String; let value: String? }
      let identifier: Identifier; let name: String?
  }
  public struct InvoiceMetadata { …; var buyer: Buyer? }   // try? decodeIfPresent: malformed → nil, the page still decodes
  struct LedgerEntry: Decodable, Equatable {
      …existing (required)…
      let permanentStorageDate: String?; let invoiceNumber: String?; let invoiceHash: String?
      let counterpartyType: String?; let counterpartyId: String?; let counterpartyName: String?   // all decodeIfPresent
  }
  func ledgerEntry(_ invoice: InvoiceMetadata, subject: Subject) throws -> LedgerEntry
  ```
  - Line key order: `ksefNumber, subjectType, issueDate, invoiceType, currency, netAmount, grossAmount, vatAmount, permanentStorageDate, invoiceNumber, invoiceHash, counterpartyType, counterpartyId?, counterpartyName?`.
  - `.buyer` gives counterparty (`Nip`, seller NIP, seller name); `.seller` gives (buyer type, value, name), or no counterparty keys without a buyer.
  - `fakeInvoice(n)` gains `buyer: Buyer(identifier: .init(type: "Nip", value: "2222222222"), name: "Nabywca \(n)")`.

- [ ] **Step 1: Write the failing tests.**
  1. `KsefClientTests.testDecodesTheBuyerLeniently`: three invoices with buyers:

     | Buyer JSON | Expected |
     |---|---|
     | `{"identifier":{"type":"VatUe","value":"DE123456789"},"name":"Kunde GmbH"}` | equal |
     | `{"identifier":{"type":"None"}}` | value nil, name nil |
     | `"x"` | `buyer == nil`, and the page still decodes |

  2. `LedgerTests.testWritesTheLinePinnedInTheSpec` (updated; `metadata()` has `invoiceNumber` `FV/1`, `invoiceHash` `hash`, `storedAt` `2026-11-20T09:00:00.1234567+00:00`): the file text is exactly
     ```
     {"ksefNumber":"5265877635-20261120-0123456789AB-CD","subjectType":"Subject2","issueDate":"2026-11-20","invoiceType":"Vat","currency":"PLN","netAmount":43.6,"grossAmount":53.63,"vatAmount":10.03,"permanentStorageDate":"2026-11-20T09:00:00.1234567+00:00","invoiceNumber":"FV/1","invoiceHash":"hash","counterpartyType":"Nip","counterpartyId":"1111111111","counterpartyName":"Sprzedawca"}
     ```
     plus `\n`.
  3. `LedgerTests.testASalesLineCarriesTheBuyer`: the line's tail for each buyer:

     | Buyer | Tail |
     |---|---|
     | VatUe `DE123456789` `Kunde GmbH` | `…"invoiceHash":"hash","counterpartyType":"VatUe","counterpartyId":"DE123456789","counterpartyName":"Kunde GmbH"}` |
     | None, no value, no name | `…"invoiceHash":"hash","counterpartyType":"None"}` |
     | nil | `…"invoiceHash":"hash"}` |

  4. `LedgerTests.testReadsTheFrozenV1Line`: PR 0's `shapes-2026-12.json` `ledgerLine` loads; the new fields are nil.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement** as in Interfaces. `Ledger.add` writes optional keys only when non-nil.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` +3 (318).
- [ ] **Step 4: Commit** `feat(core): v2 ledger lines with counterparty, hash and storage date`.

---

### Task 2: Dedupe on read and a tolerated torn last line (P5, P13)

Spec 7.13. Size: medium. Verified headlessly: fully.

**Files:** Modify `widget/Core/Ledger.swift`, `widget/Core/Store.swift`, `widget/Core/Run.swift`, `widget/CoreTests/LedgerTests.swift`, `widget/CoreTests/StoreTests.swift`, `widget/CoreTests/RunTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  struct JsonLines<T> { let items: [T]; let duplicates: Int; let tornLineDropped: Bool }
  /// Splits on the newline byte. A final line without "\n" that does not decode is dropped (and, when `truncate`,
  /// cut from the file). Any other undecodable line throws "Uszkodzony plik <name>, linia <N>". Keeps the first item per key.
  func readJsonLines<T: Decodable>(_ url: URL, name: String, key: (T) -> String, truncate: Bool) throws -> JsonLines<T>?
  // Ledger.open(…, truncate: Bool = true) and readIndex(dataDir:truncate: Bool = true) use it;
  // Ledger exposes `duplicates`, `tornLineDropped`; readIndex callers get the same through Store
  let tornLineNote = "Usunięto uszkodzoną ostatnią linię pliku %@."   // %@ = file name; written in the run's report section
  ```
  - The ledger key is `"<subjectType> <ksefNumber>"`; the index key is the `ksefNumber`.
  - A run whose loaders dropped a torn line writes a report section containing the note, even if it would otherwise write none. It never notifies for it.
  - Log lines: `dropped a torn last line of <file>` and `<n> duplicate lines in <file>`.

- [ ] **Step 1: Write the failing tests.**
  1. `LedgerTests.testDuplicatesAreCountedOnce`: the same v2 line twice, plus one other → 2 entries, `duplicates == 1`; the year summary sums once.
  2. `LedgerTests.testATornLastLineIsDroppedAndCut`: two good lines plus `{"ksefNumber":` (no newline) → 2 entries, and the file now ends right after the second line's `\n`.
  3. `LedgerTests.testABadMiddleLineStillStops`: line 2 corrupt and line 3 good → throws `Uszkodzony plik ledger.jsonl, linia 2`.
  4. `LedgerTests.testTheReadOnlyLoaderNeverWrites`: `truncate: false` on a torn file → 2 entries, and the file bytes are unchanged.
  5. `StoreTests.testTheIndexToleratesATornLastLineAndDuplicates`: the formats golden's index lines, plus a duplicate of line 1, plus a torn tail → `readIndex` gives the 3 golden entries, and the file is cut.
  6. `RunTests.testATornIndexLineIsNotedInTheReport`: a folder whose `index.jsonl` ends with a torn line → status complete, and the report section contains `Usunięto uszkodzoną ostatnią linię pliku index.jsonl.`; no notification.
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Verify.** `StoreTests.testACorruptIndexLineFailsLoudly` and `testAShortIndexLineFailsLoudly` still pass: they are mid-file or terminated lines. If one uses a final unterminated line, adapt only its fixture text to end with `\n`, and say so. `GREEN`; `KsefCoreTests` +6 (324).
- [ ] **Step 4: Commit** `feat(core): dedupe on read; truncate and report a torn last line`.

---

### Task 3: Folder `formatVersion` and the ledger upgrade rebuild (P12, P3)

Spec 7.13 (Folder format, Upgrade), ADR-0018. Size: medium. Verified headlessly: fully, with exact query counts.

**Files:** Create `widget/CoreTests/FolderIdentityTests.swift`. Modify `widget/Core/FolderIdentity.swift`, `widget/Core/Ledger.swift`, `widget/Core/Run.swift`, `widget/CoreTests/RunTests.swift`, `widget/CoreTests/LedgerTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  let currentFormatVersion = 2
  // identity.json: {"nip","environment","formatVersion"?}; missing = 1; read with decodeIfPresent
  func checkDataFolder(_ dataDir: URL, settings: Settings) throws -> Int?   // the folder's version, nil without a marker
  // throws "Folder faktur zapisała nowsza wersja aplikacji (format N) — zaktualizuj aplikację." when N > currentFormatVersion
  func writeDataFolderMarker(_ dataDir: URL, settings: Settings) throws    // writes formatVersion 2
  /// Renames ledger files to ledger-v1.jsonl / ledger-state-v1.json (suffix -2, -3 … when taken), writes a new
  /// ledger-state.json holding only {"since": since}, then writes identity version 2. Before any query.
  func upgradeLedgerFolder(_ dataDir: URL, settings: Settings, since: Int, log: @Sendable (String) -> Void) throws -> Bool   // true when it renamed anything
  // Ledger state gains `since: Int?` (decodeIfPresent), written after completeAt
  ```
  - **In `run()`, at the ledger step** (only when the purchase download was `.complete`, so never in a dry run and never after a failed login): when the folder's version is 1 and ledger files exist, call `upgradeLedgerFolder(…, since: currentYear - 1)`, then `updateLedger`. A version-1 folder without ledger files just gets version 2 at that step.
  - **The floor is durable.** `updateLedger` always passes `floorYear: ledger.since ?? currentYear` to `syncLedger` (PR 0's parameter). So a subject that got no checkpoint in a rate-limited upgrade run still starts at `yearStart(since)` in later runs. PR 0's `rebuildFrom` parameter becomes unused: remove it.
  - **`since`:** a new ledger without it writes the current year with its first state write.
  - Callers of today's `checkDataFolder` Bool adapt (`!= nil`).

- [ ] **Step 1: Write the failing tests.**
  1. `FolderIdentityTests`:
     - `testFormatVersionMissingIsOne`: PR 0's `shapes` `identity` → version 1;
     - `testANewerFolderIsRefused`: `"formatVersion":3` → the pinned message;
     - `testTheMarkerWritesVersionTwo`: `{"nip":"…","environment":"…","formatVersion":2}\n`.
  2. `RunTests.testTheUpgradeRenamesAndRebuildsFromThePreviousYear`.
     - **Setup.** A folder with a v1 identity, `state.json` checkpoint `HWM`, a v1 `ledger.jsonl` (two lines in the exact v1 text) and a v1 `ledger-state.json` with `completeAt`. The rig lists `fakeInvoice(1)` (purchase) and `fakeInvoice(7)` (sale).
     - **Run 1:**
       - `ledger-v1.jsonl` and `ledger-state-v1.json` hold the old bytes;
       - `identity.json` has `formatVersion` 2;
       - the new `ledger.jsonl` has 2 v2 lines;
       - the new state has `"since":2025`;
       - `metadataQueries == 17` (1 + 8 + 8 windows from `2025-01-01T00:00:00+01:00` at 2026-11-26);
       - status complete; the footer reads `2026 netto · wydatki 100,00 PLN · przychody 700,00 PLN`.
     - **Run 2:** +3 queries, nothing renamed.
  3. `RunTests.testABackupNameInUseGetsASuffix`: an existing `ledger-v1.jsonl` → the new backup is `ledger-v1-2.jsonl` (and `ledger-state-v1-2.json`).
  4. `RunTests.testARateLimitedRebuildResumesThePreviousYearForBothSubjects`: 429 on the 3rd `Subject2` window of the upgrade run →
     - run 1: status complete, footer `2026 · podsumowanie w przygotowaniu`, and `ledger-state.json` already has `"since":2025` but no `Subject1` key;
     - run 2, without the limit: the first `Subject1` metadata request's `dateRange.from` is `2025-01-01T00:00:00+01:00` (read from the fake's recorded request bodies), and `Subject2` continues from its checkpoint.
  4a. `RunTests.testNoUpgradeAfterAFailedLoginOrInADryRun`: a v1 folder with auth 460 → the ledger files keep their names and `identity.json` its bytes; the same folder with `dryRun: true` → likewise.
  5. `LedgerTests.testARollbackBuildReadsTheV2Ledger`: decode each v2 line with a local copy of the v1 `LedgerEntry` shape (the eight v1 keys only) → no error, the same amounts.
  6. `RunTests.testANewFolderStartsAtVersionTwoWithoutRebuild`: an empty folder → `formatVersion` 2 at adoption, `since` = 2026, and `metadataQueries == 9` (unchanged first-run cost).
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Verify.** `RunTests.testTheLedgerCostsOneQueryPerSubjectWhenIdle` is unchanged (9, then +3). `GREEN`; `KsefCoreTests` +9 (333).
- [ ] **Step 4: Commit** `feat(core): folder format version 2; rebuild the ledger from the previous year on upgrade`.

---

### Task 4: VAT period and ryczałt rate settings

Spec 7.12. Size: small–medium. Verified headlessly: the contract, parsing and a render.

**Files:** Modify `widget/Core/Settings.swift`, `widget/Core/SettingsSave.swift`, `widget/CoreTests/SettingsTests.swift`, `widget/CoreTests/SettingsSaveTests.swift`, `widget/App/Views/SettingsView.swift` (still `App/SettingsView.swift` until Task 8 moves it), `widget/App/SettingsWindow.swift`, `widget/AppTests/SettingsRenderTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  public enum VatPeriod: String, Codable, Sendable { case monthly, quarterly }
  public struct Settings { …; public var vatPeriod: VatPeriod?; public var ryczaltRatePermille: Int? }   // decodeIfPresent; init defaults nil
  public func ryczaltRatePermille(fromText text: String) throws -> Int?   // "" → nil; 12, 8,5, 8.5, "12 %", "12%"; one decimal; 0,1…100
  public func ryczaltRateText(_ permille: Int) -> String                  // 120 → "12", 85 → "8,5", 1 → "0,1"
  public struct SettingsDraft { …; public var vatPeriod: VatPeriod; public var ryczaltRate: String }   // init defaults .monthly, ""
  ```
  - `SettingsFile.save` writes `vatPeriod` and then `ryczaltRatePermille` after `verified`, only when set.
  - `validate` rejects a permille outside 1…1000 with `Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5.` (the same message as parsing).
  - `saveSettings` keeps starting from `previous` (PR 0) and applies the draft's two fields.

- [ ] **Step 1: Write the failing tests.**
  1. `testTheFrozenSettingsShapeLoadsWithoutTheNewKeys`: PR 0's `settings` shape → `vatPeriod` nil, permille nil, `verified` true.
  2. `testSavesTheEstimateKeysOnlyWhenSet`: absent when nil; with `.quarterly` and 85, present in order and round-tripping.
  3. `testRejectsAnInvalidEstimateSetting`: `0`, `1001` and `"yearly"` → `Uszkodzony plik ustawień…`, the first two ending with the pinned message.
  4. `testParsesTheRateField`:
     - `""` and `"  "` → nil;
     - `"12"` → 120, `"8,5"` → 85, `"8.5"` → 85, `"12 %"` → 120, `"12%"` → 120, `" 0,1 "` → 1, `"100"` → 1000;
     - these throw: `"0"`, `"100,1"`, `"8,55"`, `"abc"`, `"-5"`, `"１２"`, `"12,"`;
     - `ryczaltRateText` gives `12`, `8,5`, `0,1`.
  5. `SettingsSaveTests.testCarriesTheEstimateSettingsAndKeepsVerified`: `"8,5"` with `.quarterly` → stored and still verified; `"abc"` → throws, and the file is unchanged.
  6. Render `settings-estimates` (`.quarterly`, `"8,5"`).
- [ ] **Step 2: Implement.** The settings window gets two rows after **Folder faktur**:
  - `Rozliczenie VAT`: segmented `Miesięcznie` / `Kwartalnie`;
  - `Stawka ryczałtu (%)`: a text field, 80 pt wide, with the caption `Do szacunku w oknie Podsumowanie. Przy kilku stawkach wpisz główną — wynik będzie przybliżony.`

  `makeForm` reads both; `save()` passes both.
- [ ] **Step 3: Verify and render.** `GREEN`; `KsefCoreTests` +5 (338), `KsefAppTests` +1 (11). Open the PNG.
- [ ] **Step 4: Commit** `feat: VAT period and ryczałt rate settings`.

---

### Task 5: Summary content — totals, notices, years, months, parties with invoices

Spec 7.14.1, 7.14.2, 7.13 (Totals). Size: large. Verified headlessly: fully.

**Files:** Create `widget/Core/Totals.swift`, `widget/Core/Summary.swift`, `widget/CoreTests/SummaryTests.swift`. Modify `widget/Core/YearSummary.swift` (use `Totals`; the text is unchanged), `widget/CoreTests/YearSummaryTests.swift` (unchanged expectations).

**Interfaces:**
- Produces:
  ```swift
  struct Totals: Equatable { private(set) var grosze: [String: Int64]; mutating func add(_ amount: Double, _ currency: String) -> Bool
                             var pln: Int64; var others: [(String, Int64)] }   // others: non-zero, ascending
  func formatTotals(_ t: Totals) -> String                                    // today's formatTotals text
  public enum SummaryTone: Sendable { case secondary, warning, error }
  public struct SummaryNotice: Equatable, Sendable { public let text: String; public let tone: SummaryTone }
  public struct MonthRow: Equatable, Sendable, Identifiable { public var id: String { label }
      public let label: String; public let expenses: [String]; public let incomes: [String]
      public let inputVat: String; public let outputVat: String; public let difference: String }
  public struct InvoiceRow: Equatable, Sendable, Identifiable { public let id: String   // KSeF number
      public let text: String; public let url: String?; public let excludable: Bool; public let excluded: Bool }
  public struct PartyRow: Equatable, Sendable, Identifiable { public let id: String
      public let name: String; public let identifier: String?; public let amount: String; public let count: String
      public let invoices: [InvoiceRow] }
  public struct YearContent: Equatable, Sendable, Identifiable { public var id: Int { year }
      public let year: Int; public let months: [MonthRow]; public let total: MonthRow
      public let suppliers: [PartyRow]; public let clients: [PartyRow]; public let captionNote: String? }
  public struct SummaryContent: Equatable, Sendable { public let notices: [SummaryNotice]
      public let estimates: [EstimateCard]; public let years: [YearContent] }   // EstimateCard: Task 6
  public func loadSummary(settings: Settings, now: Date, exclusionsURL: URL?, salesProblem: String?) -> SummaryContent
  func invoicesLabel(_ n: Int) -> String   // 1 faktura, 2–4 faktury (not 12–14), else faktur
  ```
  - **Loading.** `loadSummary` runs the identity check (read-only), then `Ledger.open(…, truncate: false)` (the lenient read-only loader).
  - **Invoice rows.**
    - Text: `DD.MM.YYYY · <invoiceNumber> · <formatAmount(net, currency)>`, plus ` · <invoiceType>` unless `Vat`.
    - URL: `invoiceViewUrl(settings.environment, sellerNip: <purchase: counterpartyId; sale: settings.nip>, issueDate:, invoiceHash:)` when `invoiceHash` is present.
    - `excludable` only for `Subject2`. `excluded` comes from the exclusion list (Task 6; empty here).
    - Newest first.
  - **Party identifier:** `NIP <id>`, `VAT UE <id>`, `Identyfikator <id>`, or nil for the two buckets.

- [ ] **Step 1: Write the failing tests** (`NOW` 2026-12-15T10:00:00Z; ledger folders through `Ledger.add`; state with `completeAt` 2026-12-15T09:00:00Z and `since` 2026 unless stated):
  1. `testMonthTable`: the entries and expectations below (the 2025 line is excluded from 2026):

     | Subject | Type | Date | Currency | Net | VAT |
     |---|---|---|---|---|---|
     | `Subject2` | `Vat` | 2026-01-10 | PLN | 100 | 23 |
     | `Subject2` | `Kor` | 2026-01-20 | PLN | −10 | −2.3 |
     | `Subject1` | `Vat` | 2026-03-05 | PLN | 1000 | 230 |
     | `Subject1` | `Vat` | 2026-03-06 | EUR | 100 | 98.42 |
     | `Subject2` | `Vat` | 2026-12-01 | USD | 50 | 0 |
     | `Subject2` | `Vat` | 2025-12-31 | PLN | 999 | 229.77 |

     - `Styczeń`: expenses `["90,00 PLN"]`, inputVat `20,70 PLN`, difference `formatAmount(-20.7, "PLN")`.
     - `Marzec`: incomes `["1000,00 PLN", "+ 100,00 EUR"]`, outputVat `328,42 PLN`.
     - `Grudzień`: expenses `["0,00 PLN", "+ 50,00 USD"]`.
     - `Razem`: difference `307,72 PLN`.
     - 12 rows.
  2. `testMonthsStopAtTheCurrentMonth`: in March → 3 rows.
  3. `testTopListsGroupByIdentifier`. Suppliers, expected exactly in this order:

     | name | identifier | amount | count |
     |---|---|---|---|
     | `Beta Sp. z o.o.` (names `Beta stara` then `Beta Sp. z o.o.`, NIP 2222222222, 200 + 300 PLN) | `NIP 2222222222` | `500,00 PLN` | `2 faktury` |
     | `Alfa` | `NIP 1111111111` | 300 | |
     | `Kontrahent nieznany` (a line without counterparty, 50) | nil | | |
     | `NIP 3333333333` (no name, 40) | `NIP 3333333333` | | |
     | `Delta` (EUR 1000) | | `0,00 PLN + 1000,00 EUR` | |

     A zero-sum party is left out. Clients: `VAT UE DE123` (30); then `Identyfikator X1` (20) and `Nabywcy bez identyfikatora` (two `None` lines, `2 faktury`), in that order.
  4. `testTopListsStopAtFive`.
  5. `testPartyRowsListTheirInvoicesWithLinks`:
     - Beta's invoices: newest first, text `01.03.2026 · FV/2 · 300,00 PLN`, URL `https://qr.ksef.mf.gov.pl/invoice/2222222222/01-03-2026/<hash>`, `excludable` true;
     - a client invoice's URL uses `settings.nip`, and `excludable` is false;
     - a line without `invoiceHash` → `url == nil`.
  6. `testYearsAndCoverage`: `since` 2025 → years `[2026, 2025]`; `since` 2026 → `[2026]`.
  7. `testNotices`:

     | Ledger state | Notices |
     |---|---|
     | no `completeAt` | `[("Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.", .warning)]`, years `[]` |
     | set | `("Stan na 15.12 10:00", .secondary)` |
     | 2 skipped | + `("Pominięte faktury z nieprawidłowymi metadanymi: 2 (nie są wliczone).", .warning)` |
     | 1 duplicate | + `("Pominięte powtórzone wpisy w pliku ledger.jsonl: 1.", .warning)` |
     | `salesProblem: "X"` | + `("Nie pobrano faktur sprzedaży: X", .warning)` |
     | corrupt middle line 3 | `[("Podsumowanie niedostępne: Uszkodzony plik ledger.jsonl, linia 3", .error)]` |

  8. `testAnotherIdentityIsRefused`: `.error` with the `checkDataFolder` message; the files are untouched.
  9. `testHostileNamesAreDisplaySafe`: `"**x** [y](https://e.example)\u{202E}abc"` → `name == "**x** [y](https://e.example)abc"`.
  10. `testInvoicesLabel`: 1, 2, 4, 5, 12, 22, 25 → `faktura`, `faktury`, `faktury`, `faktur`, `faktur`, `faktury`, `faktur`.

  `YearSummaryTests` pass unchanged.
- [ ] **Step 2: Implement.**
  - **Months:** `Styczeń … Grudzień`; net cells are PLN first, then `+ <amount> <CODE>`.
  - **Parties:**
    - group by `"<type> <id>"`; `"none"` when the id is nil or the type is `None`; `"unknown"` without a counterparty;
    - the label is the last non-empty name in file order (through `displayText(_, limit: 120)`), else the fallback;
    - sort by PLN descending, then label;
    - drop all-zero groups;
    - keep the top 5.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` +10 (348).
- [ ] **Step 4: Commit** `feat(core): summary content with typed totals, month table and counterparties with their invoices`.

---

### Task 6: Estimates and the owner's exclusions (D3)

Spec 7.12.1, 7.14.3. Size: medium. Verified headlessly: fully.

**Files:** Create `widget/Core/Exclusions.swift`, `widget/CoreTests/ExclusionsTests.swift`. Modify `widget/Core/Summary.swift`, `widget/Core/AppPaths.swift` (`public let estimateExclusions` = app folder + `estimate-exclusions.json`), `widget/CoreTests/SummaryTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  /// Empty set when missing; empty set with unreadable == true when the file cannot be read.
  func readEstimateExclusions(_ url: URL) -> (excluded: Set<String>, unreadable: Bool)
  /// Validates the KSeF-number pattern; writes {"excluded":[sorted]} compact, writePrivately (0600).
  public func setEstimateExclusion(_ ksefNumber: String, excluded: Bool, url: URL) throws
  public struct EstimateCard: Equatable, Sendable, Identifiable { public let id: String; public let title: String
      public let lines: [String]; public let notes: [String] }
  public let summaryDisclaimer: String   // spec 7.14.3, verbatim
  ```
  - `loadSummary` fills `estimates` (current period, then previous; empty while pending or unavailable) and marks `InvoiceRow.excluded`.
  - A month with an excluded purchase gets `inputVat` + `*`, and the year's `captionNote` is `* zawiera faktury pominięte w szacunku.`
  - An unreadable list adds the notice `("Nie można odczytać listy pominiętych faktur — szacunek liczy wszystkie.", .warning)`.
  - `setEstimateExclusion` validates only the KSeF-number pattern (a failing number throws `Nieprawidłowy numer KSeF`); restricting it to purchases is the UI's job, since only purchase invoice rows carry the toggle.

- [ ] **Step 1: Write the failing tests** (monthly, permille 120, `NOW` 2026-12-15T10:00:00Z):
  1. `testMonthlyCards`. Entries:

     | Subject | Month | Currency | Net | VAT |
     |---|---|---|---|---|
     | `Subject1` | December | PLN | 10000 | 2300 |
     | `Subject1` | December | EUR | 1000 | 984.2 |
     | `Subject2` | December | PLN | 1000 | 230 |
     | `Subject1` | November | PLN | 5000 | 1150 |

     The cards:

     | title | lines | notes |
     |---|---|---|
     | `Grudzień 2026 (okres trwa)` | `VAT należny 3284,20 PLN − VAT naliczony 230,00 PLN = do zapłaty 3054,20 PLN`; `Ryczałt 12%: przychód netto 10\u{a0}000,00 PLN × 12% = 1200,00 PLN` | `Pominięte w ryczałcie: 1 faktura w innych walutach (1000,00 EUR)` |
     | `Listopad 2026` | `VAT należny 1150,00 PLN − VAT naliczony 0,00 PLN = do zapłaty 1150,00 PLN`; `Ryczałt 12%: przychód netto 5000,00 PLN × 12% = 600,00 PLN` | (none) |

  2. `testQuarterlyCards`: `IV kwartał 2026 (okres trwa)` and `III kwartał 2026`, with the right months summed.
  3. `testASurplusAndAHalfRate`:
     - `= nadwyżka naliczonego 100,00 PLN`;
     - permille 85: P 333.33 → `Ryczałt 8,5%: przychód netto 333,33 PLN × 8,5% = 28,33 PLN`; P 1.00 → `= 0,09 PLN`; a negative P → `= 0,00 PLN`.
  4. `testNoRate`: `Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.`
  5. `testAdvanceNote`: `W tym okresie są faktury zaliczkowe lub rozliczeniowe (2) — kwoty mogą być policzone podwójnie.`
  6. `testForeignNoteJoinsCurrencies`: `(1000,00 EUR + 99,00 USD)` with `2 faktury`.
  7. `testPreviousPeriodBeforeCoverage`: `NOW` 2027-01-10 with `since` 2027 → `Grudzień 2026` with `["Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia 2027."]`; with `since` 2026 → a normal card.
  8. `testNoEstimatesWhilePending` and `testDisclaimerIsPinned`.
  9. `ExclusionsTests.testWritesAndReadsTheListPrivately`:
     - two numbers (unsorted) → exact text `{"excluded":["<a>","<b>"]}\n` sorted, 0600;
     - removing one works;
     - a missing file → empty set;
     - `garbage` → `unreadable` true;
     - an unknown key is ignored;
     - a bad number throws.
  10. `SummaryTests.testExclusionsChangeOnlyTheEstimate`: exclude one December purchase (VAT 100) →
      - the December card's B drops by `100,00 PLN`, with the note `Pominięte przez Ciebie: 1 faktura zakupu — VAT naliczony 100,00 PLN nie jest wliczony.`;
      - the month table's `Grudzień` `inputVat` keeps the full sum plus `*`, and the `captionNote` is set;
      - the supplier totals are unchanged; the `InvoiceRow` has `excluded == true`;
      - the ryczałt line is unchanged;
      - `yearSummary(...)` text unchanged.
  11. `SummaryTests.testExclusionsSurviveARebuild`: the exclusion file is outside the invoice folder. After `upgradeLedgerFolder` and a new ledger with the same invoice, it is still excluded.
  12. `SummaryTests.testAnUnreadableExclusionListCountsEverything`: the pinned notice, and no exclusions.
- [ ] **Step 2: Implement.**
  - **Period:** a Warsaw month or quarter; the previous period wraps across the year.
  - **VAT:** A and B from `vatAmount` of every currency; B minus excluded purchases.
  - **Ryczałt:** P = PLN net of sales; `T = max(0, (P * permille + 500) / 1000)` for P > 0.
  - **Quarter titles:** Roman numerals.
  - **Coverage:** the coverage card applies when the period starts before `since`.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` +13 (361).
- [ ] **Step 4: Commit** `feat(core): VAT and ryczałt estimates with the owner's exclusions`.

---

### Task 7: Sales invoice XML (D2)

Spec 7.13.1, ADR-0019. Size: medium–large. Verified headlessly: fully, with the fake KSeF (downloads, ceiling, order).

**Files:** Create `widget/Core/SalesSync.swift`, `widget/CoreTests/SalesSyncTests.swift`. Modify `widget/Core/Store.swift`, `widget/Core/Run.swift`, `widget/Core/Report.swift` (`RunSummary.salesProblem`), `widget/Shared/Health.swift`, `widget/Tests/HealthTests.swift`, `widget/CoreTests/RunTests.swift`, `widget/CoreTests/Support/FakeKsef.swift` (serves sales XML for `salesInvoices`).

**Interfaces:**
- Produces:
  ```swift
  let salesDownloadCeiling = 30
  struct SalesIndexEntry: Codable, Equatable { let ksefNumber, invoiceNumber, issueDate, buyerType: String
      let buyerId, buyerName: String?; let grossAmount: Double; let currency, permanentStorageDate, invoiceHash, file, savedAt: String }
  // sales-index.jsonl key order as spec 7.13.1; read through readJsonLines (dedupe, torn line)
  struct SalesOutcome: Equatable { let saved: Int; let problem: String? }
  func syncSalesXml(dataDir: URL, ledger: Ledger, store: Store, download: (String) async throws -> Data,
                    now: @Sendable () -> Date, sleep: @Sendable (Int) async -> Void,
                    stopRequested: @Sendable () -> Bool, log: @Sendable (String) -> Void) async -> SalesOutcome
  // Store.savedSince counts index.jsonl AND sales-index.jsonl savedAt
  public struct RunSummary { …; public let salesProblem: String? }
  // Health: kind .salesDownload after .credentialExpiring, text "Nie pobrano faktur sprzedaży: <reason>", .warning;
  // HealthFacts gains salesProblem: String?
  ```
  - **In `run()`,** after `updateLedger` and only when the purchase download was `.complete`: `syncSalesXml`.
  - **Candidates:** `Subject1` ledger lines with `invoiceHash`, not in the sales index, oldest `permanentStorageDate` first.
  - **Each candidate:**
    1. stop at `stopRequested`;
    2. stop when `store.savedSince(now − 1 h) >= salesDownloadCeiling`;
    3. keep the 4 s spacing;
    4. download and verify the hash;
    5. write `sales/YYYY/MM/<n>.xml` (`writeAtomic`), then append the index line.
  - **Problems.** A mismatch or error ends the step with `problem` set and the log line `sales download stopped: <reason>`. A ceiling stop is not a problem.
  - Nothing reaches the report, the notification or the snapshot. `RunSummary.salesProblem` carries it to the shell (health facts and the window).

- [ ] **Step 1: Write the failing tests.**
  1. `SalesSyncTests.testDownloadsMissingSalesOldestFirst`: three `Subject1` lines (two new, one already in the sales index) → 2 downloads in `permanentStorageDate` order; the files are written byte for byte; the index has 3 lines with the pinned key order; `SalesOutcome(saved: 2, problem: nil)`.
  2. `testTheCeilingCountsBothIndexes`: 25 purchases saved in the last hour + 10 candidates → 5 downloads, then stop, `problem == nil`.
  3. `testAHashMismatchStopsAndIsReported`: problem `Skrót pobranej faktury <n> nie zgadza się z metadanymi KSeF`; the file is not written; the next call retries.
  4. `testAQuitStopsTheSalesStep`.
  4a. `testALedgerLineWithAnUnsafeNumberOrDateIsSkipped`: `Subject1` lines with `ksefNumber` `../../x` and with `issueDate` `2026/../..` (written directly into `ledger.jsonl`) → no download request for them, no file outside `sales/`, one log line each (`sales skipped <quoted number>: …`), and the valid line beside them is still downloaded. Both values are checked against `ksefNumberPattern` and `issueDatePattern` before any path or URL is built.
  5. `RunTests.testSalesComeAfterThePurchaseAnnouncementAndOnlyAfterACompleteDownload`:
     - in the fake's request order, every `/invoices/ksef/<sale>` comes after the last purchase download and after `notify` was called (record the request count inside `notify`);
     - with a partial purchase download, no sales request at all.
  6. `RunTests.testSalesAreNeverAnnounced`: a run that saves 1 purchase and 2 sales → exactly one notification (`KSeF: 1 nowa faktura`); the report lists only the purchase; the snapshot rows show only the purchase.
  7. `RunTests.testTheHourlyCapCountsSales`: 50 sales `savedAt` within the hour + 20 listed purchases → purchases stop at 10 with `Limit 60 pobrań na godzinę.`
  8. `HealthTests.testSalesProblemIsAWarning`: ordered after `credentialExpiring`.
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` +8 (369), `KsefWidgetTests` +1 (68).
- [ ] **Step 4: Commit** `feat(core): store sales invoice XML within a ceiling of the hourly download cap`.

---

### Task 8: Observable app state, one window presenter, and the Podsumowanie window (P8, K3)

Spec 7.14. Size: large. Verified headlessly: renders (realistic and hostile, light and dark, pending, unavailable); the shell compiles. Left for the owner: the real window, toggles and links.

**Files:**
- Create: `widget/App/AppState.swift`, `widget/App/WindowPresenter.swift`, `widget/App/Views/SummaryView.swift`, `widget/AppTests/SummaryRenderTests.swift`
- Move: `git mv widget/App/SettingsView.swift widget/App/Views/SettingsView.swift`
- Modify: `widget/App/AppDelegate.swift`, `widget/App/AppModel.swift`, `widget/App/StatusMenu.swift`, `widget/App/SettingsWindow.swift`

**Interfaces:**
- Produces:
  ```swift
  @MainActor @Observable final class AppState {
      var runStartedAt: Date?; var runFinishedCount = 0; var salesProblem: String?
      var summary: SummaryContent?; var summaryLoadedFor: Int = -1   // the runFinishedCount it was loaded for
      func loadSummaryIfNeeded(settings: Settings, paths: AppPaths)   // Task.detached { loadSummary(...) }, skipped while a run is in progress
  }
  @MainActor final class WindowPresenter { func showSettings(); func showSummary() }   // one NSWindow per kind, reused
  struct SummaryBody: View { let content: SummaryContent?; let loadingText: String?; let toggleExclusion: (String, Bool) -> Void; let open: (URL) -> Void }
  struct SummaryView: View { … }   // ScrollView { SummaryBody }
  struct MenuContent { …; let canOpenSummary: Bool }
  ```
  - **Run bookkeeping.** `AppModel.fetch` updates `AppState`: `runStartedAt` from the gate; `runFinishedCount += 1` and `salesProblem` at the end.
  - **Window.** The summary window reloads when `runFinishedCount` changes while it is visible.
  - **Toggles.** A toggle calls `setEstimateExclusion(..., url: paths.estimateExclusions)` and reloads.
  - **Links.** `open` goes through `AppDelegate.openLink` (`KsefLink.isAllowed`).
  - **Main menu.** Next to `Edycja`, the menu `Okno` with `Zamknij okno` (⌘W → `performClose:`).
  - **Menu item.** `Podsumowanie…` goes right after **Pobierz teraz**, enabled when the settings are ready.

- [ ] **Step 1: Write the failing renders.** `SummaryRenderTests`, as `SettingsRenderTests`: a never-shown window hosting `SummaryBody` at 760 pt.
  - **Content.** Each test writes ledger and state text plus an exclusion file into a temp folder, then calls `loadSummary(settings:now:exclusionsURL:salesProblem:)`.
  - **Renders:**
    1. `summary-realistic` and `-dark`:
       - about 30 v2 lines over 2025–2026, `since` 2025, monthly, permille 120;
       - suppliers `Orange Polska S.A.`, `Hetzner Online GmbH` (EUR) and `Allegro.pl sp. z o.o.`, plus two clients;
       - one correction and one excluded purchase;
       - the first supplier row rendered expanded.
    2. `summary-hostile` and `-dark`:
       - names `**Evil** [x](https://e.example)`, `"\u{202E}LTR override"`, a 200-character name, and a name with `\n`;
       - `1234567.89`, three currencies in one month;
       - quarterly with no rate, one skipped, one duplicate, a `salesProblem`.
    3. `summary-pending`.
    4. `summary-unavailable`.
- [ ] **Step 2: Implement `SummaryView.swift`** (every dynamic string `Text(verbatim:)`), top to bottom:
  1. notices (tone colours);
  2. `Szacunek podatków` with a `GroupBox` per card (lines, then notes in `.caption .orange`), then the disclaimer in `.caption .secondary`;
  3. the year picker, when there are two years;
  4. the `Grid` month table: the pinned headers, PLN plus currency lines, `.monospacedDigit()`, `Razem` bold, then the caption and `captionNote`;
  5. the two top lists. Each party is a `DisclosureGroup` showing `name · identifier`, amount and count; its invoice rows open the URL, and purchases carry `Toggle("Pomiń w szacunku")`, with an excluded row struck through.

  Names are on one line, tail-truncated, with `.help`.
- [ ] **Step 3: Implement** `AppState`, `WindowPresenter` (the settings window moves under it), the main `Okno` menu, the menu item and the reload wiring.
- [ ] **Step 4: Verify and render.** `TEST_RUNNER_SETTINGS_RENDER_DIR=…` + `APP_TESTS` → `KsefAppTests` +6 (17). Open all six PNGs and check:
  - nothing is clipped or overlapping;
  - hostile text stays in its cell;
  - the amounts align;
  - the disclaimer is fully visible;
  - dark mode is legible;
  - the struck-through excluded row and the `*` are visible.

  If the table exceeds 760 pt, report it with the PNG. `GREEN`.
- [ ] **Step 5: Commit** `feat(app): observable app state, one window presenter and the Podsumowanie window`.

---

### Task 9: Counterparties and sales XML on KSeF TEST

Spec 5.1, 7.13.1. Size: medium. Network: check the time and the hourly limits. Verified on TEST: the counterparty fields, the buyer shapes, the sales XML.

**Files:** Create `widget/E2ETests/Fixtures/fa3-invoice-eu-buyer.xml`, `widget/E2ETests/Fixtures/fa3-invoice-no-buyer-id.xml`. Modify `widget/E2ETests/FetchE2ETests.swift`, `widget/E2ETests/SummaryProbeE2ETests.swift`.

- [ ] **Step 1: `FetchE2ETests`.**
  - The buyer's ledger line: `counterpartyType` `Nip`, `counterpartyId` the seller's NIP, `counterpartyName` `Sprzedawca Testowy Sp. z o.o.`, `invoiceHash` and `invoiceNumber` set.
  - The seller's line: `Nip`, the buyer's NIP, `Nabywca Testowy`.
  - Both identities have `formatVersion` 2.
  - The seller's folder has one `sales-index.jsonl` line, and `sales/<YYYY>/<MM>/<ksefNumber>.xml` whose SHA-256 (Base64) equals the line's `invoiceHash`.
  - The seller's run sent no notification.
- [ ] **Step 2: Templates.** Copies of `fa3-invoice.xml` with only `Podmiot2/DaneIdentyfikacyjne` changed:
  - `<KodUE>DE</KodUE><NrVatUE>123456789</NrVatUE><Nazwa>Kunde Testowy GmbH</Nazwa>`;
  - `<BrakID>1</BrakID><Nazwa>Jan Testowy</Nazwa>`.
- [ ] **Step 3: Probe.**
  - The seller also sends both templates, so five invoices in total. Wait for 5 `Subject1` lines.
  - Print `counterpartyType`, `counterpartyId` and `counterpartyName` of each line.
  - Assert `VatUe` with `Kunde Testowy GmbH` and `None` with `Jan Testowy`. Print, without asserting, the `VatUe` value and the `None` id.
- [ ] **Step 4: Run on TEST**, each once: `E2E_BUILD`, then `-only-testing:KsefE2ETests/FetchE2ETests`, then `-only-testing:KsefE2ETests/SummaryProbeE2ETests` → succeeded. On a template rejection, fix it once and rerun once (not within the same hour as two earlier runs); otherwise remove that template and report KSeF's exact rejection.
- [ ] **Step 5: Commit** `test(e2e): counterparties, buyer shapes and sales XML on TEST`. Report the printed values.

---

### Task 10: Docs and the single app build

Spec 10 (items 9–13), 11. Size: small.

**Files:** Modify `README.md`, `AGENTS.md`.

- [ ] **Step 1: README** (every behaviour statement cites its function and test):
  - **Set up:** the two settings.
  - **New section "Podsumowanie":** what the window shows (spec 7.14), the estimates and the full disclaimer, the exclusions (stored privately; only estimates change), and opening invoices.
  - **"Running":**
    - the upgrade run (up to 17 queries, 19 from 22 December, 11 in January) and its `w przygotowaniu` line;
    - sales XML: stored, never announced, at most 30 downloads in any hour, with purchases first;
    - idle runs still use 3 metadata queries.
  - **"Where things live":** `sales/`, `sales-index.jsonl`, the v2 ledger keys, `since`, `formatVersion`, `ledger-v1*.jsonl` backups, and `estimate-exclusions.json` in the app folder.
  - **"Troubleshooting":**
    - the torn-line note;
    - `Folder faktur zapisała nowsza wersja aplikacji…`;
    - deleting both ledger files rebuilds from the current year only (the previous year is then hidden).
  - **New section "After updating to the summary window":** spec 10, items 9–13, and spec 11's questions 1–4.
- [ ] **Step 2: AGENTS.md.**
  - "State": the new files and keys.
  - First paragraph: the window, the estimates and the sales XML.
- [ ] **Step 3: Pre-build checks.**
  - `git status --short` → the two docs.
  - `git grep -n <your login name>` → nothing.
  - The import check prints the four modules.
  - `GREEN`: `KsefCoreTests` 369, `KsefWidgetTests` 68, `KsefAppTests` 17.
- [ ] **Step 4: Build the app, once.** Run `scripts/build-app.sh` and read the whole output. Expect:
  - no warnings;
  - the hardened-runtime and entitlements checks passing;
  - `cdhash`;
  - `built … (not installed)`.

  Then the `pluginkit` checks. Do not open the app.
- [ ] **Step 5: Commit** `docs: summary window, estimates, exclusions, sales XML, ledger v2 and owner checks`.

---

## Done when

- `KsefCoreTests` 369, `KsefWidgetTests` 68 and `KsefAppTests` 17 pass offline. `KsefE2ETests` compiles. `FetchE2ETests` and the probe passed once on TEST, or a template's rejection was reported.
- The settings PNG and the six summary PNGs were looked at.
- No frozen fixture changed.
- The app was built once, not installed or launched. The `pluginkit` check prints `0`. `git status` is clean.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after installing (spec 10) |
|---|---|---|
| 1–3 | v2 line, dedupe, torn line, version guard, upgrade rename and rebuild with exact query counts, rollback readability | the upgrade run on their folder (item 9) |
| 4 | settings contract and render | they set period and rate (questions 1–2) |
| 5–6 | every pinned string and sum, coverage, exclusions only in estimates | the month table and top lists against their records (item 10); estimates plausible (item 11); an exclusion survives a run (item 13) |
| 7 | sales order, ceiling, never announced, cap shared | sales XML appears over a few runs; purchase notifications never late (item 12) |
| 8 | renders, light and dark, hostile data | the real window, toggles and links |
| 9 | both sides, buyer shapes, sales XML on TEST | PROD data |
| 10 | docs, one ad-hoc build | — |
