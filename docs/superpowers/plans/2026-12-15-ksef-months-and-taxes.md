# KSeF Month Breakdown and Tax Estimates Implementation Plan (PR B)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A **Podsumowanie** window, opened from the menu, shows:
- a month-by-month table of net expenses, net incomes, input and output VAT;
- the largest suppliers and clients;
- an estimated VAT and ryczałt for the current and the previous period.

To feed it, the year ledger now records the counterparty of every invoice; existing ledger lines are brought up to date once.

**Architecture:**
- **Ledger (`KsefCore`, test-first).** Ledger lines gain counterparty fields from the KSeF metadata (seller for purchases, buyer for sales). The ledger covers years continuously from a recorded `since`. A one-time backfill enriches the owner's existing lines in place, with its own cursor (ADR-0015).
- **Settings.** Two settings: the VAT period, and the ryczałt rate as an integer per mille.
- **Summary (`KsefCore`).** A pure function turns ledger and settings into display-ready content: notices, estimate cards, years with month rows and top lists.
- **Window (app).** The app adds a thin SwiftUI window over that content and a menu item.
- **Close.** The TEST E2E confirms the counterparty shapes, then docs and a single app build.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen (`/opt/homebrew/bin/xcodegen`), XCTest, Foundation, AppKit, SwiftUI; macOS 14.0 deployment target on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md`. Read sections 1–6, 7.6–7.12, 8, 10 and 11 first; section numbers below refer to it. ADRs: ADR-0015 (this PR), ADR-0013 (ledger), ADR-0003 (HWM sync), in `ADR.md`.

**Prerequisite:** PR A (`docs/superpowers/plans/2026-12-15-ksef-menu-and-certificate.md`) is merged into this branch's base. That PR made `KsefAppTests` compile `App/` (except `main.swift`) and `Shared/Snapshot.swift`/`WidgetModel.swift`. If PR A fell back to listing single files (its Task 5 Step 1), add `App/SummaryView.swift` to `KsefAppTests` sources in Task 6.

## Global Constraints

**Safety — the owner's app is installed, configured and running with real credentials and real invoice data (orchestrator's hard rules, also in `AGENTS.md`):**
- **Never read, list or touch:**
  - `~/Applications/KSeF.app`;
  - `~/Library/Application Support/local.ksef-daily-fetch.KsefWidget/`;
  - `~/Library/Application Support/ksef-daily-fetch/`;
  - the owner's invoice folder (default `~/Documents/KSeF`);
  - `~/.config/ksef-daily-fetch/`;
  - the Keychain: never run `security`, never instantiate `KeychainSecretStore`, never set `KSEF_KEYCHAIN_TEST`;
  - `config.json` in the main checkout.

  Never run anything from the main checkout; work only in the worktree and on the branch the orchestrator gives you for PR B.
- **Never launch, quit, kill or signal the app.** Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity or `DEVELOPMENT_TEAM`. Never show a real notification.
- **Building.** The test bundles (`KsefCoreTests`, `KsefWidgetTests`, `KsefAppTests`, `KsefE2ETests`) may be built and run freely. **Build the app exactly once**, in Task 8 Step 4, with `scripts/build-app.sh` and no arguments. Never run `-scheme KsefWidget` or `-scheme SnapshotProbe` builds anywhere else.
- **Network.** Only to `https://api-test.ksef.mf.gov.pl/v2`, and only from `KsefE2ETests`, with self-signed certificates and random NIPs.
  - Never between 16:00 and 18:00 Europe/Warsaw: check `TZ=Europe/Warsaw date` first.
  - Never DEMO or PROD.
  - The full fetch E2E and the probe run each at most twice an hour (20 metadata queries per hour per NIP).
  - Do not run `FetchE2ETests` between 27 and 31 December: its worst case reaches 21 queries.
- **After Task 8's build**, run `pluginkit -m -v -p com.apple.widgetkit-extension | grep -c "/widget/build/"`. It must print `0`.
  - Run `… | grep -c "/Contents/PlugIns/"` first. If that prints `0`, the check proves nothing; say so in your report.

