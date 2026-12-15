# KSeF Safety Foundation Implementation Plan (PR 0)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Three safety fixes before any feature, installable by the owner before 31 December 2026:
- the year ledger keeps the old year's last invoices across New Year (P4);
- every invoice saved to the index is announced at least once, also when the app quits mid-run (P1);
- persisted formats can gain fields without making the owner's files unreadable (P2).

**Architecture:**
- **Ledger floor.** One change to `syncLedger`'s start rule, with an explicit rebuild year for later use.
- **Announce mark.** A small private file in the app folder records how many index entries were announced. `run()` announces the ones beyond it together with the run's new invoices.
- **Quit.** A stop signal checked at invoice boundaries lets the app quit within 8 seconds after announcing.
- **Schema safety.** Frozen fixtures of today's real file shapes, unknown-key and round-trip tests, and `saveSettings` starting from the previous settings.

All logic is in `KsefCore`, test-first. The app shell gains only `applicationShouldTerminate` and the wiring.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen (`/opt/homebrew/bin/xcodegen`), XCTest, Foundation, AppKit; macOS 14.0 on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md`. Read sections 1–5 (especially 5.3 and 5.5), 6.1 and 7.1–7.3 first. ADRs: ADR-0014 (announce), ADR-0015 (schema evolution), ADR-0016 (ledger across the year boundary), and ADR-0013 for context. Never edit ADR-0001…0013.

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

  Work only in the worktree and on the branch the orchestrator gives you for PR 0.
- **Never launch, quit, kill or signal the app.** Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity or `DEVELOPMENT_TEAM`. Never show a real notification.
- **Building.** The test bundles (`KsefCoreTests`, `KsefWidgetTests`, `KsefAppTests`, `KsefE2ETests`) may be built and run freely. **Build the app exactly once**, in Task 5 Step 4, with `scripts/build-app.sh` and no arguments. Never build `-scheme KsefWidget` or `-scheme SnapshotProbe` anywhere else.
- **Network.** None in this plan. The E2E bundle is only compiled.
- **After Task 5's build**, run `pluginkit -m -v -p com.apple.widgetkit-extension | grep -c "/widget/build/"`. It must print `0`. First check that `… | grep -c "/Contents/PlugIns/"` prints more than `0`; if not, say the check proves nothing.

**Repository and git:**
- Never push or touch `main`. Run one `git` command per shell call: no heredocs, no `&&` chains with git.
- Commit with `git commit -F <message file outside the worktree>`, ending with the attribution lines your harness provides.
- The repository is public. Nothing personal goes into tracked files or commit messages: no real name, e-mail, owner NIP, Team ID, signing identity, home-directory path, or names of other apps; write `~/…`. Before each commit, run `git grep -n <your login name>` (typed literally) → no output.
- Do not edit `docs/superpowers/specs/*`, other plans or `docs/adr/*`. The files in `widget/CoreTests/Fixtures/` that exist today are frozen: never regenerate or edit them. Task 2 adds one new frozen file, written once.

**Coding guidelines (every task):**
1. Think first.
2. Simplicity: minimum code; no speculative flexibility.
3. Surgical changes; match the existing style.
4. Every task ends in a verifiable check.
5. Comments: code that needs none. A comment is a tool directive, or one or two lines saying what the code cannot show.

**Swift and build:**
- No third-party packages. `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto` (`grep -rhoE "^import [A-Za-z0-9]+" widget/Core | sort -u`).
- Regenerate after adding a file or editing `widget/project.yml`: `xcodegen generate --spec widget/project.yml --project widget`.
- Commands (all with `-project widget/KsefWidget.xcodeproj -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build`):

  | Name | Command |
  |---|---|
  | `CORE_TESTS` | `xcodebuild … -scheme KsefCoreTests test` |
  | `WIDGET_TESTS` | `… -scheme KsefWidgetTests test` |
  | `APP_TESTS` | `… -scheme KsefAppTests test` |
  | `E2E_BUILD` | `… -scheme KsefE2ETests build-for-testing` |

  `GREEN` means the three test schemes print `** TEST SUCCEEDED **` and `E2E_BUILD` prints `** TEST BUILD SUCCEEDED **`. Every commit is preceded by `GREEN`.
- Test counts today: `KsefCoreTests` 260, `KsefWidgetTests` 46, `KsefAppTests` 7, `KsefE2ETests` 4. Each task states the count after it. Report what `xcodebuild` prints.

**Copy (Polish, pinned; English for code, comments, docs and logs):**
- Quit stop reason: `Pobieranie przerwane przy zamykaniu aplikacji.`
- The resulting partial notification: title `KSeF: pobrano częściowo (N)`, body `Pobieranie przerwane przy zamykaniu aplikacji. Reszta przy następnym uruchomieniu.` (the existing `formatNotification` rule).
- Log lines:
  - `announce mark reset to <n>`;
  - `could not save the announce mark: <error>`;
  - `ledger stopped: quit`;
  - `quit requested during a run`;
  - `quit after waiting <s> s for the run`.
- The announce mark `announced.json` (app folder): `{"dataDir":"<absolute path>","indexLines":<n>}\n`, compact, 0600.

## Review Focus

1. **The owner's first run after installing PR 0** (no mark yet, a full index) announces nothing old and writes the baseline. Test: Task 3 (`testAFirstRunWithoutAMarkAnnouncesNothingOld`).
2. **A quit while a run waits on a rate limit or the network** still quits within 8 seconds; what was saved is announced by the next run. Test: the mark tests of Task 3, plus the owner's check (spec 10, item 2). The shell's wait is compiled by `KsefAppTests` (Task 4).
3. **New Year:** an invoice stored at 23:30 Warsaw time on 31 December is recorded by the first run of 1 January. Test: Task 1 (`testResumesFromAPreviousYearCheckpointAfterNewYear`).
4. **A settings file written by the installed version** keeps loading with `verified` intact after later field additions. Tests: Task 2 (`testTodaysShapesLoad`, plus the mutation check in its Step 4).
5. **A file carrying an unknown key** (written by a newer build, read after a rollback) still loads. Test: Task 2 (`testUnknownKeysAreIgnored`).

---

## File structure

```
widget/
  project.yml                     # T4: KsefAppTests compiles App/ (except main.swift) and Shared/KsefLink.swift
  Core/
    Ledger.swift                  # T1: start rule, floorYear; T4: stop check in updateLedger
    SettingsSave.swift            # T2: start from previous
    Announce.swift                # T3 NEW: AnnounceMark, read/write, InvoiceMetadata(IndexEntry)
    Store.swift                   # T3: entries at open, indexCount
    AppPaths.swift                # T3: announceMark
    Run.swift                     # T3: announce unannounced, write the mark; T4: stopRequested
    Sync.swift                    # T4: stop at the invoice boundary
    Schedule.swift                # T4: StopSignal
  App/AppDelegate.swift AppModel.swift   # T4: applicationShouldTerminate, wiring
  CoreTests/
    LedgerTests.swift             # T1 (the ledger's quit stop is tested in RunTests, T4)
    Fixtures/shapes-2026-12.json  # T2 NEW (frozen once written)
    Fixtures/README.md            # T2
    ShapeTests.swift              # T2 NEW
    SettingsSaveTests.swift       # T2
    AnnounceTests.swift           # T3 NEW
    RunTests.swift                # T3, T4
    SyncTests.swift               # T4
README.md, AGENTS.md              # T2 (rules), T5
```

---

### Task 1: The ledger resumes across the year boundary (P4)

Spec 7.1, ADR-0016. Size: small. Verified headlessly: fully.

**Files:**
- Modify: `widget/Core/Ledger.swift`, `widget/CoreTests/LedgerTests.swift`

**Interfaces:**
- Produces:
  ```swift
  /// Starts at the checkpoint when it is at or after yearStart(min(year - 1, floorYear ?? year)), else at yearStart(floorYear ?? year).
  func syncLedger(
      _ subject: Subject, ledger: Ledger, query: Query, year: Int, floorYear: Int? = nil,
      now: @Sendable () -> Date, log: @Sendable (String) -> Void
  ) async throws -> SyncOutcome
  func updateLedger(
      dataDir: URL, query: (Subject) -> Query, now: @escaping @Sendable () -> Date,
      sleep: @escaping @Sendable (Int) async -> Void, log: @Sendable (String) -> Void, rebuildFrom: Int? = nil
  ) async -> Bool
  ```

- [ ] **Step 1: Write the failing tests** (`LedgerTests`; the existing `sync` helper gains `year:` and `floorYear:` parameters, defaulting to 2026 and nil):
  1. `testResumesFromAPreviousYearCheckpointAfterNewYear`:
     - **Setup.** Checkpoint `2026-12-31T21:00:00.000Z` for `.buyer`; `year: 2027`; `now` 2027-01-01T08:00:00Z. The fake lists an invoice with `issueDate` `2026-12-31` and `permanentStorageDate` `2026-12-31T22:30:00.0000000+00:00`.
     - **Expected.** The first window's `from` is `2026-12-31T21:00:00.000Z`, the line is written, and the result is `.complete`.
  2. `testAnOlderCheckpointStartsAtTheCurrentYear`: checkpoint `2025-06-01T00:00:00.000Z`, `year: 2027` → the first `from` is `2027-01-01T00:00:00+01:00`.
  3. `testAnExplicitRebuildYearSetsTheFloor`: no checkpoint, `year: 2027`, `floorYear: 2026` → the first `from` is `2026-01-01T00:00:00+01:00`. A checkpoint `2025-03-01T00:00:00.000Z` with `floorYear: 2025` → that checkpoint.

  Adapt `testResumesFromALaterCheckpointAndSkipsAnEarlierOne`: its "earlier" checkpoint becomes `2024-06-01T00:00:00.000Z`, because 2025 is now the previous year and would be resumed. Its expected `from` stays `2026-01-01T00:00:00+01:00`.

  Run `CORE_TESTS` → failures.
- [ ] **Step 2: Implement** the start rule in `syncLedger`. `updateLedger` passes `floorYear: rebuildFrom` to both subjects. Nothing else changes.
- [ ] **Step 3: Verify.** `RunTests` and `YearSummaryTests` unchanged and green. `GREEN`; `KsefCoreTests` 263.
- [ ] **Step 4: Commit** `fix(core): the ledger resumes across the year boundary`. Body: invoices stored after the old year's last run were never recorded (ADR-0016).

---

### Task 2: Schema-evolution safety (P2, P3's rule)

Spec 7.3, ADR-0015. Size: small–medium. Verified headlessly: fully, plus a mutation check. These tests pin today's behaviour, so they pass at once; Step 4 proves they catch the failure they guard against.

**Files:**
- Create: `widget/CoreTests/Fixtures/shapes-2026-12.json`, `widget/CoreTests/ShapeTests.swift`
- Modify: `widget/Core/SettingsSave.swift`, `widget/CoreTests/SettingsSaveTests.swift`, `widget/CoreTests/Fixtures/README.md`, `AGENTS.md` (the fixtures rule only)

**Interfaces:**
- Produces: `ShapesFixture` (in `ShapeTests.swift`), decoded from the new file with string fields `settings`, `identity`, `state`, `ledgerLine`, `ledgerState`, `snapshot`.

- [ ] **Step 1: Capture today's shapes, once.** Before changing any code, add a temporary test that writes each file with today's writers into a temp folder and prints its exact text:
  - `SettingsFile.save(Settings(nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: "/Volumes/Example/KSeF", verified: true))`;
  - `writeDataFolderMarker` for those settings;
  - `Store.writeCheckpoint("2026-12-15T09:00:00.1234567+00:00")`;
  - `Ledger.add` of the ADR-0013 example line (`5265877635-20261120-0123456789AB-CD`, `Subject2`, `2026-11-20`, `Vat`, PLN, 43.6 / 53.63 / 10.03);
  - the ledger state after `writeCheckpoint(.buyer, "2026-12-15T09:00:00.1234567+00:00")`, `writeCheckpoint(.seller, "2026-12-15T09:00:00.1234567+00:00")`, `writeCompleteAt(instant("2026-12-15T09:00:41.123Z"))` and `skip(.seller, "5265877635-20261120-0123456789AB-CE")`;
  - `writeSnapshot(buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: [widgetInvoice(<the first formats.json index entry>, .prod)], now: instant("2026-12-15T09:00:41.123Z"), yearSummary: YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: false)))`.

  Put the six texts verbatim as JSON string values into `shapes-2026-12.json`, then delete the temporary test. The file is frozen from now on. `git grep -n "/Users/" widget/CoreTests/Fixtures/shapes-2026-12.json` → no output.
- [ ] **Step 2: Write the tests** (`ShapeTests`):
  1. `testTodaysShapesLoad`:
     - `settings` → `SettingsFile.load` equals the input settings (`verified` true);
     - `identity` passes `checkDataFolder` for those settings, and throws for NIP `1111111111`;
     - `state` → `Store.open(...).checkpoint` is `"2026-12-15T09:00:00.1234567+00:00"`;
     - `ledgerLine` + `ledgerState` → `Ledger.open` gives one entry with the example values, both checkpoints, the `completeAt` and one skipped invoice;
     - `snapshot` → `readSnapshotStatus` gives `.complete` at `2026-12-15T09:00:41.123Z`.
  2. `testUnknownKeysAreIgnored`: for every shape (each ledger line, and `formats.json`'s first index line), insert `"futureKey":1,` right after the opening `{` → it still loads to the same values.
  3. `testRoundTrips`:
     - `SettingsFile.save` of the loaded settings, then load → equal;
     - after `Ledger.open` of the shapes, `writeCheckpoint(.buyer, <the same value>)` → `ledger-state.json`'s bytes equal the `ledgerState` shape.
  4. `SettingsSaveTests.testSaveStartsFromThePreviousSettings`: previous settings verified; a draft with the same NIP and environment and only a new `startDate` (stored credentials present) → the result equals previous with the new `startDate`, still verified.
- [ ] **Step 3: Implement.** `saveSettings` starts from `var settings = previous ?? Settings(…draft fields…, verified: false)`, then assigns the draft's `nip`, `environment`, `startDate` and `dataDir` and sets `verified` by today's rule. Validation and the credential path are unchanged.
- [ ] **Step 4: Mutation check (not committed).**
  1. Temporarily add `public var probe: Int` (non-optional) to `Settings` and its init with a default value.
  2. Run `CORE_TESTS`: `testTodaysShapesLoad` must fail with `Uszkodzony plik ustawień`.
  3. Revert, then run `GREEN`.

  Report the failure line you saw.
- [ ] **Step 5: Rules in the repository.**
  - `widget/CoreTests/Fixtures/README.md` gains a paragraph:
    - `shapes-2026-12.json` freezes the real file shapes written by the app as of 2026-12-15 (settings, identity, state, ledger line and state, snapshot);
    - every reader must keep loading it (ADR-0015);
    - the data-format parts of `formats.json` are read-compatibility goldens; display formats stay byte-pinned.
  - In `AGENTS.md`, the fixtures rule becomes: "Fixtures in `widget/CoreTests/Fixtures/` are frozen (their README). The RSA XAdES signature stays byte-identical. Data-format fixtures are read-compatibility goldens: readers must keep reading them, writers change only additively or by a recorded decision (ADR-0015). Every new persisted field is optional or defaulted and decodes with `decodeIfPresent`; readers ignore unknown keys; a writer that rebuilds a file starts from the previous value."
- [ ] **Step 6: Verify.** `GREEN`; `KsefCoreTests` 267. `git diff --stat HEAD -- widget/CoreTests/Fixtures` lists only `README.md` and the new file.
- [ ] **Step 7: Commit** `test(core): freeze today's file shapes; settings save keeps what the form does not carry`.

---

### Task 3: Every saved invoice is announced (P1, the mark)

Spec 7.2, ADR-0014. Size: medium. Verified headlessly: fully, with a fake KSeF and prepared folders.

**Files:**
- Create: `widget/Core/Announce.swift`, `widget/CoreTests/AnnounceTests.swift`
- Modify: `widget/Core/Store.swift`, `widget/Core/AppPaths.swift`, `widget/Core/Run.swift`, `widget/CoreTests/RunTests.swift`, `widget/CoreTests/SettingsTests.swift` (`AppPaths` assertion)

**Interfaces:**
- Produces:
  ```swift
  struct AnnounceMark: Equatable { let dataDir: String; let indexLines: Int }
  func readAnnounceMark(_ url: URL) -> AnnounceMark?             // nil when missing or unreadable; unknown keys ignored
  func writeAnnounceMark(_ mark: AnnounceMark, to url: URL) throws   // compact line, writePrivately (0600)
  extension InvoiceMetadata { init(_ entry: IndexEntry) }       // seller Seller(nip: sellerNip, name: sellerName); summary fields nil
  final class Store { …; let entriesAtOpen: [IndexEntry]; var indexCount: Int }   // indexCount = entriesAtOpen.count + saves since
  public struct RunOptions { …; public var announceMarkURL: URL? }   // init parameter `announceMarkURL: URL? = nil`; nil = no mark
  public struct AppPaths { …; public let announceMark: URL }        // app folder + "announced.json"
  ```

- [ ] **Step 1: Write the failing tests.**
  - **`AnnounceTests`:**
    - `testWritesAndReadsTheMarkPrivately`: `writeAnnounceMark(AnnounceMark(dataDir: "/tmp/x", indexLines: 3), to:)` → bytes exactly `{"dataDir":"/tmp/x","indexLines":3}\n`, permissions `0o600`, and read back equal;
    - `testAMissingOrUnreadableMarkIsNil`: missing → nil; `garbage` → nil; `{"dataDir":"/tmp/x","indexLines":3,"futureKey":1}` → the mark.
  - **`RunTests`.** The rig gains `announceMarkURL: URL? = nil`. A helper `prepare(_ r: Rig, saved: [Int], markLines: Int?, markDir: String? = nil)`:
    - writes `identity.json` (`writeDataFolderMarker`);
    - writes `state.json` with checkpoint `HWM`;
    - saves `fakeInvoice(n)` for each `n` through `Store.open(...).saveInvoice`;
    - writes the mark when `markLines` is set (`markDir` defaults to the rig's `dataDir.path`).

    The tests, all with `announceMarkURL: root/announced-<id>.json`:
    1. `testInvoicesSavedButNotAnnouncedAreAnnouncedByTheNextRun`: `prepare(saved: [1, 2], markLines: 1)`, no new invoices →
       - status complete;
       - exactly one notification, `("KSeF: 1 nowa faktura", "Sprzedawca 2: 200,50 PLN")`;
       - the report contains `FV/2` and not `FV/1`;
       - the mark is `indexLines` 2;
       - a second run → no further notification.
    2. `testAFirstRunWithoutAMarkAnnouncesNothingOld`: `prepare(saved: [1, 2, 3], markLines: nil)` → no notification, no report file, the log contains `announce mark reset to 3`, and the mark is 3.
    3. `testAMarkForAnotherFolderOrBeyondTheIndexIsABaseline`:
       - `markDir: "/elsewhere"` with `markLines: 0` → no notification, and the mark is rewritten for this folder with 2;
       - `markLines: 9` with 2 entries → no notification, and the mark is 2.
    4. `testNewAndUnannouncedInvoicesAreAnnouncedTogether`: `prepare(saved: [1, 2], markLines: 1)` plus `invoices: [fakeInvoice(3)]` → title `KSeF: 2 nowe faktury`, body `Sprzedawca 2: 200,50 PLN; Sprzedawca 3: 300,50 PLN`, mark 3.
    5. `testAFailedRunStillAnnouncesWhatWasSavedBefore`: `prepare(saved: [1, 2], markLines: 1)` with `authStatus` 460 → a failed notification whose body ends with `Zapisano wcześniej: 1.`; the report lists `FV/2`; mark 2.
    6. `testAMarkThatCannotBeWrittenIsLoggedAndTheRunCompletes`: `announceMarkURL` = a path under a regular file (`root/file-not-dir/announced.json`) → status complete, and a log line starts with `could not save the announce mark:`.
    7. `testADryRunNeverTouchesTheMark`: `dryRun: true` with `prepare(saved: [1], markLines: 0)` → the mark file is unchanged and there is no notification.
    8. `testTheMarkStaysWhenNothingCouldBeAnnounced`: `prepare(saved: [1, 2], markLines: 1)`, a regular file named `reports` in the data folder (so the report write fails), and a `notify` that throws → the mark is still 1. The next run with both working announces `FV/2` and writes 2.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement.** In `run()`, only when `announceMarkURL` is set:
  1. **After `Store.open`.** Compute the unannounced entries: `entriesAtOpen[mark.indexLines...]` when the mark exists, is for `dataDir.path` and is ≤ the count. Otherwise none, and log `announce mark reset to <count>`.
  2. **Before the download,** set `saved` to the converted unannounced entries; newly saved invoices append after them.
  3. **After the existing report-and-notification block,** for any run that opened the store (including failed ones), write `AnnounceMark(dataDir: dataDir.path, indexLines: store.indexCount)`. Skip the write when there was something to announce but both the report write and the notification failed: the mark then stays, and the next run retries. A write failure logs. The dry-run path returns before all of this.

  Everything else in `run()` stays as it is.
- [ ] **Step 3: Verify.** All earlier `RunTests` pass unchanged (their rig passes no mark). `GREEN`; `KsefCoreTests` 277.
- [ ] **Step 4: Commit** `feat(core): announce every saved invoice at least once`.

---

### Task 4: Quit at the next invoice boundary (P1, the stop)

Spec 7.2, ADR-0014. Size: small–medium. Verified headlessly: the stop in Core, with offline tests; the shell compiles inside `KsefAppTests`. Left for the owner: the real quit (spec 10, item 2).

**Files:**
- Modify: `widget/Core/Schedule.swift`, `widget/Core/Sync.swift`, `widget/Core/Run.swift`, `widget/Core/Ledger.swift`, `widget/App/AppDelegate.swift`, `widget/App/AppModel.swift`, `widget/project.yml`, `widget/CoreTests/SyncTests.swift`, `widget/CoreTests/RunTests.swift`

**Interfaces:**
- Produces:
  ```swift
  /// Set once by the app when a quit is requested; read by the run at invoice and query boundaries.
  public final class StopSignal: @unchecked Sendable {   // NSLock-guarded Bool
      public init()
      public func request()
      public var isRequested: Bool { get }
  }
  let quitStopReason = "Pobieranie przerwane przy zamykaniu aplikacji."
  public struct RunOptions { …; public var stopRequested: @Sendable () -> Bool }   // init parameter default { false }
  struct SyncDeps { …; var stopRequested: @Sendable () -> Bool = { false } }
  // updateLedger gains `stopRequested: @Sendable () -> Bool = { false }`, checked before each paced query
  ```

- [ ] **Step 1: Compile the shell in the app tests.** In `widget/project.yml`, `KsefAppTests` sources become `- path: App` with `excludes: ["main.swift"]`, plus `Shared/KsefLink.swift` and the `AppTests` folder. Regenerate and run `APP_TESTS` → `** TEST SUCCEEDED **` (7 tests). If the bundle cannot link a framework the shell uses, keep today's sources and say so in your report.
- [ ] **Step 2: Write the failing tests.**
  1. `SyncTests.testAStopRequestEndsTheDownloadAtTheNextInvoice`:
     - **Setup.** Three listed invoices; `onSaved` sets a `Locked` flag that `stopRequested` returns.
     - **Expected.** `.partial(quitStopReason)`; exactly one invoice saved; no `state.json` (the checkpoint did not advance).
  2. The `RunTests` rig gains `stopRequested: (@Sendable () -> Bool)? = nil`:
     - `testAQuitDuringARunAnnouncesWhatWasSaved`:
       - **Setup.** `invoices: [1, 2, 3]`, and a `downloadStatus` closure that sets the flag when invoice 1 is requested (returning nil); `announceMarkURL` set and `prepare(saved: [], markLines: 0)`.
       - **Expected:**
         - status partial, saved 1;
         - notification `("KSeF: pobrano częściowo (1)", "Pobieranie przerwane przy zamykaniu aplikacji. Reszta przy następnym uruchomieniu.")`;
         - the report contains `Status: częściowe — Pobieranie przerwane przy zamykaniu aplikacji.`;
         - `metadataQueries == 1` (no ledger); mark 1.
       - **Then.** Clear the flag and run again → complete, saves 2 and 3, mark 3.
     - `testAQuitBeforeAnythingWasSavedStaysQuiet`: the flag set from the start, `invoices: [1]`, and a snapshot written beforehand by a complete run → status partial, saved 0, no notification, no report file, and **the snapshot is byte-identical to before**. A quit-stopped run never writes the snapshot: a fresh `updatedAt` would make the relaunch after a reinstall wait an hour (`RunSchedule.lastRunAt`).
     - In `testAQuitDuringARunAnnouncesWhatWasSaved`, also assert that the snapshot was not rewritten by the stopped run.
     - `testAQuitStopsTheLedgerBeforeItsNextQuery`: a `notify` closure sets the flag (it runs after the download and before the ledger), `invoices: [1]` → status complete, `metadataQueries == 1`, and the logs contain `ledger stopped: quit`.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 3: Implement the Core side.**
  - `syncInvoices` checks `deps.stopRequested()` at the top of each not-yet-saved invoice and returns `.partial(quitStopReason)`.
  - `run()` passes `options.stopRequested` to `SyncDeps` and to `updateLedger`.
  - When the outcome is `.partial(quitStopReason)`, `run()` never writes the snapshot. When `summary.saved` is also empty, it skips the report and notification block too.
  - `updateLedger` logs `ledger stopped: quit` and returns false when the stop is requested before a query.
- [ ] **Step 4: Implement the shell.**
  - **`AppModel`** owns `let stopSignal = StopSignal()` and passes `stopRequested: { [stopSignal] in stopSignal.isRequested }` and `announceMarkURL: paths.announceMark` in `perform`.
  - **`AppDelegate`** implements `applicationShouldTerminate(_:)`:
    - with no run in progress (`!model.gate.isRunning`), it returns `.terminateNow`;
    - otherwise it logs `quit requested during a run`, calls `model.stopSignal.request()` and starts a main-actor `Task`. The task polls `model.gate.isRunning` every 100 ms, at most 80 times, logs `quit after waiting <s> s for the run`, and calls `NSApp.reply(toApplicationShouldTerminate: true)`. The method returns `.terminateLater`.
- [ ] **Step 5: Verify.** `GREEN`; `KsefCoreTests` 281. `APP_TESTS` compiles the shell.
- [ ] **Step 6: Commit** `feat: stop at the next invoice and announce before quitting`.

---

### Task 5: Docs and the single app build

Spec 10 (items 1–3). Size: small. Verified headlessly: one ad-hoc build and its checks.

**Files:**
- Modify: `README.md`, `AGENTS.md`

- [ ] **Step 1: README.**
  - **"Running":** every invoice saved to the index is announced at least once. If the app quits, crashes or is reinstalled mid-run, the next run announces what was saved (`announced.json` in the app folder). A quit during a run waits at most 8 seconds, stopping at the next invoice. Only the notification step can repeat, after a crash at an unlucky moment.
  - **The year summary text:** the first run of a new year also records invoices stored late on 31 December.
  - **"Where things live":** `announced.json` (app folder).
  - **New section "After updating to the safety release (before 31 December)":** spec 10, items 1–3.
  - Every behaviour statement you add cites the Core function and test that pin it, in a parenthesis (C process note), e.g. `(run(), RunTests.testInvoicesSavedButNotAnnouncedAreAnnouncedByTheNextRun)`.
  - **"Build and install"** (spec 5.5, D1 as corrected).
    - Ad hoc (`scripts/build-app.sh --install`) stays the normal path. Keep the optional identity parameter's description as it is.
    - Add exactly one sentence after it: "Never sign this personal app with an employer's or a client's signing identity."
    - Say that the first launch after every ad-hoc rebuild asks once for Keychain access to the key password; allow it.
    - Do not mention self-signed identities: spec 5.5 records them as UNCONFIRMED.
- [ ] **Step 2: AGENTS.md.**
  - "State": `announced.json` in the app folder.
  - Rules: the schema rule from Task 2 (if not already there).
  - "Known follow-ups":
    - P11, the dead-man notification, waits for the owner's 2-minute delivery check;
    - PR A and PR B are planned in `docs/superpowers/plans/2026-12-15-ksef-menu-and-certificate.md` and `docs/superpowers/plans/2026-12-15-ksef-months-and-taxes.md`.

  Add the spec to the design list.
- [ ] **Step 3: Pre-build checks.**
  - `git status --short` → only `README.md` and `AGENTS.md`.
  - `git grep -n <your login name>` → nothing.
  - `git grep -nE "DEVELOPMENT_TEAM|Developer ID Application:"` → nothing.
  - The import check prints the four modules.
  - `GREEN`: `KsefCoreTests` 281, `KsefWidgetTests` 46, `KsefAppTests` 7.
- [ ] **Step 4: Build the app, once.** Run `scripts/build-app.sh` (no arguments) and read the whole output. Expect:
  - no warnings in `widget/` sources;
  - `hardened runtime present and no get-task-allow in the app and the extension`;
  - a designated requirement with `cdhash`;
  - `built … (not installed)`.

  Then run both `pluginkit` checks. Do not open, launch or copy the app.
- [ ] **Step 5: Commit** `docs: announcement guarantee, quit behaviour and owner checks`.

---

## Done when

- `KsefCoreTests` 281, `KsefWidgetTests` 46 and `KsefAppTests` 7 pass offline. `KsefE2ETests` compiles. The mutation check of Task 2 failed as expected and was reverted.
- The existing files in `widget/CoreTests/Fixtures/` are unchanged, and the new shapes file contains no home path.
- The app was built exactly once (Task 5), not installed and not launched. The filtered `pluginkit` check prints `0`.
- `git status` is clean, and nothing personal is tracked.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after `scripts/build-app.sh --install` (spec 10) |
|---|---|---|
| 1 | ledger start rules, including the New Year case | on 1 January, the late-December invoices are in the old year's totals (item 3) |
| 2 | shapes load, unknown keys, round trips, mutation check | nothing visible changes |
| 3 | mark, baseline, announcement of unannounced entries, failed runs | the first run announces nothing old (item 1) |
| 4 | stop at the invoice boundary, quiet stop, ledger stop; the shell compiles | quitting during **Pobierz teraz** takes ≤ 8 s, and saved invoices are announced (item 2) |
| 5 | docs, one ad-hoc build | the ad-hoc install; the first launch asks for the Keychain once; the widget still loads |