**Repository and git:**
- Never push, never touch `main`. Run one `git` command per shell call, from the worktree directory: no heredocs, no `&&` chains with git.
- Commit with `git commit -F <message file>`, the file outside the worktree. Every commit message ends with the attribution lines your harness provides.
- The repository is **public**. Tracked files and commit messages carry no real name, e-mail, owner NIP, Team ID, signing identity, home-directory path, or names of other apps or projects. Before each commit, run `git grep -n <your login name>` (typed literally) → no output.
- Do not edit `docs/superpowers/specs/*`, `docs/superpowers/plans/*` (other than this plan's checkboxes) or `docs/adr/*`.
- `widget/CoreTests/Fixtures/` is frozen. Never regenerate or edit it.

**Coding guidelines (every task):**
1. Think first — state assumptions; push back if something simpler exists.
2. Simplicity — minimum code; no unrequested features, single-use abstractions, speculative flexibility, or handling for impossible cases.
3. Surgical changes — every changed line traces to the request; match existing style; don't touch adjacent code; remove what your change orphaned.
4. Goal-driven — every task ends in a verifiable check.
5. Comments — write code that needs none. A comment is a tool directive, or one or two lines saying what the code cannot show (why, a constraint, a unit, a gotcha).

**Swift and build:**
- No third-party packages. `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto` (`grep -rhoE "^import [A-Za-z0-9]+" widget/Core | sort -u`).
- Regenerate after adding a file: `xcodegen generate --spec widget/project.yml --project widget`.
- `CORE_TESTS`, `WIDGET_TESTS`, `APP_TESTS`, `E2E_BUILD` and `GREEN` are as in the PR A plan: all with `-project widget/KsefWidget.xcodeproj -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build`. Renders use `TEST_RUNNER_SETTINGS_RENDER_DIR=<dir>` with `APP_TESTS`. Every commit is preceded by `GREEN`.
- **Counts at the start** (after PR A, per its plan): `KsefCoreTests` 280, `KsefWidgetTests` 53, `KsefAppTests` 20, `KsefE2ETests` 4. If the merged PR A ends with other numbers, start from those and apply this plan's deltas. Report what `xcodebuild` prints.

**Money:**
- All sums are `Int64` grosze via `grosze(_:)`. Formatting uses `formatAmount(Double(grosze) / 100, code)`.
- Negative amounts in tests are written `formatAmount(-x, "PLN")`, never as a literal: the locale's minus sign is not pinned.
- Amounts of 10 000 and more are grouped with U+00A0 (`10\u{a0}000,00 PLN`).

**Copy:** Polish for every user-facing string, exactly as pinned in the spec (7.7, 7.9, 7.10) and repeated in the tasks. Counterparty names are attacker-controlled: `Text(verbatim:)` always, one line, tail truncation, the full text in `.help(Text(verbatim:))`.

## Review Focus

1. **The owner's existing ledger** (lines without counterparties, state without `since`) must:
   - still decode and sum exactly as before;
   - be enriched without ever holding two lines for one invoice;
   - keep the bytes of every line the backfill did not touch.

   Tests: Task 1 (`testReadsALineWrittenByTheInstalledVersion`), Task 2 (`testTheBackfillEnrichesOldLinesInPlace`, `testTheFirstRunAfterTheUpdateBackfillsTheLedger`).
2. **A rate-limited backfill** resumes from its cursor and never changes the run's outcome, `completeAt` or the summary line. Tests: Task 2 (`testTheBackfillResumesFromItsCursorAfterARateLimit`, `testABackfillFailureLeavesTheLiveResultAlone`).
3. **The owner's existing `settings.json`** (no new keys) loads with `verified` intact. Saving keeps `verified` and carries the new fields. Tests: Task 3 (`testAFileWrittenByTheInstalledVersionLoadsUnchanged`, `testCarriesTheEstimateSettingsAndKeepsVerified`).
4. **Corrections and foreign currencies.**
   - Corrections enter every column and estimate with their sign; a negative revenue period gives a ryczałt of 0.
   - Foreign-currency net amounts are never added to PLN and are left out of ryczałt with a note.
   - Their VAT is included.

   Tests: Task 4 (`testMonthTable`), Task 5 (`testMonthlyCards`, `testASurplusAndAHalfRate`).
5. **January: the previous period lies in the previous year.** It is computed when `since` covers it and marked as unavailable when not. Tests: Task 5 (`testPreviousPeriodBeforeCoverage`); Task 2 (`testTheLiveSyncResumesAtAnOlderCheckpoint`).

---

## File structure

```
widget/
  Core/
    KsefClient.swift          # T1: Buyer, lenient InvoiceMetadata.buyer
    Ledger.swift              # T1: counterparty fields, raw lines; T2: since, floor, backfill, enrich, counterpartiesAt
    YearSummary.swift         # T2: Ledger.open(dataDir:currentYear:)
    Settings.swift SettingsSave.swift   # T3: vatPeriod, ryczaltRatePermille, parsing
    Summary.swift             # T4 NEW: loadSummary, months, parties; T5: estimates, disclaimer
  App/
    SettingsView.swift SettingsWindow.swift   # T3: two new rows
    SummaryView.swift         # T6 NEW: SummaryView, SummaryBody
    SummaryWindow.swift       # T6 NEW: window controller
    StatusMenu.swift AppDelegate.swift        # T6: Podsumowanie… item, reload after runs
  CoreTests/
    KsefClientTests.swift LedgerTests.swift Support/FakeKsef.swift   # T1, T2
    RunTests.swift YearSummaryTests.swift     # T2
    SettingsTests.swift SettingsSaveTests.swift   # T3
    SummaryTests.swift        # T4 NEW, T5
  AppTests/SettingsRenderTests.swift          # T3
  AppTests/SummaryRenderTests.swift           # T6 NEW
  E2ETests/FetchE2ETests.swift SummaryProbeE2ETests.swift
  E2ETests/Fixtures/fa3-invoice-eu-buyer.xml fa3-invoice-no-buyer-id.xml   # T7 NEW
README.md, AGENTS.md                          # T8
```

---

### Task 1: Counterparties in the metadata and in new ledger lines

Spec 5.1, 7.6 (new lines, decoding, old lines). Size: medium. Verified headlessly: fully.

**Files:**
- Modify: `widget/Core/KsefClient.swift`, `widget/Core/Ledger.swift`, `widget/CoreTests/KsefClientTests.swift`, `widget/CoreTests/LedgerTests.swift`, `widget/CoreTests/Support/FakeKsef.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct Buyer: Codable, Equatable, Sendable {
      struct Identifier: Codable, Equatable, Sendable { let type: String; let value: String? }
      let identifier: Identifier
      let name: String?
  }
  public struct InvoiceMetadata { …; var buyer: Buyer? }   // decoded with try? decodeIfPresent: malformed → nil, page still decodes
  struct LedgerEntry: Decodable, Equatable {
      …existing…
      let counterpartyType: String?   // present ⇔ the line carries its counterparty
      let counterpartyId: String?
      let counterpartyName: String?
  }
  func ledgerEntry(_ invoice: InvoiceMetadata, subject: Subject) throws -> LedgerEntry
  // .buyer → ("Nip", seller.nip, seller.name); .seller → (buyer.identifier.type, .value, buyer.name), or all nil without a buyer
  ```
  `Ledger` keeps each line's original bytes next to its entry (Task 2 rewrites the file from them). `fakeInvoice(n)` gains `buyer: Buyer(identifier: .init(type: "Nip", value: "2222222222"), name: "Nabywca \(n)")`.

- [ ] **Step 1: Write the failing tests.** Let `V1` be today's `PINNED_LINE`, renamed `PINNED_V1`.
  - `KsefClientTests.testDecodesTheBuyerLeniently`: decode a `MetadataPage` with three invoices whose `buyer` is:
    1. `{"identifier":{"type":"VatUe","value":"DE123456789"},"name":"Kunde GmbH"}` → `Buyer(identifier: .init(type: "VatUe", value: "DE123456789"), name: "Kunde GmbH")`;
    2. `{"identifier":{"type":"None"}}` → type `None`, value nil, name nil;
    3. `"x"` → `buyer == nil`, and the page still decodes with that invoice's `ksefNumber` intact.
  - `LedgerTests.testWritesTheLinePinnedInTheSpec` (updated): the file text is exactly `PINNED_V1` without its closing `}\n`, followed by `,"counterpartyType":"Nip","counterpartyId":"1111111111","counterpartyName":"Sprzedawca"}\n`.
  - `LedgerTests.testASalesLineCarriesTheBuyer`: `metadata()` with a buyer, added as `.seller`, for three buyers:

    | Buyer | The line ends with |
    |---|---|
    | `VatUe` / `DE123456789` / `Kunde GmbH` | `"vatAmount":10.03,"counterpartyType":"VatUe","counterpartyId":"DE123456789","counterpartyName":"Kunde GmbH"}\n` |
    | `None`, no value, no name | `"vatAmount":10.03,"counterpartyType":"None"}\n` |
    | `buyer: nil` | `"vatAmount":10.03}\n` |

  - `LedgerTests.testReadsALineWrittenByTheInstalledVersion`: the file holds exactly `PINNED_V1`. After `Ledger.open`:
    - one entry with `counterpartyType == nil` and the amounts 43.6 / 53.63 / 10.03;
    - `has(.buyer, NUMBER)` is true.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement.**
  - `Ledger.add` appends `counterpartyType`, `counterpartyId` and `counterpartyName` after `vatAmount`, each only when non-nil.
  - `Ledger.open` stores the raw bytes of each non-empty line.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` 283.
- [ ] **Step 4: Commit** `feat(core): ledger lines record the counterparty`.

---

### Task 2: Continuous coverage and the one-time backfill

Spec 6.4, 7.6 (state, floor, backfill, cost). Size: large. Verified headlessly: fully (fake queries and `FakeKsef`, exact query counts).

**Files:**
- Modify: `widget/Core/Ledger.swift`, `widget/Core/YearSummary.swift`, `widget/CoreTests/LedgerTests.swift`, `widget/CoreTests/YearSummaryTests.swift`, `widget/CoreTests/RunTests.swift`

**Interfaces:**
- Consumes: Task 1; `walkWindows`, `Query`, `SyncOutcome`, `yearStart`, `warsawYear`, `writeAtomic`.
- Produces:
  ```swift
  final class Ledger {
      static func open(dataDir: URL, currentYear: Int) throws -> Ledger   // replaces open(dataDir:)
      private(set) var since: Int               // state.since ?? inferredSince(entries) ?? currentYear; always written by writeState
      private(set) var counterpartiesAt: String?
      var needsBackfill: Bool                   // counterpartiesAt == nil && some entry has counterpartyType == nil
      func backfillCursor(_ subject: Subject) -> String?
      func lacksCounterparty(_ subject: Subject, _ ksefNumber: String) -> Bool
      /// One atomic rewrite of ledger.jsonl: these entries replace their (subject, ksefNumber) lines; all other lines keep their bytes.
      func enrich(_ entries: [LedgerEntry]) throws
      func writeBackfillCursor(_ subject: Subject, _ value: String) throws
      func writeCounterpartiesAt(_ instant: Date) throws   // also drops `backfill`
  }
  /// Year of the earliest KSeF-number date (<NIP>-<YYYYMMDD>-…), plus one when that date is 31 December; nil without lines.
  func inferredSince(_ entries: [LedgerEntry]) -> Int?
  func syncLedger(_ subject: Subject, ledger: Ledger, query: Query, now: @Sendable () -> Date, log: @Sendable (String) -> Void) async throws -> SyncOutcome
  // `year:` removed: from = checkpoint ?? yearStart(ledger.since); an older checkpoint is never skipped
  func backfillCounterparties(_ subject: Subject, ledger: Ledger, query: Query, now: @Sendable () -> Date, log: @Sendable (String) -> Void) async throws -> SyncOutcome
  // updateLedger keeps its signature and Bool result (true = the live sync completed both subjects)
  ```
  State key order: `Subject2, Subject1, completeAt, since, counterpartiesAt, backfill {Subject2, Subject1}, skipped`, absent keys omitted, `since` a JSON number.

- [ ] **Step 1: Adapt the existing tests.**
  - Every `Ledger.open(dataDir:)` call becomes `Ledger.open(dataDir:currentYear: 2026)` (`YearSummaryTests`, `LedgerTests`).
  - In `testStateKeepsItsKeyOrder` and `testStateWritesSkippedLastAndKeepsItAcrossRewrites`, the expected texts gain `"since":2026` after `completeAt` (or after `Subject1` when there is no `completeAt`).
  - `testResumesFromALaterCheckpointAndSkipsAnEarlierOne` becomes `testTheLiveSyncResumesAtAnOlderCheckpoint`:
    - a checkpoint of `2026-11-20T00:00:00.000Z` → the first `from` is that checkpoint;
    - a state `{"Subject2":"2025-06-01T00:00:00.000Z","since":2025}` → the first `from` is `2025-06-01T00:00:00.000Z`.
  - `RunTests` assertions that compare the whole `ledger-state.json` object gain `since` and `counterpartiesAt`. **No metadata query count in any existing test changes.**
- [ ] **Step 2: Write the failing tests** (`LedgerTests` unless stated). `v1(number, subject, issueDate)` writes a line in the exact v1 format; the fake `queries` helper answers per subject.
  1. `testInfersSince`:
     - KSeF dates `20260315` and `20260102` → 2026;
     - `20251231` alone → 2026;
     - `20250601` → 2025;
     - no lines with `currentYear: 2027` → `since == 2027`;
     - a state with `"since":2024` → 2024, whatever the lines say.
  2. `testTheBackfillEnrichesOldLinesInPlace`: the file holds three lines: v1 line A (`Subject2`, `NUMBER`), v1 line B (`Subject1`, `LATER`), then the v2 line C of `metadata(SKIPPED)` as `.buyer`. The fake lists A (seller `Sprzedawca`) for `Subject2` and B (buyer `Nip` `2222222222` `Nabywca`) for `Subject1`. After `backfillCounterparties` for `.buyer`, then `.seller`:
     - the file has exactly 3 lines, in the same order;
     - line 1 is A's v2 encoding;
     - line 2 ends `"counterpartyType":"Nip","counterpartyId":"2222222222","counterpartyName":"Nabywca"}`;
     - line 3 is byte-identical to before;
     - `backfillCursor` of both subjects equals the HWM;
     - `ledger-state.json`'s `Subject2`/`Subject1` checkpoints and `completeAt` are unchanged.
  3. `testTheBackfillResumesFromItsCursorAfterARateLimit`: a rate limit on the backfill's second window → `.partial("Limit zapytań KSeF — trzeba odczekać 900 s.")`.
     - The cursor is the first window's `to`, and line A, listed in window 1, is enriched.
     - A second `backfillCounterparties` call starts at the cursor.
  4. `testTheBackfillAddsAnInvoiceTheLedgerNeverHad`: the fake lists an unknown `LATER` for `Subject2` → it is appended as a v2 line, and `has(.buyer, LATER)` is true.
  5. `testUpdateLedgerBackfillsOnceThenStops`, with `NOW` = 2026-11-26T08:00:00Z:
     - **Setup.** Two v1 lines; a state with both checkpoints at `HWM` and a `completeAt`.
     - **First `updateLedger`** → true. Queries: 2 live (open windows) + 4 + 4 backfill windows from `2026-01-01T00:00:00+01:00` = **10**. The state has `counterpartiesAt`, no `backfill`, and `since` 2026. Both lines carry `counterpartyType`.
     - **Second call** → 2 queries.
  6. `testAFreshLedgerGetsCounterpartiesAtWithoutABackfill`: an empty folder → `updateLedger` makes 4 + 4 queries (live, from the year's start) and writes `counterpartiesAt`; there is no `backfill` key at any point.
  7. `testABackfillFailureLeavesTheLiveResultAlone`: the legacy folder of test 5, with the backfill's first query answering 429 `Retry-After: 900`:
     - `updateLedger` returns true;
     - `completeAt` is written;
     - a log line is exactly `ledger backfill Subject2 stopped: Limit zapytań KSeF — trzeba odczekać 900 s.`;
     - no `counterpartiesAt`.
  8. `RunTests.testTheFirstRunAfterTheUpdateBackfillsTheLedger`:
     - **Setup.** A folder with a matching `identity.json`, `state.json` `{"checkpoint":"<HWM>"}`, a v1 `ledger.jsonl` for `fakeInvoice(1)` (`Subject2`) and `fakeInvoice(7)` (`Subject1`), and `ledger-state.json` `{"Subject2":"<HWM>","Subject1":"<HWM>","completeAt":"2026-11-26T06:00:00.000Z"}`. The rig lists the same invoices.
     - **Run 1:** status complete; `metadataQueries == 1 + 2 + 4 + 4 = 11`; `ledger.jsonl` has 2 lines, both with `counterpartyType`; the snapshot's `yearSummary` text is `2026 netto · wydatki 100,00 PLN · przychody 700,00 PLN`.
     - **Run 2:** 3 more queries.

  Run `CORE_TESTS` → failures.
- [ ] **Step 3: Implement.**
  - `syncLedger` and `backfillCounterparties` share the per-invoice body. Unknown → `ledgerEntry`, add or skip, as today. In the backfill only, `lacksCounterparty` → collect `ledgerEntry` (a failing one is left as it is). `process` calls `enrich(collected)` once per window. `writeCheckpoint` is the backfill cursor.
  - `updateLedger` order:
    1. open with `warsawYear(now())`;
    2. live `.buyer` then `.seller`, exactly as today (a stop returns false);
    3. `writeCompleteAt(now())`;
    4. if `needsBackfill`: `.buyer` then `.seller`, paced like the live queries; the first partial or error logs `ledger backfill <rawValue> stopped: <reason>` and returns true; after both, `writeCounterpartiesAt(now())`;
    5. else if `counterpartiesAt == nil`: `writeCounterpartiesAt(now())`.

    A failed write after the live sync logs `ledger stopped: …` and still returns true.
  - `yearSummary` opens the ledger with `currentYear: warsawYear(now)`.
- [ ] **Step 4: Verify.** `GREEN`; `KsefCoreTests` 291. `git diff --stat -- widget/CoreTests/Fixtures` → empty.
- [ ] **Step 5: Commit** `feat(core): continuous ledger coverage and a one-time counterparty backfill`.

---

### Task 3: VAT period and ryczałt rate settings

Spec 7.7. Size: medium. Verified headlessly: the settings contract and parsing (offline), plus one settings PNG.

**Files:**
- Modify: `widget/Core/Settings.swift`, `widget/Core/SettingsSave.swift`, `widget/CoreTests/SettingsTests.swift`, `widget/CoreTests/SettingsSaveTests.swift`, `widget/App/SettingsView.swift`, `widget/App/SettingsWindow.swift`, `widget/AppTests/SettingsRenderTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public enum VatPeriod: String, Codable, Sendable { case monthly, quarterly }
  public struct Settings { …; public var vatPeriod: VatPeriod?; public var ryczaltRatePermille: Int? }
  // init gains `vatPeriod: VatPeriod? = nil, ryczaltRatePermille: Int? = nil`; validate rejects a permille outside 1...1000
  /// "" or spaces → nil; "12", "8,5", "8.5", "12 %", "12%" → 120, 85, 85, 120, 120; at most one decimal; 0,1...100.
  public func ryczaltRatePermille(fromText text: String) throws -> Int?
  public func ryczaltRateText(_ permille: Int) -> String      // 120 → "12", 85 → "8,5", 1 → "0,1"
  public struct SettingsDraft { …; public var vatPeriod: VatPeriod; public var ryczaltRate: String }
  // init gains `vatPeriod: VatPeriod = .monthly, ryczaltRate: String = ""`
  struct SettingsForm { …; var vatPeriod: VatPeriod; var ryczaltRate: String }
  ```
  `settings.json` gains `vatPeriod` and `ryczaltRatePermille` after `verified`, each only when non-nil. The error for both parsing and validation is `Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5.`

- [ ] **Step 1: Write the failing tests.**
  1. `SettingsTests.testAFileWrittenByTheInstalledVersionLoadsUnchanged`: the file `{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/KSeF","verified":true}` → loads with `verified == true`, `vatPeriod == nil`, `ryczaltRatePermille == nil`.
  2. `SettingsTests.testSavesTheEstimateKeysOnlyWhenSet`:
     - with both nil, the saved text contains neither `vatPeriod` nor `ryczaltRatePermille`;
     - with `.quarterly` and 85, it contains `"vatPeriod"` after `"verified"` and `"ryczaltRatePermille"` after that, and round-trips equal.
  3. `SettingsTests.testRejectsAnInvalidEstimateSetting`: a file with `"ryczaltRatePermille":0`, one with `1001`, and one with `"vatPeriod":"yearly"` → each throws a message starting `Uszkodzony plik ustawień`. The first two end with `Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5.`
  4. `SettingsTests.testParsesTheRateField`:
     - `""` and `"  "` → nil;
     - `"12"` → 120, `"8,5"` → 85, `"8.5"` → 85, `"12 %"` → 120, `"12%"` → 120, `" 0,1 "` → 1, `"100"` → 1000;
     - these throw the pinned message: `"0"`, `"100,1"`, `"8,55"`, `"abc"`, `"-5"`, `"１２"`, `"12,"`;
     - `ryczaltRateText` gives 120 → `12`, 85 → `8,5`, 1 → `0,1`.
  5. `SettingsSaveTests.testCarriesTheEstimateSettingsAndKeepsVerified`:
     - **Setup.** Previous settings verified, the same NIP and environment, stored credentials present.
     - A draft with `.quarterly` and `"8,5"` → the result is verified, `.quarterly`, 85, and the file loads equal.
     - A draft with `"abc"` → throws the pinned message, and the file is unchanged.
  6. `SettingsRenderTests.testRenderEstimates` → `settings-estimates` (`stored: true`, `.quarterly`, `"8,5"`). The helper `form(...)` gains `vatPeriod: VatPeriod = .monthly, ryczaltRate: String = ""`.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement.**
  - **`saveSettings`** parses `draft.ryczaltRate` first, then builds `Settings` with both fields. The `verified` rule is unchanged.
  - **`SettingsView`**: two rows after **Folder faktur**:
    - `Rozliczenie VAT`: segmented `Picker` with `Text("Miesięcznie").tag(VatPeriod.monthly)` and `Text("Kwartalnie").tag(VatPeriod.quarterly)`, `.fixedSize()`;
    - `Stawka ryczałtu (%)`: `TextField("", text: $form.ryczaltRate)` 80 pt wide, with the caption (`.caption`, `.secondary`) `Do szacunku w oknie Podsumowanie. Przy kilku stawkach wpisz główną — wynik będzie przybliżony.`
  - **`SettingsWindow`**:
    - `makeForm` sets `vatPeriod: settings?.vatPeriod ?? .monthly` and `ryczaltRate: settings?.ryczaltRatePermille.map(ryczaltRateText) ?? ""`;
    - `save()` passes both to the draft.
- [ ] **Step 3: Verify and render.** `GREEN`; `KsefCoreTests` 296, `KsefAppTests` 21. Render with `TEST_RUNNER_SETTINGS_RENDER_DIR` and open `settings-estimates.png` plus one earlier settings PNG: the new rows are aligned with the others, and the caption wraps.
- [ ] **Step 4: Commit** `feat: VAT period and ryczałt rate settings`.

---

### Task 4: Summary content — notices, years, month table, top lists

Spec 7.9. Size: large. Verified headlessly: fully (ledger folders built through `Ledger`).

**Files:**
- Create: `widget/Core/Summary.swift`, `widget/CoreTests/SummaryTests.swift`

**Interfaces:**
- Consumes: `Ledger`, `LedgerEntry`, `grosze`, `formatAmount`, `formatTotals`, `warsawStamp`, `warsawDay`, `yearStart`, `checkDataFolder`, `errorMessage`, `Settings`.
- Produces:
  ```swift
  public enum SummaryTone: Sendable { case secondary, warning, error }
  public struct SummaryNotice: Equatable, Sendable { public let text: String; public let tone: SummaryTone }
  public struct MonthRow: Equatable, Sendable, Identifiable {
      public var id: String { label }
      public let label: String; public let expenses: [String]; public let incomes: [String]
      public let inputVat: String; public let outputVat: String; public let difference: String
  }
  public struct PartyRow: Equatable, Sendable, Identifiable { public let id: String; public let name: String; public let amount: String; public let invoices: String }
  public struct YearContent: Equatable, Sendable, Identifiable {
      public var id: Int { year }
      public let year: Int; public let months: [MonthRow]; public let total: MonthRow
      public let suppliers: [PartyRow]; public let clients: [PartyRow]; public let partiesNote: String?
  }
  public struct SummaryContent: Equatable, Sendable {
      public let notices: [SummaryNotice]
      public let estimates: [EstimateCard]   // Task 5; [] in this task
      public let years: [YearContent]        // current year first; [] when pending or unavailable
  }
  public func loadSummary(settings: Settings, now: Date) -> SummaryContent
  func invoicesLabel(_ n: Int) -> String   // "1 faktura", "2 faktury", "5 faktur", "12 faktur", "22 faktury"
  ```
  For this task, declare `public struct EstimateCard: Equatable, Sendable, Identifiable { public let id: String; public let title: String; public let lines: [String]; public let notes: [String] }` with nothing producing it yet. Task 5 fills it.

- [ ] **Step 1: Write the failing tests.**
  - **Setup.** `NOW = instant("2026-12-15T10:00:00Z")`. Settings: `dataDir` is a temp folder, NIP `5265877635`, environment `.test`. Entries go in with `Ledger.add(LedgerEntry(...))`. Unless a test says otherwise, `writeCompleteAt(instant("2026-12-15T09:00:00Z"))` and `writeCounterpartiesAt(...)`. `nbsp = "\u{a0}"`.
  1. `testMonthTable`. Entries:

     | Subject | Type | issueDate | Currency | Net | VAT |
     |---|---|---|---|---|---|
     | `Subject2` | `Vat` | 2026-01-10 | PLN | 100 | 23 |
     | `Subject2` | `Kor` | 2026-01-20 | PLN | -10 | -2.3 |
     | `Subject1` | `Vat` | 2026-03-05 | PLN | 1000 | 230 |
     | `Subject1` | `Vat` | 2026-03-06 | EUR | 100 | 98.42 |
     | `Subject2` | `Vat` | 2026-12-01 | USD | 50 | 0 |
     | `Subject2` | `Vat` | 2025-12-31 | PLN | 999 | 229.77 |

     Expected for year 2026 (the first `years` element):
     - `months.map(\.label)` is `Styczeń … Grudzień` (12).
     - `Styczeń`: expenses `["90,00 PLN"]`, incomes `["0,00 PLN"]`, inputVat `"20,70 PLN"`, outputVat `"0,00 PLN"`, difference `formatAmount(-20.7, "PLN")`.
     - `Marzec`: incomes `["1000,00 PLN", "+ 100,00 EUR"]`, outputVat `"328,42 PLN"`, difference `"328,42 PLN"`.
     - `Grudzień`: expenses `["0,00 PLN", "+ 50,00 USD"]`.
     - `total` (label `Razem`): expenses `["90,00 PLN", "+ 50,00 USD"]`, incomes `["1000,00 PLN", "+ 100,00 EUR"]`, inputVat `"20,70 PLN"`, outputVat `"328,42 PLN"`, difference `"307,72 PLN"`.
  2. `testMonthsStopAtTheCurrentMonth`: `now` 2026-03-15T10:00:00Z (`completeAt` the same day) → `Styczeń, Luty, Marzec`.
  3. `testTopListsRankByPlnNet`. `Subject2` lines (counterparty `Nip` unless stated):

     | Id | Name | Net |
     |---|---|---|
     | `2222222222` | `Beta stara` | 200 PLN |
     | `2222222222` | `Beta Sp. z o.o.` | 300 PLN |
     | `1111111111` | `Alfa` | 300 PLN |
     | `3333333333` | (none) | 40 PLN |
     | `4444444444` | `Delta` | 1000 EUR |
     | `5555555555` | `Zero` | 100 PLN |
     | `5555555555` | `Zero` | -100 PLN |
     | a v1 line (no counterparty) | | 50 PLN |

     `suppliers` is exactly:

     | name | amount | invoices |
     |---|---|---|
     | `Beta Sp. z o.o.` | `500,00 PLN` | `2 faktury` |
     | `Alfa` | `300,00 PLN` | `1 faktura` |
     | `Kontrahent nieznany` | `50,00 PLN` | `1 faktura` |
     | `NIP 3333333333` | `40,00 PLN` | `1 faktura` |
     | `Delta` | `0,00 PLN + 1000,00 EUR` | `1 faktura` |

     `Subject1` lines:

     | Type | Id | Name | Net |
     |---|---|---|---|
     | `VatUe` | `DE123` | (none) | 30 |
     | `Other` | `X1` | (none) | 20 |
     | `None` | (none) | `Jan` | 10 |
     | `None` | (none) | `Anna` | 10 |

     `clients` names: `VAT UE DE123` (30), then `Nabywcy bez identyfikatora` (`20,00 PLN`, `2 faktury`) and `Identyfikator X1` (20), ordered by label for the tie: `Identyfikator X1`, then `Nabywcy bez identyfikatora`.
  4. `testTopListsStopAtFive`: six suppliers with 60, 50, 40, 30, 20 and 10 PLN → five rows; the one with 10 is left out.
  5. `testYearsAndCoverage`: a state with `"since":2025` and lines in 2025 → `years.map(\.year) == [2026, 2025]`, and 2025 has 12 months; `since` 2026 → `[2026]`.
  6. `testNotices`:
     - no `completeAt` → `notices == [("Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.", .warning)]` and `years == []`;
     - a `completeAt` of `2025-12-31T10:00:00Z` (before this year) → the same;
     - with `completeAt` set → `[("Stan na 15.12 10:00", .secondary)]`;
     - plus two skipped invoices → the second notice is `("Pominięte faktury z nieprawidłowymi metadanymi: 2 (nie są wliczone).", .warning)`;
     - line 3 corrupt → `[("Podsumowanie niedostępne: Uszkodzony plik ledger.jsonl, linia 3", .error)]` and `years == []`.
  7. `testAnotherIdentityIsRefused`: an `identity.json` of NIP `1111111111`, environment `test` → a single `.error` notice whose text is `"Podsumowanie niedostępne: "` + the existing `checkDataFolder` message. The folder's files are unchanged.
  8. `testPartiesNoteWhileTheBackfillIsPending`: `counterpartiesAt` absent → each year's `partiesNote == "Kontrahenci są uzupełniani po aktualizacji — listy mogą być niepełne do końca pierwszego pobrania."`; when present → nil.
  9. `testHostileNamesStayVerbatim`: name `"**x** [y](https://e.example)\u{202E}abc"` → `PartyRow.name` identical.
  10. `testInvoicesLabel`: 1, 2, 4, 5, 12, 22, 25 → `faktura`, `faktury`, `faktury`, `faktur`, `faktur`, `faktury`, `faktur`.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement `Summary.swift`.**
  - **Folder.** `checkDataFolder` first; a throw gives the error notice.
  - **Ledger.** `Ledger.open(dataDir:currentYear: warsawYear(now))`.
  - **Pending.** Pending iff `completeAt` is nil or earlier than `yearStart(current year)`.
  - **Years.** The current year, plus `current - 1` when `since <= current - 1`.
  - **Months.** `Styczeń, Luty, Marzec, Kwiecień, Maj, Czerwiec, Lipiec, Sierpień, Wrzesień, Październik, Listopad, Grudzień`. A net cell is `[formatAmount(PLN)]` plus `"+ " + formatAmount(sum, code)` for each other currency with a non-zero sum, codes ascending.
  - **Parties.**
    - Group key: `"<type> <id>"` when `id` is non-nil and `type != "None"`; `"none"` when `id` is nil or `type == "None"`; `"unknown"` without a counterparty.
    - Label: the last non-empty name in file order, else the pinned fallback (`NIP …`, `VAT UE …`, `Identyfikator …`, `Nabywcy bez identyfikatora`, `Kontrahent nieznany`).
    - Sort by PLN sum descending, then label. Drop groups whose sums are all zero, and keep the top 5.
    - Amount: `formatTotals`.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` 306.
- [ ] **Step 4: Commit** `feat(core): month table and top counterparties for the summary window`.

---

### Task 5: VAT and ryczałt estimates

Spec 5.4, 7.10. Size: medium. Verified headlessly: fully.

**Files:**
- Modify: `widget/Core/Summary.swift`, `widget/CoreTests/SummaryTests.swift`

**Interfaces:**
- Consumes: Task 3's `VatPeriod`, `ryczaltRateText`, and `Settings.ryczaltRatePermille`; Task 4.
- Produces: `loadSummary` fills `estimates` with two `EstimateCard`s: the current period, then the previous one. It is empty while pending or unavailable. Also `public let summaryDisclaimer: String`, the spec 7.10 text verbatim:

  ```
  To szacunek, nie rozliczenie podatkowe. Liczony tylko z faktur w KSeF, według miesiąca wystawienia faktury — VAT i przychód mogą należeć do innego miesiąca (np. gdy fakturę wystawiasz po wykonaniu usługi), a VAT naliczony można odliczyć także później. Nie uwzględnia sprzedaży zaewidencjonowanej tylko na kasie fiskalnej, zakupów spoza KSeF (np. z zagranicy), ograniczeń w odliczaniu VAT (np. 50% przy samochodach), składek ZUS i zdrowotnej ani innych odliczeń. VAT obejmuje faktury w walutach obcych (KSeF podaje VAT w złotych); ryczałt liczony jest tylko z faktur w złotych. Ryczałt liczony za ten sam okres co VAT i według jednej stawki — przy kilku stawkach to przybliżenie. Sprawdź kwoty w swojej ewidencji lub u księgowej.
  ```

- [ ] **Step 1: Write the failing tests** (`NOW` 2026-12-15T10:00:00Z, monthly, permille 120 unless stated):
  1. `testMonthlyCards`. Entries:

     | Subject | Month | Currency | Net | VAT |
     |---|---|---|---|---|
     | `Subject1` | December | PLN | 10000 | 2300 |
     | `Subject1` | December | EUR | 1000 | 984.2 |
     | `Subject2` | December | PLN | 1000 | 230 |
     | `Subject1` | November | PLN | 5000 | 1150 |

     `estimates` is exactly:

     | title | lines | notes |
     |---|---|---|
     | `Grudzień 2026 (okres trwa)` | `VAT należny 3284,20 PLN − VAT naliczony 230,00 PLN = do zapłaty 3054,20 PLN`; `Ryczałt 12%: przychód netto 10\u{a0}000,00 PLN × 12% = 1200,00 PLN` | `Pominięte w ryczałcie: 1 faktura w innych walutach (1000,00 EUR)` |
     | `Listopad 2026` | `VAT należny 1150,00 PLN − VAT naliczony 0,00 PLN = do zapłaty 1150,00 PLN`; `Ryczałt 12%: przychód netto 5000,00 PLN × 12% = 600,00 PLN` | (none) |

  2. `testQuarterlyCards`: `.quarterly`. Titles are `IV kwartał 2026 (okres trwa)` and `III kwartał 2026`; sums cover October–December and July–September (a `Subject1` line in October and one in September land in the right card).
  3. `testASurplusAndAHalfRate`:
     - input VAT 330 and output VAT 230 in December → `… = nadwyżka naliczonego 100,00 PLN`;
     - permille 85 with P = 333.33 → `Ryczałt 8,5%: przychód netto 333,33 PLN × 8,5% = 28,33 PLN`;
     - P = 1.00 → `= 0,09 PLN` (half away from zero);
     - P negative (a `Kor` exceeding sales) → the line ends `= 0,00 PLN`.
  4. `testNoRate`: permille nil → line 2 is `Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.`
  5. `testAdvanceNote`: one `Zal` and one `Roz` in December → the notes include `W tym okresie są faktury zaliczkowe lub rozliczeniowe (2) — kwoty mogą być policzone podwójnie.`
  6. `testForeignNoteJoinsCurrencies`: EUR 1000 and USD 99 incomes in December → `Pominięte w ryczałcie: 2 faktury w innych walutach (1000,00 EUR + 99,00 USD)`.
  7. `testPreviousPeriodBeforeCoverage`: `NOW` 2027-01-10T10:00:00Z with `completeAt` that day.
     - With `since` 2027 → the previous card is `Grudzień 2026`, with `lines == ["Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia 2027."]` and `notes == []`.
     - With `since` 2026 and a December 2026 `Subject1` PLN line → a normal card.
  8. `testNoEstimatesWhilePending`: no `completeAt` → `estimates == []`.
  9. `testDisclaimerIsPinned`: `summaryDisclaimer` equals the text above.

  Run `CORE_TESTS` → failures.
- [ ] **Step 2: Implement.**
  - **Period.** The month of `warsawDay(now)`, or its quarter (`(m - 1) / 3 + 1`). The previous period wraps into the previous year.
  - **Membership.** `issueDate` prefix `YYYY-MM` for the period's months.
  - **VAT.** A = Σ `grosze(vatAmount)` of `Subject1`; B = the same for `Subject2` (all currencies).
  - **Ryczałt.** P = Σ `grosze(netAmount)` of `Subject1` in PLN. `T = max(0, (P * permille + 500) / 1000)` for P > 0, else 0.
  - **Quarter titles.** Roman `I`–`IV`.
  - **Coverage.** The coverage card applies when the period's first day is earlier than `since`-01-01.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` 315.
- [ ] **Step 4: Commit** `feat(core): VAT and ryczałt estimates for the current and previous period`.

---

### Task 6: The Podsumowanie window and its menu item

Spec 7.9–7.12. Size: medium. Verified headlessly:
- PNG renders of realistic and hostile content, light and dark, plus the pending and unavailable states;
- the shell compiles inside `KsefAppTests`.

Left for the owner: the real window and the menu item.

**Files:**
- Create: `widget/App/SummaryView.swift`, `widget/App/SummaryWindow.swift`, `widget/AppTests/SummaryRenderTests.swift`
- Modify: `widget/App/StatusMenu.swift`, `widget/App/AppDelegate.swift`

**Interfaces:**
- Consumes: `loadSummary`, `SummaryContent` and its parts, `summaryDisclaimer` (Tasks 4–5); `RunGate.isRunning`; `AppModel.settingsState`.
- Produces:
  ```swift
  struct SummaryBody: View { let content: SummaryContent?; let loadingText: String? }   // the whole stack, 760 pt wide; rendered by tests
  struct SummaryView: View { … }   // ScrollView { SummaryBody }
  @MainActor final class SummaryWindowController {
      init(app: AppModel)
      func show()              // loads unless a run is in progress
      func reloadIfVisible()   // called after every run ends
  }
  struct MenuContent { …; let canOpenSummary: Bool }   // settingsState.settings != nil
  StatusMenu.init(…, openSummary: @escaping () -> Void)
  ```

- [ ] **Step 1: Write the failing renders.** `SummaryRenderTests` follows `SettingsRenderTests`: a never-shown window hosting `SummaryBody`, `fittingSize`, `SETTINGS_RENDER_DIR`, skipped without it.
  - **Content.** Each test writes `ledger.jsonl` and `ledger-state.json` as text into a temp folder (`KsefAppTests` imports `KsefCore` without `@testable`), then calls `loadSummary(settings: Settings(nip: "5265877635", environment: .test, startDate: "2026-01-01", dataDir: <temp>, verified: true, vatPeriod: …, ryczaltRatePermille: …), now: <instant>)`.
  - **Renders:**
    1. `summary-realistic` and `summary-realistic-dark`:
       - about 30 v2 lines across 2025 and 2026, `"since":2025`, monthly, permille 120;
       - real-looking supplier names (`Orange Polska S.A.`, `Hetzner Online GmbH` in EUR, `Allegro.pl sp. z o.o.`) and two clients;
       - one correction; `completeAt` and `counterpartiesAt` set; `now` 2026-12-15T10:00:00Z.
    2. `summary-hostile` and `summary-hostile-dark`:
       - names `**Evil** [x](https://e.example)`, `"\u{202E}LTR override"`, a 200-character name, and a name with `\n`;
       - amounts `1234567.89`, and three currencies in one month;
       - quarterly, no rate, `counterpartiesAt` absent (the parties note shows), one skipped invoice.
    3. `summary-pending`: no `completeAt`.
    4. `summary-unavailable`: line 2 corrupt.

  Run `APP_TESTS` → compile failure.
- [ ] **Step 2: Implement `SummaryView.swift`.** Every dynamic string is `Text(verbatim:)`. `SummaryBody` is a `VStack(alignment: .leading)`, top to bottom:
  1. **Loading text**, when set; then nothing else.
  2. **Notices**: `.secondary`, `.orange` or `.red` by tone.
  3. **Estimates**, when not empty:
     - heading `Szacunek podatków`;
     - one `GroupBox` per card: the title in `.headline`, then each line, then the notes in `.caption` `.orange`;
     - `summaryDisclaimer` in `.caption` `.secondary`, `.fixedSize(horizontal: false, vertical: true)`.
  4. **Year picker**: a segmented `Picker` of the years, only when there are two.
  5. **Month table**: a `Grid` with the headers `Miesiąc`, `Wydatki netto`, `Przychody netto`, `VAT naliczony`, `VAT należny`, `Różnica`. Each net cell is a `VStack` whose lines after the first are `.caption` `.secondary`. Amounts use `.monospacedDigit()`, trailing alignment, and the `Razem` row in bold. The caption follows: `Netto w złotych; kwoty w innych walutach pod kwotą w złotych, bez przeliczania. VAT w złotych dla wszystkich faktur. Różnica = VAT należny − VAT naliczony.`
  6. **Top lists**: two columns, `Najwięksi dostawcy` and `Najwięksi klienci`. Rows show name (one line, `.truncationMode(.tail)`, `.help`), amount and count. `Brak faktur.` when empty; the `partiesNote` in `.caption` `.orange`.

  Width 760 pt, padding 20, `.background(.background)`.
- [ ] **Step 3: Implement the window and the menu.**
  - **`SummaryWindowController`**:
    - an `NSWindow` titled `Podsumowanie KSeF`, `[.titled, .closable, .resizable]`, content size 800×720, `isReleasedWhenClosed = false`, hosting `SummaryView` through an `@Observable` model;
    - `show()`: while `app.gate.isRunning`, it shows `Trwa pobieranie — podsumowanie odświeży się po jego zakończeniu.`; otherwise it loads `loadSummary(settings:now: Date())` for `app.settingsState.settings`;
    - `reloadIfVisible()` loads again when the window is visible.
  - **`StatusMenu`**: the item `Podsumowanie…` right after **Pobierz teraz**, `isEnabled = content.canOpenSummary`.
  - **`AppDelegate`**: creates the controller and wires `openSummary`. At the end of `fetch(_:)`'s task, after `refreshIcon()`, it calls `summaryWindow?.reloadIfVisible()`.
- [ ] **Step 4: Verify and render.** `mkdir -p widget/build/renders`, then `TEST_RUNNER_SETTINGS_RENDER_DIR="$PWD/widget/build/renders"` + `APP_TESTS` → `** TEST SUCCEEDED **`, `KsefAppTests` 27. Open all six PNGs and check:
  - nothing overlaps or is clipped;
  - the hostile names stay on one line, truncated, with the right-to-left override confined to its own cell;
  - the amounts line up;
  - the disclaimer is fully visible;
  - dark mode is legible.

  If the realistic table does not fit 760 pt, report it with the PNG instead of shrinking fonts. `GREEN`.
- [ ] **Step 5: Commit** `feat(app): Podsumowanie window with month table, top counterparties and estimates`. List the PNG paths.

---

### Task 7: Counterparties on KSeF TEST

Spec 5.1 (UNCONFIRMED buyer shapes). Size: medium. Network: check the time window and the hourly limits before each run. Verified on TEST: the counterparty fields on both sides; the `VatUe` and `None` shapes.

**Files:**
- Create: `widget/E2ETests/Fixtures/fa3-invoice-eu-buyer.xml`, `widget/E2ETests/Fixtures/fa3-invoice-no-buyer-id.xml`
- Modify: `widget/E2ETests/FetchE2ETests.swift`, `widget/E2ETests/SummaryProbeE2ETests.swift`

- [ ] **Step 1: Extend `FetchE2ETests.assertLedgerLine`** with the expected counterparty:
  - the buyer's line: `counterpartyType` `Nip`, `counterpartyId` the seller's NIP, `counterpartyName` `Sprzedawca Testowy Sp. z o.o.`;
  - the seller's line: `Nip`, the buyer's NIP, `Nabywca Testowy`.

  Both folders' `ledger-state.json` have `counterpartiesAt` and no `backfill`. The query budget is unchanged: a fresh ledger has no backfill.
- [ ] **Step 2: Write the two templates** as copies of `fa3-invoice.xml` in which only `Podmiot2/DaneIdentyfikacyjne` changes:
  - `fa3-invoice-eu-buyer.xml`: `<KodUE>DE</KodUE><NrVatUE>123456789</NrVatUE><Nazwa>Kunde Testowy GmbH</Nazwa>`;
  - `fa3-invoice-no-buyer-id.xml`: `<BrakID>1</BrakID><Nazwa>Jan Testowy</Nazwa>`.

  Keep every other element of the template unchanged.
- [ ] **Step 3: Extend the probe.**
  - The seller also sends both new templates, so five invoices in total. The attempts wait until the seller's `ledger.jsonl` has 5 `Subject1` lines.
  - Print `counterpartyType`, `counterpartyId` and `counterpartyName` of every line.
  - Assert type `VatUe` with name `Kunde Testowy GmbH`, and type `None` with name `Jan Testowy`. Do not assert the `VatUe` value or the `None` id: print them.
- [ ] **Step 4: Run on TEST**, each command once:
  - `E2E_BUILD`;
  - `xcodebuild … -scheme KsefE2ETests test -only-testing:KsefE2ETests/FetchE2ETests` → `** TEST SUCCEEDED **`;
  - `… -only-testing:KsefE2ETests/SummaryProbeE2ETests` → `** TEST SUCCEEDED **`.

  If TEST rejects a new template:
  - fix it once from the rejection text and rerun once (not within the same hour as two earlier runs);
  - if it is still rejected, remove that template and its assertions, and report KSeF's exact rejection.
- [ ] **Step 5: Commit** `test(e2e): counterparties on both sides and the EU and no-ID buyer shapes`. Report the printed `VatUe` value and `None` id to the orchestrator: they settle spec 5.1.

---

### Task 8: Docs and the single app build

Spec 10, 11. Size: small. Verified headlessly: one ad-hoc build, its checks and the `pluginkit` filter.

**Files:**
- Modify: `README.md`, `AGENTS.md`

- [ ] **Step 1: README.**
  - **Set up:** the two new fields, with their copy and meaning, and the single-rate approximation.
  - **New section "Podsumowanie"** after "Desktop widget":
    - what the window shows, with the exact headings and the notice states of spec 7.9;
    - the estimates with the spec 7.10 rules and the full disclaimer quoted;
    - that it reads only local data;
    - that the previous year appears when the ledger covers it.
  - **Running:** the first run after this update uses up to 11 metadata queries (13 from 27 December and in January) to add counterparties to the existing ledger once, then 3 per idle run as before. A limit only pauses that step.
  - **Where things live:** `ledger.jsonl` lines gain `counterpartyType`, `counterpartyId` and `counterpartyName`; `ledger-state.json` gains `since`, `counterpartiesAt` and, while it runs, `backfill`.
  - **Troubleshooting:** deleting both ledger files now rebuilds from 1 January of the **current** year only; the previous year is then no longer shown.
  - **New section "After updating to the summary window"**: spec 10, items 4–6, and the questions of spec 11 as "Worth checking".
  - Add the new spec to the design links.
- [ ] **Step 2: AGENTS.md.** First paragraph: one sentence on the **Podsumowanie** window and estimates. "State": the new ledger keys.
- [ ] **Step 3: Pre-build checks.**
  - `git status --short` → only `README.md` and `AGENTS.md`.
  - `git grep -n <your login name>` → nothing; `git grep -nE "DEVELOPMENT_TEAM|Developer ID Application:"` → nothing.
  - The import check prints the four modules.
  - `GREEN`: `KsefCoreTests` 315, `KsefWidgetTests` 53, `KsefAppTests` 27.
- [ ] **Step 4: Build the app, once.** Run `scripts/build-app.sh` (no arguments) and read the whole output. Expect:
  - no warnings in `widget/` sources;
  - `hardened runtime present and no get-task-allow in the app and the extension`;
  - a designated requirement with `cdhash`;
  - `built … (not installed)`.

  Then run the two `pluginkit` checks. Do not open, launch or copy the app.
- [ ] **Step 5: Commit** `docs: summary window, estimates, ledger counterparties and owner checks`.

---

## Done when

- `KsefCoreTests` 315, `KsefWidgetTests` 53 and `KsefAppTests` 27 pass offline. `KsefE2ETests` compiles. `FetchE2ETests` and the probe passed once on TEST, or a template's rejection was reported.
- The settings PNG (Task 3) and the six summary PNGs (Task 6) were looked at, and their paths reported.
- `widget/CoreTests/Fixtures/` is unchanged.
- The app was built exactly once (Task 8), not installed and not launched. The filtered `pluginkit` check prints `0`.
- `git status` is clean, and nothing personal is tracked.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after `scripts/build-app.sh --install` (spec 10, 11) |
|---|---|---|
| 1–2 | line format, legacy decoding, backfill in place, resumption, exact query counts | the first run completes the backfill (no "uzupełniani" note), and only the two ledger files changed (item 4) |
| 3 | settings contract, parsing, render | they set their period and rate (questions 1–2) |
| 4–5 | every pinned string and sum, coverage, foreign currency, corrections | the month table and top lists match their records (item 5); the estimates are plausible for a closed period (item 6) |
| 6 | renders, light and dark, hostile data | the real window, its resizing and the menu item |
| 7 | both sides and buyer shapes on TEST | PROD counterparty data (item 5) |
| 8 | docs, one ad-hoc build | — |
