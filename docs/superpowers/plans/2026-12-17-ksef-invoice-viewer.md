# KSeF Invoice Viewer and Index Recovery Implementation Plan (PR C1, F3 part 1)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:**
- A **Podgląd faktury** window shows any stored purchase or sales invoice from its local XML, in Polish, in the order of a Polish invoice. It opens from the menu (⌥ keeps the KSeF page), the widget, and the **Podsumowanie** window.
- Every failure is a visible state with a way out.
- A shrunk `index.jsonl` is noticed and recovered. A run sends at most one summary notification, and never a list of old invoices as new.

**Architecture:**
- **Index recovery (`KsefCore`, test-first).** `state.json` records the index's entry count. A shrink rewinds and persists the checkpoint, and re-downloads are classified as recovered (spec 7.9, ADR-0021).
- **Reader and model (`KsefCore`).**
  - A byte pre-check and a hardened `XMLParser` build a bounded tree.
  - A builder turns the tree into display-safe sections, line tables, a VAT table and a total.
  - A locator finds and verifies the file from a validated KSeF number and issue date.
- **Shell (`App/`).** A thin SwiftUI window over the model, a presenter, and three entry points.
- **Close.** E2E assertions on TEST, then docs, ADRs and one app build.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen, XCTest, Foundation, CryptoKit, AppKit, SwiftUI, Observation; macOS 14.0 on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md`. Read sections 1–6, 7.1–7.9, 7.12–7.13, 8–12 and appendix A first. ADR-0020 and ADR-0021 belong to this PR. Also relevant: ADR-0014 (announce mark), ADR-0015 (schema rules) and ADR-0019 (sales XML).

**Prerequisite:** PR B (`ksef-months-and-taxes`) is merged into this branch's base. That provides `readJsonLines`, the sales index, `AppState`, `WindowPresenter`, `App/Views/` and `SummaryBody`.

**Inputs prepared for this plan** (copy them; never edit them in place):
- The fixtures: `widget/CoreTests/InvoiceFixtures/*.xml`, already committed with this plan. They were validated with `xmllint` against a local copy of the FA(3) 1-0E schema, which is not in the repo.
- The ADR texts: `docs/adr/0020-invoice-viewer.md` and `docs/adr/0021-checkpoint-index-entries.md`, already committed with this plan (status `proposed`), with their rows in `ADR.md`.
- The spec: `docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md`, already committed with this plan.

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

  Work only in the worktree and on the branch the orchestrator gives you for PR C1.
- **Never launch, quit, kill or signal the app.** Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity. Never show a real notification.
- **Nothing visible or audible.**
  - Tests never show a window, panel, alert, menu or notification, never play a sound, and never touch `NSApp` (no `NSApp.appearance`, no `NSApp.activate`).
  - Renders use an `NSHostingView` in a window that is never ordered front, as `SettingsRenderTests` does.
  - Menus are built into an `NSMenu` that is never shown, as `MenuItemsTests` does.
- **Building.** Test bundles may run freely. **Build the app exactly once**, in Task 8 Step 4. Never build `-scheme KsefWidget` or `-scheme SnapshotProbe` elsewhere.
- **Network.**
  - Only `https://api-test.ksef.mf.gov.pl/v2`, only from `KsefE2ETests`, with self-signed certificates and random NIPs. Never between 16:00 and 18:00 Europe/Warsaw (check `TZ=Europe/Warsaw date`). Never DEMO or PROD.
  - Each E2E test runs at most twice an hour.
  - `FetchE2ETests` is not run between 27 and 31 December.
- **After Task 8's build:** the filtered `pluginkit … | grep -c "/widget/build/"` prints `0`, after the `/Contents/PlugIns/` sanity check.

**Repository and git:**
- Never push or touch `main`.
- One `git` command per shell call.
- Commit with `git commit -F <file outside the worktree>`. Each task is one commit with the subject given in the task. The message ends with these two lines:
  ```
  Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01LsqcAj3XSPCgo5DWyuxt12
  ```
- Public repository: nothing personal. Run `git grep -n <your login name>` → nothing before each commit. Fixtures use only invented names and checksum-invalid NIP-like numbers.
- Do not edit:
  - other specs or plans;
  - `docs/adr/*`, except adding 0020 and 0021 in Task 8;
  - the frozen fixtures (`widget/CoreTests/Fixtures/`, including `shapes-2026-12.json` and `formats.json`).

**Coding guidelines (every task):**
1. Think first.
2. Simplicity.
3. Surgical changes.
4. Every task ends in a verifiable check.
5. Comments only for what the code cannot show.

**Schema rules (ADR-0015).**
- New fields are optional or defaulted (`decodeIfPresent`); readers ignore unknown keys; writers start from the previous value.
- `formats.json`'s `stateJson` and the `state` in `shapes-2026-12.json` must keep loading.
- A writer test that changes does so additively, and the commit message gives the reason.

**Swift and build:**
- `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto`. Check with `grep -rhoE "^import [A-Za-z0-9]+" widget/Core | sort -u`.
- Every name, number and other issuer value goes through `displayText`/`displayParagraphs`, then `Text(verbatim:)`. Every link goes through `KsefLink.isAllowed`. No `URL` is built from XML content.
- Regenerate after adding files: `xcodegen generate --spec widget/project.yml --project widget`.
- `CORE_TESTS`, `WIDGET_TESTS`, `APP_TESTS`, `E2E_BUILD` and `GREEN` are as in the PR 0 plan (`docs/superpowers/plans/2026-12-15-ksef-safety-foundation.md`). App renders use `TEST_RUNNER_SETTINGS_RENDER_DIR`.
- **Counts at the start.** Run `GREEN` once before Task 1 and write down the four counts. All deltas below are from those counts. At the time of writing, `grep -c "func test"` gave `KsefCoreTests` 485, `KsefWidgetTests` 77, `KsefAppTests` 30 and `KsefE2ETests` 5. Trust the run, not this grep.

**Money and text:**
- Expected amounts in tests are either literal strings computed in the spec (positive values; U+00A0 written as `\u{00A0}`) or, for negatives, `formatAmount(-x, "PLN")`, never a negative literal.
- In tests, `iso(_ s: String) -> String` returns `"\u{2068}" + s + "\u{2069}"`. Put it in `widget/CoreTests/Support/Fixtures.swift`.

**Copy:** Polish, exactly as pinned in spec 7.1–7.9 and repeated in the tasks, character for character, including `—` (U+2014), `–` (U+2013) and `…` (U+2026). English for code, comments, logs and docs.

## Review Focus

1. **No path, link or parser exposure from attacker data.**
   - Paths come only from a validated number and date.
   - The hash is checked before parsing.
   - A DOCTYPE never reaches the parser, and the parser aborts on any DTD callback anyway.
   - Tests: Task 2 (`testRefusesADoctypeBeforeParsing`, `testTheParserNeverReadsAnExternalEntity`); Task 4 (`testRefusesUnsafeNumbersAndDates`, `testNeverReadsTheIndexFileField`, `testAChangedByteFailsTheHashAndIsNeverParsed`, `testRefusesASymlinkAtTheDerivedPath`).
2. **Nothing dropped silently.** Every child of a read container is classified; noticed and unknown elements, cut fields, invalid values and caps each produce a notice. Tests: Task 3 (`testNoticedAndUnknownElementsAreNamed`, `testTheClassificationCoversTheSchema`).
3. **Spoofing.** The total comes only from `P_15`. Issuer text appears only in its box. Composed values isolate issuer parts. Tests: Task 3 (`testALookAlikeTotalStaysInTheIssuerBox`, `testHostileValuesAreDisplaySafe`).
4. **Index recovery.** At most one notification per run, re-downloads never listed as new, and the rewind persisted before any network call. Tests: Task 1.
5. **The owner's existing files still load:** the `state.json` goldens and the menu's snapshot rows.

---

## File structure

```
widget/
  Core/
    Store.swift                  # T1: indexEntries, recoverUntil, rewindIfIndexShrank
    Run.swift                    # T1: rewind call, recovered vs new, recovery notification
    Report.swift                 # T1: formatRecoveryNotification, recovery report notes
    InvoiceXml.swift             # T2 NEW: checkInvoiceBytes, parseTree, parseInvoiceXml, invoiceSchema
    InvoiceFormat.swift          # T3 NEW: formatDecimal, plainDate, warsawDateTime, groupAccount
    InvoiceDocument.swift        # T3 NEW: model, classification, buildInvoiceDocument
    InvoiceLocate.swift          # T4 NEW: InvoiceRef, openInvoice, invoiceRef(forViewUrl:)
  Shared/
    DisplayText.swift            # T3: isolated, displayParagraphs
    MenuModel.swift              # T6: Row.ksefNumber
  App/
    Views/InvoiceView.swift      # T5 NEW
    InvoiceWindow.swift          # T5 NEW: InvoiceWindowController, InvoiceViewState
    WindowPresenter.swift        # T5: showInvoice
    MenuItems.swift              # T6: open the viewer, ⌥ alternates
    AppDelegate.swift            # T5, T6: wiring, widget link routing
    Views/SummaryView.swift      # T6: rows open the viewer, context menu
  CoreTests/
    InvoiceFixtures/             # T2 NEW: README.md (the eight XML files are already committed, excluded from sources)
    Support/Fixtures.swift       # T2: iso(_:), invoiceFixture(_:)
    StoreTests.swift RunTests.swift ReportTests.swift   # T1
    InvoiceXmlTests.swift SourceCheckTests.swift        # T2 NEW
    InvoiceFormatTests.swift InvoiceDocumentTests.swift DisplayTextTests.swift   # T3 (two NEW)
    InvoiceLocateTests.swift     # T4 NEW
  Tests/MenuModelTests.swift     # T6
  AppTests/
    InvoiceRenderTests.swift     # T5 NEW
    MenuItemsTests.swift SummaryRenderTests.swift   # T6
  E2ETests/ FetchE2ETests.swift SummaryProbeE2ETests.swift   # T7
docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md   # T8
docs/adr/0020-invoice-viewer.md docs/adr/0021-checkpoint-index-entries.md ADR.md   # T8
README.md AGENTS.md              # T8
```

---

### Task 1: The checkpoint records the index's entry count; a shrunk index is recovered as one summary line (P16 part 1)

Spec 7.9, ADR-0021. Size: medium. Verified headlessly: fully, with the fake KSeF.

**Files:** Modify `widget/Core/Store.swift`, `widget/Core/Run.swift`, `widget/Core/Report.swift`, `widget/CoreTests/StoreTests.swift`, `widget/CoreTests/RunTests.swift`, `widget/CoreTests/ReportTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  private struct State: Decodable { let checkpoint: String; let indexEntries: Int?; let recoverUntil: String? }   // decodeIfPresent
  struct IndexShrink: Equatable { let expected: Int; let found: Int; let resumeFrom: String }
  // Store: private(set) var recoverUntil: String?; private(set) var expectedEntries: Int?   (from state.json)
  extension Store {
      /// When state.json recorded more distinct entries than the index holds: rewinds the checkpoint and persists it.
      func rewindIfIndexShrank(start: String) throws -> IndexShrink?
  }
  func writeCheckpoint(_ value: String) throws
  // writes {"checkpoint":v,"indexEntries":entries.count} plus ,"recoverUntil":r while millis(v) < millis(r); otherwise drops r
  func formatRecoveryNotification(shrink: IndexShrink?, recovered: Int, newInvoices: Int, status: RunStatus, reason: String?) -> (title: String, message: String)
  func indexShrinkNote(_ shrink: IndexShrink) -> String
  func recoveredNote(_ count: Int) -> String
  ```
  - **The rewind.**
    - `resumeFrom` = the earliest by `KsefTime.millis` of the stored checkpoint and the newest surviving `permanentStorageDate`; with no survivors, `start`.
    - `recoverUntil` = the later of the stored checkpoint and the stored `recoverUntil`.
    - Persist both through the same atomic write as `writeCheckpoint`, so the key order is `checkpoint`, `indexEntries`, `recoverUntil`.
    - Log `index has <found> entries, state expects <expected>: checkpoint rewound`.
    - No check when `indexEntries` is missing or the checkpoint is nil.
  - **In `run()`,** right after `Store.open` and only when `!options.dryRun`:
    - `let shrink = try store.rewindIfIndexShrank(start: "\(settings.startDate)T00:00:00Z")`. When it is set, append `indexShrinkNote` to `reportNotes`.
    - Capture `let recoverUntil = store.recoverUntil` right after the rewind call; the final `writeCheckpoint` may drop it from the store.
    - After the sync: `recovered` = this run's saves whose `permanentStorageDate` is ≤ that captured `recoverUntil` (`KsefTime.millis`). `RunSummary.saved` = the earlier unannounced entries + this run's saves that are not recovered. When `recovered > 0`, append `recoveredNote`.
    - `recoveryNotifies = (shrink != nil || recovered > 0) && status != .failed`.
    - `notifies = !quietQuit && (status != .complete || !saved.isEmpty || recoveryNotifies)`, where `quietQuit = quitStopped && saved.isEmpty && recovered == 0`.
    - When `recoveryNotifies`, the notification is `formatRecoveryNotification(…)`; otherwise `formatNotification(summary)`, as today.
    - The `status=` log line gains ` recovered=<k>` when k > 0.
  - **Pinned texts:**
    - title `KSeF: uzupełnianie pliku index.jsonl`;
    - body: the parts below joined by a space, then clipped like the failure body (`notificationMaxCharacters`, `…`):
      1. `W pliku index.jsonl brakowało faktur: <expected − found> z <expected>.` (only when `shrink` is set);
      2. `Ponownie pobrane: <recovered>.`;
      3. `Nowe faktury: <newInvoices>.` (only when > 0);
      4. `<reason> Reszta przy następnym uruchomieniu.` (only for `.partial`);
      5. `Szczegóły w raporcie.`
    - `indexShrinkNote`: `Plik index.jsonl ma mniej faktur (<found>) niż przy ostatnim zapisie stanu (<expected>) — pobieranie wznowiono od <DD.MM.YYYY HH:mm>.` The time is `warsawDateTime(resumeFrom)`, a new `func warsawDateTime(_ iso: String) -> String?` in `Report.swift`: `KsefTime.millis`, then `reverseDate(warsawDay(d), separator: ".") + " " + warsawTime(d).prefix(5)` (Europe/Warsaw). Task 3 reuses it.
    - `recoveredNote`: `Ponownie pobrane faktury, których brakowało w pliku index.jsonl: <k>. Nie są to nowe faktury.`

- [ ] **Step 1: Write the failing tests.** These use the formats golden (`FormatsFixture.load()`): three index lines, all with `permanentStorageDate` `2026-11-20T09:00:00.1234567+00:00`. `fakeInvoice(n)` has `permanentStorageDate` `2026-11-20T09:0n:00.1234567+00:00`. `HWM` is `2026-11-26T06:59:00.1234567+00:00`.
  1. `StoreTests.testWritesTheTypeScriptBytes` (**changed**, additive per ADR-0015 rule 5; state the reason in the commit message). After saving the golden invoices and `writeCheckpoint("2026-11-26T07:00:00.1234567+00:00")`:
     - `index.jsonl` is still exactly `golden.indexLines.joined()`;
     - `state.json` is exactly `{"checkpoint":"2026-11-26T07:00:00.1234567+00:00","indexEntries":3}` + `\n`.
  2. `StoreTests.testTheCheckpointRecordsTheIndexEntryCount`: save two invoices, `writeCheckpoint("2026-11-26T07:00:00Z")` → `state.json` is `{"checkpoint":"2026-11-26T07:00:00Z","indexEntries":2}\n`. Reopening gives the same checkpoint.
  3. `StoreTests.testAShorterIndexRewindsToTheNewestSurvivorAndPersistsIt`:
     - Setup: the three golden index lines, and `state.json` = `{"checkpoint":"2026-11-26T07:00:00.1234567+00:00","indexEntries":5}`.
     - `rewindIfIndexShrank(start: "2026-11-01T00:00:00Z")` returns `IndexShrink(expected: 5, found: 3, resumeFrom: "2026-11-20T09:00:00.1234567+00:00")`.
     - `store.checkpoint` is that value.
     - `state.json` is `{"checkpoint":"2026-11-20T09:00:00.1234567+00:00","indexEntries":3,"recoverUntil":"2026-11-26T07:00:00.1234567+00:00"}\n`.
  4. `StoreTests.testAnEmptiedIndexRewindsToTheStart`: no `index.jsonl`; state `{"checkpoint":"2026-11-26T07:00:00.1234567+00:00","indexEntries":2}`.
     - Returns `IndexShrink(expected: 2, found: 0, resumeFrom: "2026-11-01T00:00:00Z")`.
     - `state.json` is `{"checkpoint":"2026-11-01T00:00:00Z","indexEntries":0,"recoverUntil":"2026-11-26T07:00:00.1234567+00:00"}\n`.
  5. `StoreTests.testDuplicatesAndATornTailNeverRewind`: the three golden lines + a copy of line 1 + `{"ksefNumber":` (no newline); state `indexEntries` 3. Returns nil, and the `state.json` bytes are unchanged.
  6. `StoreTests.testAStateWithoutIndexEntriesIsNeverChecked`: `golden.stateJson` + one golden line. Returns nil; bytes unchanged.
  7. `StoreTests.testRecoverUntilStaysUntilTheCheckpointPassesIt`:
     - Setup: state `{"checkpoint":"2026-11-20T09:00:00.1234567+00:00","indexEntries":3,"recoverUntil":"2026-11-26T07:00:00.1234567+00:00"}` + the three golden lines.
     - `writeCheckpoint("2026-11-25T00:00:00Z")` → `{"checkpoint":"2026-11-25T00:00:00Z","indexEntries":3,"recoverUntil":"2026-11-26T07:00:00.1234567+00:00"}\n`.
     - Then `writeCheckpoint("2026-11-26T07:00:00.1234567+00:00")` → `{"checkpoint":"2026-11-26T07:00:00.1234567+00:00","indexEntries":3}\n`.
  8. `StoreTests.testASecondShrinkKeepsTheLaterRecoverUntil`: state `{"checkpoint":"2026-11-21T00:00:00Z","indexEntries":5,"recoverUntil":"2026-11-26T07:00:00.1234567+00:00"}` + three golden lines → the persisted `recoverUntil` is still `2026-11-26T07:00:00.1234567+00:00`, and the checkpoint is `2026-11-20T09:00:00.1234567+00:00`.
  9. `RunTests`: the three assertions `XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM] as NSDictionary)` (in `testSavesNewInvoicesReportsAndNotifiesOnce`, `testALongRateLimitIsPartialAndResumable` and `testAFolderWithoutAMarkerIsAdoptedAndKeepsItsCheckpoint`) become `["checkpoint": HWM, "indexEntries": try indexLines(r.dataDir).count] as NSDictionary` (**changed**, additive).
  10. `RunTests.testAShrunkIndexIsRedownloadedAndAnnouncedAsOneSummaryLine`:
      - Setup: `rig(invoices: [fakeInvoice(1), fakeInvoice(2), fakeInvoice(3)], announceMarkURL: <temp>/announced.json)`. Run once: one notification, `KSeF: 3 nowe faktury`.
      - Rewrite `index.jsonl` to its first line only, then run again.
      - Exactly 2 notifications in total. The second is title `KSeF: uzupełnianie pliku index.jsonl`, message `W pliku index.jsonl brakowało faktur: 2 z 3. Ponownie pobrane: 2. Szczegóły w raporcie.`
      - `index.jsonl` has 3 lines; the announce mark holds 3.
      - The report contains `Plik index.jsonl ma mniej faktur (1) niż przy ostatnim zapisie stanu (3) — pobieranie wznowiono od 20.11.2026 10:01.` and `Ponownie pobrane faktury, których brakowało w pliku index.jsonl: 2. Nie są to nowe faktury.`
      - `FV/2` occurs in the report exactly once (run 1's list).
      - State `["checkpoint": HWM, "indexEntries": 3]`.
      - A log line contains `recovered=2`.
  11. `RunTests.testANewInvoiceDuringRecoveryIsCountedAsNew`:
      - Setup: a rig with `fakeInvoice(1…4)`. Before running, `Store.open` on `r.dataDir` saves `fakeInvoice(1)`'s metadata and XML, then write `state.json` = `{"checkpoint":"2026-11-20T09:03:00.1234567+00:00","indexEntries":3}`.
      - Run once → one notification: title `KSeF: uzupełnianie pliku index.jsonl`, message `W pliku index.jsonl brakowało faktur: 2 z 3. Ponownie pobrane: 2. Nowe faktury: 1. Szczegóły w raporcie.`
      - The report lists `FV/4` and contains neither `FV/2` nor `FV/3`.
  12. `RunTests.testAFailedRunAfterTheRewindRecoversNextTime`:
      - Setup as in 11 with `fakeInvoice(1…3)`, and a `metadataAnswer` that returns status 500 while a `Locked<Bool>` is true.
      - Run 1 (failing): one notification, title `KSeF: błąd pobierania faktur`. `state.json` is already `{"checkpoint":"2026-11-20T09:01:00.1234567+00:00","indexEntries":1,"recoverUntil":"2026-11-20T09:03:00.1234567+00:00"}\n`. The report contains `Plik index.jsonl ma mniej faktur (1) niż przy ostatnim zapisie stanu (3) — pobieranie wznowiono od 20.11.2026 10:01.`
      - Set the flag false, then run 2: exactly one new notification, (`KSeF: uzupełnianie pliku index.jsonl`, `Ponownie pobrane: 2. Szczegóły w raporcie.`). State `["checkpoint": HWM, "indexEntries": 3]`.
  13. `RunTests.testADryRunNeverRewinds`: setup as in 11 with `dryRun: true` → the `state.json` bytes are unchanged and there is no notification.
  14. `ReportTests.testRecoveryNotificationParts`:
      - `formatRecoveryNotification(shrink: IndexShrink(expected: 3, found: 1, resumeFrom: "x"), recovered: 2, newInvoices: 0, status: .partial, reason: "Limit 60 pobrań na godzinę.")` → title `KSeF: uzupełnianie pliku index.jsonl`, message `W pliku index.jsonl brakowało faktur: 2 z 3. Ponownie pobrane: 2. Limit 60 pobrań na godzinę. Reszta przy następnym uruchomieniu. Szczegóły w raporcie.`
      - A 300-character reason → the message has 240 characters (`notificationMaxCharacters`) and ends with `…`.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement** as in Interfaces.
  - `walkWindows`'s existing `writeCheckpoint` calls need no change.
  - `RunSummary` is not changed. Keep `recovered` and `shrink` as locals in `run()`.
- [ ] **Step 3: Verify.**
  - Every other `StoreTests`, `RunTests`, `AnnounceTests` and `ShapeTests` test passes unchanged, including the ones that load `stateJson` and the shapes golden.
  - `GREEN`: `KsefCoreTests` start + 12 (StoreTests +7, RunTests +4, ReportTests +1).
- [ ] **Step 4: Commit** `feat(core): record the index entry count and recover a shrunk index loudly`. In the body, give the reason `testWritesTheTypeScriptBytes` changed: ADR-0015 rule 5, an additive key.

---

### Task 2: The safe XML reader and the source check

Spec 7.3, 7.13. Size: medium. Verified headlessly: fully.

**Files:**
- Create `widget/Core/InvoiceXml.swift`, `widget/CoreTests/InvoiceXmlTests.swift`, `widget/CoreTests/SourceCheckTests.swift`, `widget/CoreTests/InvoiceFixtures/README.md`.
- Modify `widget/CoreTests/Support/Fixtures.swift`.

**Fixtures:**
- The eight fixtures are already in `widget/CoreTests/InvoiceFixtures/` and are excluded from the test target's sources in `widget/project.yml` (committed with this plan); do not change their bytes; add only `README.md` there.
- `README.md`:
  > Invented invoices for the viewer tests. FA(3) 1-0E, validated with `/usr/bin/xmllint --nonet --noout --schema <FA(3) schemat.xsd>` on 2026-12-17. Every NIP-like number fails the NIP checksum. The E2E-derived files are `widget/E2ETests/Fixtures` templates with fixed values. Readers must keep reading these files; change one only by adding a new file.

**Interfaces:**
- Produces:
  ```swift
  struct XmlNode: Equatable, Sendable {
      let namespace: String?; let name: String; let attributes: [String: String]   // attributes kept only on KodFormularza
      var text: String; var textTruncated: Bool; var children: [XmlNode]
      func child(_ name: String) -> XmlNode?; func children(_ name: String) -> [XmlNode]   // same namespace as self
  }
  enum InvoiceXmlError: Error, Equatable {
      case encoding, doctype, complexity, malformed(line: Int, column: Int)
      var text: String   // the pinned Polish message
  }
  let invoiceXmlLimits = (depth: 32, elements: 200_000, lines: 10_000, textScalars: 20_000)
  func checkInvoiceBytes(_ data: Data) -> InvoiceXmlError?          // spec 7.3 pre-checks 1–4
  func parseTree(_ data: Data) -> Result<XmlNode, InvoiceXmlError>   // the hardened parser alone
  func parseInvoiceXml(_ data: Data) -> Result<XmlNode, InvoiceXmlError>   // pre-checks, BOM skipped, then parseTree
  let fa3Namespace = "http://crd.gov.pl/wzor/2025/06/25/13775/"
  enum InvoiceSchema: Equatable { case verified, otherVersion(String?), unsupported(String) }
  func invoiceSchema(_ root: XmlNode) -> InvoiceSchema
  // test support (Fixtures.swift):
  func iso(_ s: String) -> String
  func invoiceFixture(_ name: String) throws -> Data   // CoreTests/InvoiceFixtures/<name>.xml via #filePath
  ```
  - **Messages:**
    - `encoding`: `Plik faktury nie jest zapisany w UTF-8 — podgląd wyłączony.`
    - `doctype`: `Plik faktury zawiera deklarację DOCTYPE — podgląd wyłączony ze względów bezpieczeństwa.`
    - `complexity`: `Plik faktury ma zbyt złożoną budowę do podglądu.`
    - `malformed`: `Nie można odczytać pliku XML faktury (wiersz <l>, kolumna <c>).`
  - **Depth.** The root is depth 1. `lines` counts each of `FaWiersz` and `ZamowienieWiersz` separately.
  - **Parser.** The delegate implements every DTD callback (spec 7.3) with `parser.abortParsing()`, recording `.doctype`.

- [ ] **Step 1: Write the failing tests** (`InvoiceXmlTests`).
  1. `testReadsTheFixtureTree`: `parseInvoiceXml(invoiceFixture("fa3-vat"))` gives:
     - root `name == "Faktura"`, `namespace == fa3Namespace`;
     - `root.child("Naglowek")?.child("KodFormularza")?.attributes["kodSystemowy"] == "FA (3)"`;
     - `root.child("Fa")?.children("FaWiersz").count == 2`;
     - `invoiceSchema(root) == .verified`.
  2. `testRefusesADoctypeBeforeParsing`: `<?xml version="1.0"?><!DOCTYPE Faktura [<!ENTITY x SYSTEM "file://<temp>/secret.txt">]><Faktura>&x;</Faktura>` → `checkInvoiceBytes` gives `.doctype`, and `parseInvoiceXml` fails with `.doctype` and its message.
  3. `testTheParserNeverReadsAnExternalEntity`: the same bytes, with `<temp>/secret.txt` containing `SEKRET-123`, given to `parseTree` directly → a failure, and `String(describing: result)` does not contain `SEKRET-123`.
  4. `testTheParserAbortsOnAnInternalEntity`: a ten-level "billion laughs" document (`lol1`…`lol9`, each expanding ten times) given to `parseTree` → `.doctype`, in under 1 second (`Date` before and after).
  5. `testRefusesAnExternalDtd`:
     - Setup: `<temp>/x.dtd` holds `<!ENTITY x "SEKRET-123">`. The document is `<!DOCTYPE Faktura SYSTEM "file://<temp>/x.dtd"><Faktura>&x;</Faktura>`. Never use an `http` URL: a Core test must not be able to attempt a connection.
     - `checkInvoiceBytes` and `parseInvoiceXml` → `.doctype`.
     - `parseTree` directly: whether it fails or returns a tree is not known in advance (no confirmed `XMLParser` callback for a bare external DOCTYPE). Assert only that `String(describing: result)` does not contain `SEKRET-123`, and record the observed outcome in the commit body.
  6. `testRefusesNonUtf8`: each of these → `.encoding`, with the message above:
     - `FF FE` + UTF-16LE `<Faktura/>`;
     - `<?xml version="1.0" encoding="ISO-8859-2"?><Faktura/>`;
     - the bytes `3C 61 FF 3E`.
  7. `testAllowsAUtf8BomAndADeclaredUtf8`: `EF BB BF` + `fa3-minimal` parses; so does `<?xml version="1.0" encoding="utf-8"?><Faktura/>`.
  8. `testADoctypeInACommentIsRefused`: `<Faktura><!-- <!DOCTYPE x> --></Faktura>` → `.doctype`.
  9. `testRefusesDeepNesting`: `<Faktura>` with 31 nested `<a>` parses (depth 32); with 32 nested `<a>` → `.complexity`.
  10. `testRefusesTooManyElements`: `<Faktura>` + 199 999 `<x/>` parses; + 200 000 `<x/>` → `.complexity`.
  11. `testRefusesTooManyLines`: `<Faktura><Fa>` + 10 000 `<FaWiersz/>` parses; 10 001 → `.complexity`. The same holds for `ZamowienieWiersz` under `<Zamowienie>`.
  12. `testCutsAHugeTextNode`: `<Faktura><P_7>` + 50 000 × `a` + `</P_7></Faktura>` → the node's text has 20 000 scalars and `textTruncated == true`.
  13. `testReportsLineAndColumnOfMalformedXml`: `"<Faktura>\n<Fa>\n</Faktura>"` → `.malformed(line: 3, column: c)`. The message starts with `Nie można odczytać pliku XML faktury (wiersz 3, kolumna ` and ends with `).`
  14. `testDispatch`:
      - `fa3-minimal` → `.verified`;
      - its text with the namespace replaced by `http://crd.gov.pl/wzor/2023/06/29/12648/` and `FA (3)` by `FA (2)` → `.otherVersion("FA (2)")`;
      - FA(3) namespace with `kodSystemowy="FA (4)"` → `.otherVersion("FA (4)")`;
      - no `KodFormularza` → `.otherVersion(nil)`;
      - `<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"/>` → `.unsupported("Invoice")`.
  15. `SourceCheckTests.testNoWebKitXsltOrHtmlInSources`:
      - Walk `widget/App`, `widget/Core` and `widget/Shared` (found from `#filePath`) and read every `.swift` file.
      - Assert no line matches `import WebKit|WKWebView|XMLDocument|byApplyingXSLT|NSAttributedString\(html|\(markdown:`.
      - Assert that `InvoiceXml.swift`, `InvoiceDocument.swift` and `InvoiceLocate.swift` (once they exist; skip the missing ones) do not contain `URLSession`.
      - The matcher is a function `forbiddenSourceLines(in text: String) -> [String]` in the test file.
  16. `SourceCheckTests.testTheMatcherCatchesAPlantedImport`: `forbiddenSourceLines(in: "import WebKit\nlet x = 1")` → `["import WebKit"]`; `forbiddenSourceLines(in: "let markdown = 1")` → `[]`.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement.**
  - The pre-check scans for `<!DOCTYPE` and `<!ENTITY` with `Data.range(of:)`.
  - The encoding check parses the XML declaration only when the bytes start with `<?xml`.
  - The delegate builds `XmlNode`s on a stack. Count elements and line elements at `didStartElement`; check depth there too.
- [ ] **Step 3: Verify.**
  - `xcodegen generate --spec widget/project.yml --project widget`.
  - `GREEN`: `KsefCoreTests` start + 12 + 16 (InvoiceXmlTests 14, SourceCheckTests 2).
  - The import check prints the four modules.
- [ ] **Step 4: Commit** `feat(core): bounded FA XML reader that refuses DTDs and non-UTF-8`.

---

### Task 3: Formatting and the display model

Spec 7.4–7.7 and appendix A. Size: large. Verified headlessly: every fixture's full model.

**Files:**
- Create `widget/Core/InvoiceFormat.swift`, `widget/Core/InvoiceDocument.swift`, `widget/CoreTests/InvoiceFormatTests.swift`, `widget/CoreTests/InvoiceDocumentTests.swift`.
- Modify `widget/Shared/DisplayText.swift`, `widget/CoreTests/DisplayTextTests.swift`.

**Interfaces:**
- Produces: the public types of spec 7.7, plus
  ```swift
  func formatDecimal(_ text: String, minFractionDigits: Int) -> String?
  func plainDate(_ text: String) -> String?          // YYYY-MM-DD (month 01–12, day 01–31) → DD.MM.YYYY
  // warsawDateTime(_:) comes from Task 1 (Report.swift)
  func groupAccount(_ raw: String) -> String?        // ^[0-9A-Z]{10,34}$ → fours from the end, joined by " "
  func isolated(_ text: String) -> String            // Shared/DisplayText.swift
  func displayParagraphs(_ raw: String, limit: Int, maxParagraphs: Int) -> (paragraphs: [String], cut: Bool)   // Shared
  public struct InvoiceFacts: Sendable { public let ksefNumber, issueDate, invoiceNumber, permanentStorageDate: String; public let viewUrl: URL?; public let fileURL: URL; public init(…) }
  func buildInvoiceDocument(_ root: XmlNode, schema: InvoiceSchema, facts: InvoiceFacts) -> InvoiceDocument
  enum ElementUse { case read, silent, noticed(String) }       // noticed: the Polish name of spec 7.4
  let invoiceElementUse: [String: [String: ElementUse]]          // container path → child name → use (appendix A.1)
  ```
- **Builder rules.**
  - Follow spec 7.5 exactly, including the field order, the labels and the isolation rule.
  - Container paths are written as in A.1 (`Faktura/Fa/Platnosc`).
  - `invoiceElementUse` holds the 45 containers of A.1. Build it from appendix A.1 of the spec (`docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md`, section "A.1 Every child of every container the builder enters"): one entry per row, with class `read`, `silent` or `noticed`.
  - The builder walks each container's children. An unknown child goes into the not-shown notice. A noticed child adds its Polish name. Silent and noticed children are not descended into.
  - **Notice order:**
    1. version;
    2. `Zalacznik`;
    3. not shown;
    4. invalid values;
    5. cut;
    6. caps, in section order.
  - The tests below use `facts(…)` = `InvoiceFacts(ksefNumber: "1234567890-20261210-ABCDEF012345-01", issueDate: <fixture P_1>, invoiceNumber: <fixture P_2>, permanentStorageDate: "2026-12-10T09:15:00.1234567+00:00", viewUrl: nil, fileURL: URL(fileURLWithPath: "/tmp/x.xml"))`.
  - So every document's first section is `Dane z KSeF` = [(`Numer KSeF`, `1234567890-20261210-ABCDEF012345-01`), (`Przyjęta w KSeF`, `10.12.2026 10:15`), (`Zgodność`, `plik zgodny ze skrótem zapisanym przy pobraniu (SHA-256)`)], called `ksef` below.
  - `F(l, v)` means `InvoiceField(label: l, value: v, monospaced: false)`; `M(l, v)` is the monospaced form.
  - Line tuples are `(number, name, details, quantity, unit, unitPrice, discount, rate, value)`.

- [ ] **Step 1: Write the failing tests.**
  1. `InvoiceFormatTests.testFormatDecimal`:

     | Input | min | Expected |
     |---|---|---|
     | `12345.60` | 2 | `12\u{00A0}345,60` |
     | `1230` | 2 | `1230,00` |
     | `0.00000001` | 2 | `0,00000001` |
     | `-3` | 2 | `-3,00` |
     | `2.5` | 0 | `2,5` |
     | `12345.6` | 0 | `12\u{00A0}345,6` |
     | `1.00` | 0 | `1` |
     | `1e309`, `NaN`, `12,5`, `01.5`, `.5`, `""`, `1.123456789` | 2 | nil |
  2. `InvoiceFormatTests.testFormatDecimalMatchesFormatAmount`: for each of `0.00`, `0.13`, `1230.00`, `12345.67`, `1234567.89`, `-12345.68`, `-0.13`, `-0.00`, `53.63`, `-53.63`: `formatDecimal(v, 2)! + " PLN" == formatAmount(Double(v)!, "PLN")`.
  3. `InvoiceFormatTests.testDatesAndTimes`:
     - `plainDate("2026-12-10") == "10.12.2026"`; `"2026-13-01"`, `"2026-12-32"` and `"10.12.2026"` → nil.
     - `warsawDateTime("2026-12-10T08:30:00Z") == "10.12.2026 09:30"`; `warsawDateTime("2026-07-01T22:15:00.1234567+00:00") == "02.07.2026 00:15"`; `warsawDateTime("x") == nil`.
  4. `InvoiceFormatTests.testGroupAccount`:
     - `PL00123456789012345678901234` → `PL00 1234 5678 9012 3456 7890 1234`;
     - `12345678901234567890123456` → `12 3456 7890 1234 5678 9012 3456`;
     - `pl00 12` → nil.
  5. `DisplayTextTests.testIsolated`: `isolated("a") == "\u{2068}a\u{2069}"`.
  6. `DisplayTextTests.testDisplayParagraphs`:
     - `"Dziękujemy za współpracę.\nReklamacje: x\r\n\r\nOstatni"` with limit 3500 and max 50 → (`["Dziękujemy za współpracę.", "Reklamacje: x", "Ostatni"]`, false);
     - 60 one-word paragraphs → 50, `cut == true`;
     - one paragraph of 4000 × `a` → its first value has 3500 characters and ends with `…`, `cut == true`.
  7. `InvoiceDocumentTests.testFullFixture` (`fa3-full`):
     - `title == "Faktura nr " + iso("FV/2026/12/0001")`; `notices == []`.
     - `head.map(\.title) == ["Dane z KSeF", "Daty", "Sprzedawca", "Nabywca", "Podmiot trzeci", "Podmiot trzeci"]`; `head[0].style == .ksef`.
     - `Daty`:
       - `F("Data wystawienia","10.12.2026")`;
       - `F("Miejsce wystawienia","Warszawa")`;
       - `F("Okres","01.11.2026 – 30.11.2026")`;
       - `F("Dokumenty WZ", iso("WZ/2026/12/0007") + ", " + iso("WZ/2026/12/0008"))`.
     - `Sprzedawca`:
       - `F("Nazwa","Dostawca Przykładowy Sp. z o.o.")`, `F("NIP","PL1234567890")`, `F("EORI","PL123456789000000")`;
       - `F("Adres","ul. Przykładowa 1")`, `F("","00-001 Warszawa")`;
       - `F("Adres korespondencyjny","skr. pocztowa 10")`, `F("","00-002 Warszawa")`;
       - `F("E-mail","faktury@dostawca.example")`, `F("Telefon","+48000000001")`, `F("E-mail","biuro@dostawca.example")`;
       - `F("Status","w likwidacji")`.
     - `Nabywca`:
       - `F("Nazwa","Nabywca Przykładowy")`, `F("NIP","2234567890")`;
       - `F("Adres","ul. Testowa 2")`, `F("","00-003 Warszawa")`;
       - `F("E-mail","nabywca@nabywca.example")`, `F("Telefon","+48000000002")`;
       - `F("Numer klienta","KL-0042")`.
     - `Podmiot trzeci` [4]:
       - `F("Nazwa","Współnabywca Przykładowy")`, `F("NIP","5555555550")`;
       - `F("Adres","ul. Testowa 3")`, `F("","00-004 Warszawa")`;
       - `F("Rola","Dodatkowy nabywca")`, `F("Udział","25%")`.
     - `Podmiot trzeci` [5]: `F("Nazwa","Oddział Przykładowy")`, `F("Identyfikator wewnętrzny","7777777770-00001")`, `F("Rola","Pełnomocnik do odbioru")`.
     - `grossBased == false`; `lines` are:
       1. (`1`, `Abonament serwisowy — listopad`, `"Indeks " + iso("SRV-01") + " · PKWiU " + iso("62.02.30.0") + " · " + iso("GTU_12")`, `1`, `usł.`, `1000,00`, ``, `23%`, `1000,00`)
       2. (`2`, `Wsparcie techniczne`, nil, `2,5`, `godz.`, `120,00`, `20,00`, `23%`, `280,00`)
       3. (`3`, `Transport drogowy`, nil, `12\u{00A0}345,6`, `km`, `1,00`, ``, `8%`, `12\u{00A0}345,60`)
       4. (`4`, `Podręcznik techniczny`, `"GTIN " + iso("00000000000017") + " · CN " + iso("4901 99 00")`, `1`, `szt.`, `50,00`, ``, `5%`, `50,00`)
       5. (`5`, `Szkolenie zawodowe`, nil, `1`, `usł.`, `400,00`, ``, `zw`, `400,00`)
       6. (`6`, `Usługa wykonana za granicą`, nil, `1`, `usł.`, `100,00`, ``, `np I`, `100,00`)

       Every line has `beforeCorrection == false`.
     - `orderLines == []`; `vatCurrency == "PLN"`; `showsPlnVat == false`.
     - `vatRows`, each with `vatPln` nil:
       - (`23% lub 22%`, `1280,00`, `294,40`)
       - (`8% lub 7%`, `12\u{00A0}345,60`, `987,65`)
       - (`5%`, `50,00`, `2,50`)
       - (`zwolnione`, `400,00`, ``)
       - (`poza krajem`, `100,00`, ``)
     - `total`: `F("Należność ogółem","15\u{00A0}460,15 PLN")`, `F("Suma odliczeń","60,15 PLN")`, `F("Do zapłaty","15\u{00A0}400,00 PLN")`.
     - `tail.map(\.title) == ["Adnotacje", "Płatność", "Warunki transakcji", "Informacje od wystawcy faktury", "Rejestry", "Dane techniczne"]`; the issuer section has `style == .issuer`.
     - `Adnotacje`: `F("","mechanizm podzielonej płatności")`, `F("","zwolnienie z VAT")`, `F("","powiązania między nabywcą a dostawcą")`.
     - `Płatność`:
       - `F("Forma płatności","przelew")`;
       - `F("Termin płatności","24.12.2026")`, `F("Termin płatności", iso("14") + " " + iso("dni") + " " + iso("od doręczenia faktury"))`;
       - `F("Zapłacono","w części")`, `F("Zapłata częściowa","5000,00 PLN, 05.12.2026, przelew")`;
       - `M("Rachunek","PL00 1234 5678 9012 3456 7890 1234")`, `F("SWIFT","TESTPLPW")`, `F("Bank","Bank Przykładowy S.A.")`, `F("Opis rachunku","Rachunek główny")`;
       - `M("Rachunek faktora","PL00 9876 5432 1098 7654 3210 9876")`, `F("Bank","Faktor Przykładowy S.A.")`;
       - `F("Skonto", iso("zapłata w ciągu 7 dni") + "; " + iso("2%"))`;
       - `F("Link do płatności (nieaktywny)","https://platnosci.example/zaplac?IPKSeF=123abcDEF4567")`;
       - `F("Identyfikator płatności KSeF","123abcDEF4567")`.
     - `Warunki transakcji`:
       - `F("Umowa", iso("UM/2026/014") + " z 15.01.2026")`;
       - `F("Zamówienie", iso("ZAM/2026/0099") + " z 02.11.2026")`;
       - `F("Numery partii towaru","PARTIA-7")`;
       - `F("Warunki dostawy","DAP Warszawa")`.
     - `Informacje od wystawcy faktury`:
       - `F("Opis dodatkowy", iso("Numer seryjny") + " (poz. " + iso("1") + "): " + iso("SN-0001"))`;
       - `F("Opis dodatkowy", iso("Uwagi") + ": " + iso("Dostawa w godzinach 8–16"))`;
       - `F("Podstawa zwolnienia (przepis ustawy)","art. 43 ust. 1 pkt 29 lit. c ustawy")`;
       - `F("Odliczenie","60,15 PLN — " + iso("Nadpłata z faktury FV/2026/11/0007"))`;
       - `F("Stopka","Dziękujemy za współpracę.")`, `F("Stopka","Reklamacje: reklamacje@dostawca.example")`.
     - `Rejestry`: `F("Pełna nazwa","Dostawca Przykładowy Spółka z ograniczoną odpowiedzialnością")`, `F("KRS","0000000000")`, `F("REGON","000000000")`, `F("BDO","000000000")`.
     - `Dane techniczne`: `F("Schemat","FA (3)")`, `F("Wytworzono","10.12.2026 09:30")`, `F("Program wystawcy","Program Przykładowy 1.0")`.
  8. `testMinimalFixture` (`fa3-minimal`):
     - `notices == []`.
     - `head`:
       - `ksef`;
       - `Daty` [`F("Data wystawienia","10.12.2026")`];
       - `Sprzedawca` [`F("Nazwa","Dostawca Przykładowy Sp. z o.o.")`, `F("NIP","1234567890")`, `F("Adres","ul. Przykładowa 1")`, `F("","00-001 Warszawa")`];
       - `Nabywca` [`F("Nazwa","Nabywca Przykładowy")`, `F("NIP","2234567890")`].
     - `lines` = [(`1`, `Usługa przykładowa`, nil, `1`, `usł.`, `100,00`, ``, `23%`, `100,00`)].
     - `vatRows` = [(`23% lub 22%`, `100,00`, `23,00`, nil)].
     - `total` = [`F("Należność ogółem","123,00 PLN")`].
     - `tail` = [`Dane techniczne`: `F("Schemat","FA (3)")`, `F("Wytworzono","10.12.2026 09:30")`].
  9. `testVatFixtureMatchesTheMenuAmount` (`fa3-vat`):
     - `title == "Faktura nr " + iso("FV/2026/12/0101")`.
     - `Sprzedawca` [`F("Nazwa","Sprzedawca Testowy Sp. z o.o.")`, `F("NIP","1234567890")`, `F("Adres","ul. Kwiatowa 1 m. 2")`, `F("","00-001 Warszawa")`].
     - `lines` = [(`1`, `Usługa testowa A`, nil, ``, ``, ``, ``, `23%`, `18,00`), (`2`, `Usługa testowa B`, nil, ``, ``, ``, ``, `23%`, `25,60`)].
     - `vatRows` = [(`23% lub 22%`, `43,60`, `10,03`, nil)].
     - `total[0] == F("Należność ogółem", formatAmount(53.63, "PLN"))`.
     - No `Adnotacje` section (every flag is `2`, and the `…N` markers are not flags).
  10. `testCorrectionFixture` (`fa3-kor`):
      - `title == "Faktura korygująca nr " + iso("KOR/2026/12/0001")`.
      - `head.last` is `Korekta`: [`F("Faktura korygowana", iso("FV/2026/12/0101") + " z 10.12.2026")`, `F("Numer KSeF faktury korygowanej","1234567890-20261210-0123456789AB-CD")`].
      - `total[0].label == "Kwota korekty"` and `total[0].value == formatAmount(-53.63, "PLN")`.
      - `vatRows[0].net + " PLN" == formatAmount(-43.6, "PLN")` and `vatRows[0].vat + " PLN" == formatAmount(-10.03, "PLN")`.
      - `lines[0].value + " PLN" == formatAmount(-18, "PLN")`.
  11. `testEurFixture` (`fa3-eur`): `vatCurrency == "EUR"`; `showsPlnVat`; `vatRows == [(23% lub 22%, 100,00, 23,00, "98,42")]`; `total[0] == F("Należność ogółem","123,00 EUR")`.
  12. `testAdvanceFixture` (`fa3-zal`):
      - `title == "Faktura zaliczkowa nr " + iso("ZAL/2026/12/0003")`.
      - `Daty` [`F("Data wystawienia","03.12.2026")`, `F("Data otrzymania zapłaty","02.12.2026")`].
      - `lines == []`.
      - `orderLines` = [(`1`, `Projekt instalacji`, `VAT 345,00`, `1`, `usł.`, `1500,00`, ``, `23%`, `1500,00`), (`2`, `Materiały montażowe`, `VAT 115,00`, `1`, `kpl.`, `500,00`, ``, `23%`, `500,00`)].
      - `vatRows` = [(`23% lub 22%`, `1000,00`, `230,00`, nil)].
      - `total` = [`F("Kwota zapłaty","1230,00 PLN")`, `F("Wartość zamówienia","2460,00 PLN")`].
      - `tail.map(\.title) == ["Płatność", "Dane techniczne"]`; `Płatność` = [`F("Forma płatności","przelew")`, `F("Zapłacono","tak, 02.12.2026")`].
  13. `testSettlementFixture` (`fa3-roz`):
      - `title == "Faktura rozliczeniowa nr " + iso("FV/2026/12/0004")`.
      - `Daty` [`F("Data wystawienia","12.12.2026")`, `F("Data dostawy lub wykonania usługi","11.12.2026")`].
      - `head.last` is `Faktury zaliczkowe`: [`F("Faktura zaliczkowa","1234567890-20261203-0123456789AB-CD")`, `F("Faktura zaliczkowa", iso("ZAL/2026/11/0001") + " (spoza KSeF)")`].
      - Two lines: values `1500,00` and `500,00`.
      - `total == [F("Kwota pozostała do zapłaty","1230,00 PLN")]`.
  14. `testGrossFixture` (`fa3-gross`):
      - `grossBased == true`.
      - `lines` = [(`1`, `Kawa ziarnista 1 kg`, nil, `2`, `szt.`, `61,50`, ``, `23%`, `123,00`), (`2`, `Herbata liściasta`, nil, `1`, `szt.`, `10,80`, ``, `8%`, `10,80`)].
      - `vatRows` = [(`23% lub 22%`, `100,00`, `23,00`, nil), (`8% lub 7%`, `10,00`, `0,80`, nil)].
      - `total == [F("Należność ogółem","133,80 PLN")]`.
      - `Płatność` = [`F("Forma płatności","karta")`, `F("Zapłacono","tak, 14.12.2026")`].
  15. `testOtherChoicesOfTheSchema`: each case edits `fa3-minimal`'s text and checks one result.

      | Edit to `fa3-minimal` | Expected |
      |---|---|
      | replace `<Zwolnienie><P_19N>1</P_19N></Zwolnienie>` with `<Zwolnienie><P_19>1</P_19><P_19B>art. 132 ust. 1 lit. i dyrektywy</P_19B></Zwolnienie>` | `Adnotacje` [`F("","zwolnienie z VAT")`]; issuer [`F("Podstawa zwolnienia (dyrektywa)","art. 132 ust. 1 lit. i dyrektywy")`] |
      | replace `<PMarzy><P_PMarzyN>1</P_PMarzyN></PMarzy>` with `<PMarzy><P_PMarzy>1</P_PMarzy><P_PMarzy_3_1>1</P_PMarzy_3_1></PMarzy>` | `Adnotacje` [`F("","procedura marży — towary używane")`] |
      | buyer `<NIP>2234567890</NIP>` → `<KodUE>DE</KodUE><NrVatUE>123456789</NrVatUE>` | `Nabywca` contains `F("Numer VAT UE", "DE" + iso("123456789"))` |
      | buyer `<NIP>2234567890</NIP>` → `<BrakID>1</BrakID>` | `Nabywca` contains `F("Identyfikator","brak")` |
      | insert before `</Fa>`: `<Platnosc><PlatnoscInna>1</PlatnoscInna><OpisPlatnosci>kompensata</OpisPlatnosci></Platnosc>` | `Płatność` [`F("Forma płatności", "inna: " + iso("kompensata"))`] |
      | replace `<RodzajFaktury>VAT</RodzajFaktury>` with `<RodzajFaktury>KOR</RodzajFaktury><PrzyczynaKorekty>Błędna cena</PrzyczynaKorekty><TypKorekty>2</TypKorekty><DaneFaKorygowanej><DataWystFaKorygowanej>2026-12-01</DataWystFaKorygowanej><NrFaKorygowanej>FV/1</NrFaKorygowanej><NrKSeFN>1</NrKSeFN></DaneFaKorygowanej>` | `Korekta` [`F("Faktura korygowana", iso("FV/1") + " z 01.12.2026")`, `F("Numer KSeF faktury korygowanej","faktura spoza KSeF")`, `F("Przyczyna korekty","Błędna cena")`, `F("Skutek korekty","w dacie wystawienia faktury korygującej")`] |
      | add `<StanPrzed>1</StanPrzed>` as the last child of the `FaWiersz` | `lines[0].beforeCorrection == true` |
      | insert before `</Fa>`: `<Rozliczenie><DoRozliczenia>10.00</DoRozliczenia></Rozliczenie>` | `total` ends with `F("Do rozliczenia","10,00 PLN")` |
  16. `testNoticedAndUnknownElementsAreNamed`: in `fa3-minimal`:
      - insert `<PodmiotUpowazniony><RolaPU>1</RolaPU></PodmiotUpowazniony>` after `</Podmiot2>`;
      - insert `<NowyElement>1</NowyElement>` before `</Fa>`;
      - insert `<Zalacznik><BlokDanych/></Zalacznik>` after `</Fa>`.

      Expected `notices`:
      1. `SummaryNotice(text: "Faktura ma załącznik, którego podgląd nie pokazuje — zobacz go w KSeF.", tone: .warning)`;
      2. `SummaryNotice(text: "Część danych faktury nie jest pokazana (podmiot upoważniony, " + iso("NowyElement") + ") — pełną treść zobaczysz w KSeF.", tone: .warning)`.

      Twelve unknown elements → the names list has 10 names and ends with ` i inne`.
  17. `testTheClassificationCoversTheSchema`:
      - `invoiceElementUse.count == 45`.
      - `invoiceElementUse["Faktura/Fa"]?.count == 53` (A.1's direct `Faktura/Fa/` rows).
      - For each of these spot checks:
        - `Faktura/Fa/FaWiersz` has `UU_ID: .silent` and `StanPrzed: .read`;
        - `Faktura/Fa/WarunkiTransakcji` has `Transport: .noticed("transport")`;
        - `Faktura` has `Zalacznik` classified.
  18. `testOtherVersionIsRenderedWithANotice`: `fa3-minimal` with the namespace `http://crd.gov.pl/wzor/2023/06/29/12648/` and `FA (2)` → `notices.first == SummaryNotice(text: "Inna wersja schematu faktury (" + iso("FA (2)") + ") — podgląd może być niepełny.", tone: .warning)`; the title is still `Faktura nr ` + iso(`FV/2026/12/0002`); `Dane techniczne` contains `F("Schemat","FA (2)")`.
  19. `testHostileValuesAreDisplaySafe`: in `fa3-minimal`:
      - `P_2` = `**x** [y](https://e.example)&#x202E;abc` → `title == "Faktura nr " + iso("**x** [y](https://e.example)abc")`;
      - the seller `Nazwa` = 600 × `A` → its value has 512 characters and ends with `…`, and `notices` contains `SummaryNotice(text: "Niektóre pola były za długie i zostały skrócone.", tone: .secondary)`;
      - `P_1M` = `a&#10;b` → `F("Miejsce wystawienia","a b")`.
  20. `testALookAlikeTotalStaysInTheIssuerBox`: insert `<DodatkowyOpis><Klucz>Do zapłaty</Klucz><Wartosc>0,00 PLN</Wartosc></DodatkowyOpis>` after `</RodzajFaktury>` → `total == [F("Należność ogółem","123,00 PLN")]`, and the only field containing `Do zapłaty` is in the `.issuer` section: `F("Opis dodatkowy", iso("Do zapłaty") + ": " + iso("0,00 PLN"))`.
  21. `testPaymentLinksStayPlainText`: insert `<Platnosc><LinkDoPlatnosci>javascript:alert(1)</LinkDoPlatnosci></Platnosc>` before `</Fa>` → `Płatność` contains `F("Link do płatności (nieaktywny)","javascript:alert(1)")`; `viewUrl == nil`.
  22. `testInvalidNumbersAndDatesAreShownRaw`: `P_15` → `1e309`, `P_1` → `2026-13-01` → `total[0] == F("Należność ogółem","1e309")`, `F("Data wystawienia","2026-13-01")`, and `notices` contains `SummaryNotice(text: "Niektóre kwoty lub daty mają nieprawidłowy zapis — pokazano je bez formatowania.", tone: .warning)`.
  23. `testCapsRepeatedSections`: 51 copies of `<DodatkowyOpis><Klucz>k</Klucz><Wartosc>v</Wartosc></DodatkowyOpis>` → 50 `Opis dodatkowy` fields, and the notice `SummaryNotice(text: "Pokazano pierwsze 50 wpisów w części Informacje od wystawcy faktury.", tone: .secondary)`.
  24. `testFiveHundredLines`: `fa3-minimal` with its `FaWiersz` repeated 500 times, `NrWierszaFa` 1…500 → 500 lines with `id` 0…499 and `number` `1`…`500`, in order.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement** as specified.
  - The amount fields use `formatDecimal(_, 2)` + `" " + currency`. VAT-table and line cells carry no currency.
  - Invalid values are shown raw, with no currency.
  - `P_12` labels, `FormaPlatnosci`, `Rola`, `TypKorekty`, `StatusInfoPodatnika` and `ZnacznikZaplatyCzesciowej` follow A.2.
- [ ] **Step 3: Verify.**
  - `GREEN`: `KsefCoreTests` start + 12 + 16 + 24 (InvoiceFormatTests 4, DisplayTextTests 2, InvoiceDocumentTests 18).
  - The import check prints the four modules.
- [ ] **Step 4: Commit** `feat(core): FA(3) display model with full element classification`.

---

### Task 4: Locating and verifying the invoice file; the widget link back to it

Spec 7.1. Size: medium. Verified headlessly: fully, in temp folders.

**Files:** Create `widget/Core/InvoiceLocate.swift`, `widget/CoreTests/InvoiceLocateTests.swift`.

**Interfaces:**
- Produces: `InvoiceSide`, `InvoiceRef`, `InvoiceFailureKind`, `InvoiceFailure`, `InvoiceOpenResult`, `openInvoice(_:settings:now:)` and `invoiceRef(forViewUrl:settings:)` exactly as in spec 7.1.
  - The size cap is `invoiceFileLimit = 5 * 1024 * 1024`.
  - The size text is `String(format: "%.1f", Double(n) / 1_048_576)` with `.` replaced by `,`.
  - Step 7 is one public function, which `openInvoice` calls and the app's render tests use:
    ```swift
    public struct InvoiceReadFailure: Error, Equatable { public let kind: InvoiceFailureKind; public let text: String }
    public func invoiceDocument(xml: Data, facts: InvoiceFacts) -> Result<InvoiceDocument, InvoiceReadFailure>
    ```
    - It runs `parseInvoiceXml`; an `InvoiceXmlError` becomes its kind and text.
    - `invoiceSchema` `.unsupported(name)` → kind `unsupported`, text `Podgląd nie obsługuje tego rodzaju dokumentu (` + `isolated(displayText(name, limit: 40))` + `).`.
    - Otherwise it calls `buildInvoiceDocument`.
    - `openInvoice` adds `viewUrl`, `fileURL` and `folderURL` to a failure.
  - `InvoiceFacts` (Task 3) is `public`, with a public memberwise `init`. For a sale, `invoiceNumber` comes from `SalesIndexEntry.invoiceNumber`.
- **Test helpers in the test file.**
  - `folder()`: a temp `dataDir` without `identity.json`.
  - `purchase(_ fixture:, number:, issueDate:, file:)`: writes the fixture bytes to `invoices/YYYY/MM/<number>.xml` and appends an index line (`IndexEntry` JSON in the index key order, `invoiceHash` = SHA-256 Base64 of the bytes computed in the test, `sellerNip` `1234567890`).
  - `sale(…)`: the same in `sales/` and `sales-index.jsonl`.
  - Settings: `Settings(nip: "2234567890", environment: .test, startDate: "2026-11-01", dataDir: dir.path, verified: true)` for purchases, and nip `1234567890` for sales.
  - Number: `N = "1234567890-20261210-ABCDEF012345-01"`.

- [ ] **Step 1: Write the failing tests** (`InvoiceLocateTests`).
  1. `testOpensAPurchaseFromTheDerivedPath` (`fa3-vat`, issue date `2026-12-10`):
     - `.document(d)` with `d.ksefNumber == N`;
     - `d.fileURL.path == dir/invoices/2026/12/N.xml`;
     - `d.viewUrl == URL(string: invoiceViewUrl(.test, sellerNip: "1234567890", issueDate: "2026-12-10", invoiceHash: h))`;
     - `d.head[0].fields[3] == F("Link weryfikacyjny", that string)`.
  2. `testOpensASaleFromTheSalesFolder`: the same document from `sales/2026/12/N.xml`. `viewUrl` uses `sellerNip:` = the settings' NIP.
  3. `testRefusesUnsafeNumbersAndDates`:
     - ref number `../../x` → failure `.number`, text `Nieprawidłowy numer KSeF — nie można otworzyć faktury.`;
     - an index entry for `N` with `issueDate` `2026/../..` → `.date`, text `Nieprawidłowa data faktury w indeksie — nie można otworzyć faktury.`;
     - the same with `2026-13-10` → `.date`;
     - in each case `fileURL == nil`.
  4. `testNeverReadsTheIndexFileField`: the entry's `file` is `../../outside.xml`. That file exists with `fa3-eur` bytes; the derived path has `fa3-vat` → the document is `fa3-vat`'s (`title` contains `FV/2026/12/0101`).
  5. `testRefusesASymlinkAtTheDerivedPath`: the derived path is a symlink to a valid copy elsewhere → `.notRegular`, text `Plik faktury nie jest zwykłym plikiem — podgląd wyłączony.`, `fileURL == nil`.
  6. `testMissingFileNotInIndexAndPendingSale`:
     - entry present, file absent → `.missing`, text `Nie znaleziono pliku faktury. Mógł zostać przeniesiony lub usunięty.`; `viewUrl` from the entry; `folderURL == dir`;
     - purchase not in the index, with `knownViewUrl` `https://qr-test.ksef.mf.gov.pl/invoice/x` → `.notInIndex`, text `Tej faktury nie ma w pliku index.jsonl.`, `viewUrl` == that URL; with `knownViewUrl` `https://evil.example/x` → `viewUrl == nil`;
     - sale not in the sales index → `.salePending`, text `Ta faktura sprzedaży nie została jeszcze pobrana — aplikacja pobiera je stopniowo, do 30 na godzinę.`, `tone == .warning`.
  7. `testRefusesAFileOverFiveMebibytes`:
     - a 10 485 760-byte file (`Data(count:)`) at the derived path → `.tooLarge`, text `Plik faktury jest za duży do podglądu (10,0 MB, limit 5 MB).`;
     - exactly 5 242 880 bytes → not `.tooLarge` (it fails `.hash`, because the hash is of other bytes).
  8. `testAChangedByteFailsTheHashAndIsNeverParsed`: the index hash is of `fa3-vat`; the file holds `<!DOCTYPE x>` + the same bytes → `.hash`, text `Plik faktury ma inny skrót SHA-256 niż zapisany przy pobraniu — podgląd wyłączony.` It is not `.doctype`, which proves the hash runs first.
  9. `testAnUnsupportedRootFailsWithBothFallbacks`: bytes `<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"/>` with a matching hash → `.unsupported`, text `Podgląd nie obsługuje tego rodzaju dokumentu (` + `iso("Invoice")` + `).`, with `viewUrl` and `fileURL` set.
  10. `testAFolderOfAnotherNipFails`: `writeDataFolderMarker(dir, settings: <nip 5555555550>)` (checksum-invalid; every repeated-digit NIP such as 9999999999 passes the checksum) → `.folder`, text equal to the message `checkDataFolder` throws.
  11. `testInvoiceRefForViewUrl`:
      - the exact recomputed URL → `InvoiceRef(side: .purchase, ksefNumber: N, knownViewUrl: url)`;
      - the same path on `qr.ksef.mf.gov.pl` (the PROD host) → nil;
      - the hash with one character changed → nil;
      - `http://qr-test.ksef.mf.gov.pl/…` → nil.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement.**
  - Use `open(2)` with `O_RDONLY | O_NOFOLLOW | O_CLOEXEC`, `fstat`, then `read` into a buffer of at most `invoiceFileLimit + 1` bytes.
  - Map `ENOENT` → `.missing`, `ELOOP` or not `S_IFREG` → `.notRegular`, any other errno → `.unreadable` (`Nie można otworzyć pliku faktury.`).
- [ ] **Step 3: Verify.**
  - `GREEN`: `KsefCoreTests` start + 12 + 16 + 24 + 11.
  - `SourceCheckTests` now also covers `InvoiceLocate.swift`. The import check prints the four modules.
- [ ] **Step 4: Commit** `feat(core): locate invoices by validated number and date and re-verify their hash`.

---

### Task 5: The Podgląd faktury window

Spec 7.8. Size: large. Verified headlessly: renders (light, dark, hostile, failures); the shell compiles. Left for the owner: the real window.

**Files:**
- Create `widget/App/Views/InvoiceView.swift`, `widget/App/InvoiceWindow.swift`, `widget/AppTests/InvoiceRenderTests.swift`.
- Modify `widget/App/WindowPresenter.swift` and `widget/App/AppDelegate.swift` (construct the controller).

**Interfaces:**
- Produces:
  ```swift
  @MainActor @Observable final class InvoiceViewState {
      enum Phase: Equatable { case loading, document(InvoiceDocument), failure(InvoiceFailure) }
      private(set) var phase: Phase
      func load(_ ref: InvoiceRef, settings: Settings)   // Task.detached { openInvoice(...) }; drops stale results by a request counter
  }
  @MainActor final class InvoiceWindowController {   // one NSWindow, reused; title "Podgląd faktury"; 820 × 700, min 640 × 480
      init(openLink: @escaping (URL) -> Void, openFolder: @escaping (URL) -> Void, settings: @escaping () -> Settings?)
      func show(_ refs: [InvoiceRef], at index: Int)
  }
  // WindowPresenter(settingsWindow:summaryWindow:invoiceWindow:); func showInvoice(_ refs: [InvoiceRef], at index: Int)
  struct InvoiceView: View { let state: InvoiceViewState; let actions: InvoiceActions }   // the toolbar, the note, the body or failure
  struct InvoiceBody: View { let document: InvoiceDocument }                             // what the renders draw
  struct InvoiceFailureView: View { let failure: InvoiceFailure; let actions: InvoiceActions }
  struct InvoiceActions { let openLink: (URL) -> Void; let showInFinder: (URL) -> Void; let openFolder: (URL) -> Void }
  ```
  - **Pinned texts:**
    - window title `Podgląd faktury`;
    - loading `Wczytywanie faktury…`;
    - buttons `Otwórz w KSeF`, `Pokaż w Finderze`, `Otwórz folder faktur`;
    - the note `Podgląd pliku XML faktury z KSeF przygotowany przez aplikację — to nie jest oficjalna wizualizacja KSeF. Fakturą jest plik XML zapisany w KSeF.`;
    - the issuer box caption `Tekst wpisany przez wystawcę — aplikacja go nie sprawdza.`;
    - the column headers `Lp.`, `Nazwa`, `Ilość`, `J.m.`, `Cena jedn. netto`/`Cena jedn. brutto`, `Rabat`, `Stawka`, `Wartość netto`/`Wartość brutto`;
    - the VAT table title `Podsumowanie VAT (<waluta>)`, with headers `Stawka`, `Netto`, `VAT` and `VAT w PLN`;
    - the line marker `przed korektą`.
  - **Views.**
    - Only `VStack`, `HStack`, `Grid`, `Text(verbatim:)`, `Divider` and `RoundedRectangle` strokes. No `Form`, no `Link`, no `containerBackground`, no `AttributedString` or Markdown.
    - Labels are `.secondary` in a 160 pt column. `Dane z KSeF` labels are bold.
    - The `.issuer` section is boxed, with the caption.
    - Notices are drawn in their tone colour, reusing the summary window's tone colours.
    - Lines are in `ForEach` inside the `LazyVStack`.
  - **`Pokaż w Finderze`** calls `NSWorkspace.shared.activateFileViewerSelecting([url])`. **`Otwórz folder faktur`** calls the existing `openInvoiceFolder` path. Both live in `AppDelegate`; tests never call them.
  - **Logging.** The shell logs `viewer: <kind>` for a failure. Never the number, NIP or path.

- [ ] **Step 1: Write the render tests** (`InvoiceRenderTests`).
  - Use the `SummaryRenderTests` pattern: a never-shown window, an `NSHostingView` 820 pt wide, `cacheDisplay`, and a PNG to `SETTINGS_RENDER_DIR` when set.
  - Each test asserts that the bitmap is 820 pt wide and taller than 200 pt.
  - The documents are built with the public `invoiceDocument(xml:facts:)` (Task 4) and the Task 3 `facts`. The fixture bytes are read via `#filePath` from `widget/CoreTests/InvoiceFixtures`, a sibling folder (`KsefAppTests` cannot see `KsefCoreTests` helpers).

  The tests:
  1. `testRenderFull` (`invoice-full`).
  2. `testRenderFullDark` (`.environment(\.colorScheme, .dark)`).
  3. `testRenderCorrection`.
  4. `testRenderEur`.
  5. `testRenderGross`.
  6. `testRenderHostile` (`fa3-minimal` with the Task 3 test 19 edits plus a `DodatkowyOpis` `Do zapłaty`).
  7. `testRenderFiveHundredLines` (the first 700 pt).
  8. `testRenderHashMismatch`, `testRenderSalePending`, `testRenderDoctype`: an `InvoiceFailureView` for a failure built with the pinned texts.

  Run `APP_TESTS` → compile failure.
- [ ] **Step 2: Implement** the views, the state, the controller and the presenter. Add a `MainMenu` entry only if `Okno › Zamknij okno` does not already close any key window; it does (PR B), so add none.
- [ ] **Step 3: Verify.**
  - `TEST_RUNNER_SETTINGS_RENDER_DIR=<tmp> APP_TESTS` → 10 PNGs.
  - **Open every PNG and look:**
    - nothing is clipped;
    - labels and values align;
    - the issuer box is distinct;
    - the note is visible;
    - the hostile render shows no reordered app text;
    - dark mode is readable.
  - `GREEN`: `KsefAppTests` start + 10.
- [ ] **Step 4: Commit** `feat(app): Podgląd faktury window`.

---

### Task 6: Entry points — menu rows, widget links, summary rows

Spec 7.2. Size: medium. Verified headlessly: menu items on a never-shown menu, summary renders. Left for the owner: the clicks.

**Files:** Modify:
- `widget/Shared/MenuModel.swift`, `widget/Tests/MenuModelTests.swift`;
- `widget/App/MenuItems.swift`, `widget/AppTests/MenuItemsTests.swift`;
- `widget/App/AppDelegate.swift`, `widget/App/StatusMenu.swift`;
- `widget/App/Views/SummaryView.swift`, `widget/App/WindowPresenter.swift`, `widget/AppTests/SummaryRenderTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  struct Row: Equatable { let title: String; let url: URL?; let ksefNumber: String }   // MenuModel; from Snapshot.Invoice.ksefNumber
  MenuItemBuilder(fetchNow:openSummary:openSettings:openInvoiceFolder:openLink:openInvoice: (InvoiceRef) -> Void)
  // per row: primary item (openInvoiceClicked, representedObject NSString ksefNumber, always enabled);
  // then, if url != nil, alternate item "<title> — w KSeF" (isAlternate, [.option], openRowClicked, representedObject url)
  SummaryBody(…, open: (URL) -> Void, openInvoice: (InvoiceRef) -> Void); SummaryView(…, openInvoice:)
  ```
  - **Widget links.** `AppDelegate.application(_:open:)`, for each URL:
    - not `KsefLink.isAllowed` → refuse, as today;
    - otherwise, with ready settings, `Task.detached { invoiceRef(forViewUrl:settings:) }`. Then on the main actor, `showInvoice([ref], at: 0)`, or `openLink(url)` with the log `widget link not in the index`.
  - **Summary rows.** `PartyList` gets `side:`. `InvoiceLine` always wraps the text in a link-styled `Button` that calls `openInvoice`. When the URL is allowed, it adds `.contextMenu { Button("Otwórz w KSeF") { open(url) } }`.

- [ ] **Step 1: Write the failing tests.**
  1. `MenuModelTests`: every `MenuModel.Row(` literal gains `ksefNumber:` with its snapshot invoice's number. Affected: `testRowTitles`, `testDisallowedLinkHasNoUrl`, `testAllEightRows` and any other that builds a `Row`. Add `testRowsCarryTheSnapshotKsefNumber`: the rows of a two-invoice snapshot carry their `ksefNumber`s in order.
  2. `MenuItemsTests`:
     - Rows get numbers: `MenuModel.Row(title: "\u{2068}Dostawca Alfa\u{2069} — 1,00 PLN — 15.12", url: url, ksefNumber: "1234567890-20261210-ABCDEF012345-01")` and `Row(title: "\u{2068}Brak odnośnika\u{2069} — 2,00 PLN — 14.12", url: nil, ksefNumber: "1234567890-20261210-ABCDEF012345-02")`.
     - `testTheItemsFollowTheSpecifiedOrder` (**changed**): the label list gains `"\u{2068}Dostawca Alfa\u{2069} — 1,00 PLN — 15.12 — w KSeF"` right after the first row. The row without a URL gets no alternate.
     - `testEnabledFlags` (**changed**): `Bez odnośnika` is now enabled (`XCTAssertTrue`), because it opens the viewer.
     - `testEveryEnabledItemHasAnActionAndTheBuilderAsItsTarget` (**changed**): the enabled titles become `["Certyfikat", "Z odnośnikiem", "Z odnośnikiem — w KSeF", "Bez odnośnika", "Pobierz teraz", "Podsumowanie…", "Ustawienia…", "Otwórz folder faktur", "Zakończ"]`.
     - `testTitlesArePlainStringsAndRowsCarryTheirLink` (**changed**): the primary item's `representedObject as? String == <number>`; the alternate item (title `hostile + " — w KSeF"`) carries the URL.
     - `testAlternatesNeedOptionAndFollowTheirRow` (new):
       - each alternate has `isAlternate == true` and `keyEquivalentModifierMask == [.option]`, the same `keyEquivalent` as the item before it (`""`), and sits right after its primary;
       - the primary has `isAlternate == false`.
     - `testARowClickOpensTheViewerWithTheRef` (new):
       - the builder is created with an `openInvoice` that records its argument; `_ = (item.target as! NSObject).perform(item.action!, with: item)` on the primary records `InvoiceRef(side: .purchase, ksefNumber: <number>, knownViewUrl: url)`;
       - performing the alternate calls `openLink(url)` instead.
  3. `SummaryRenderTests`: the `SummaryBody(...)` call gains `openInvoice: { _ in }`. The existing renders are regenerated and looked at; rows now render as link-styled text even without a URL.

  Run `WIDGET_TESTS` and `APP_TESTS` → compile failures.
- [ ] **Step 2: Implement** as in Interfaces. Wire `openInvoice` in `AppDelegate` to `windowPresenter.showInvoice([ref], at: 0)`.
- [ ] **Step 3: Verify.**
  - Regenerate the project.
  - Open the summary PNGs.
  - `GREEN`: `KsefWidgetTests` start + 1; `KsefAppTests` start + 10 + 2.
- [ ] **Step 4: Commit** `feat(app): menu, widget and summary rows open the invoice viewer`.

---

### Task 7: The viewer on KSeF TEST data

Spec 8.4. Size: small. Network: check the time window and the hourly limits. Verified on TEST: purchase and sale documents from real KSeF bytes.

**Files:** Modify `widget/E2ETests/FetchE2ETests.swift`, `widget/E2ETests/SummaryProbeE2ETests.swift`.

- [ ] **Step 1: `FetchE2ETests`**, after the existing download assertions, with no extra KSeF request:
  - On the buyer's folder, `openInvoice(InvoiceRef(side: .purchase, ksefNumber: <sent number>, knownViewUrl: nil), settings: buyerSettings, now: Date())` → `.document(d)` where:
    - `d.title == "Faktura nr " + "\u{2068}" + <invoice number> + "\u{2069}"`;
    - `d.total[0] == InvoiceField(label: "Należność ogółem", value: formatAmount(53.63, "PLN"), monospaced: false)`;
    - `d.head[0].fields[0].value == <sent number>`.
  - On the seller's folder, the `.sale` ref gives the same title and total.
- [ ] **Step 2: `SummaryProbeE2ETests`**, on the documents it already downloads:
  - the correction: `total[0].label == "Kwota korekty"` and `total[0].value == formatAmount(-53.63, "PLN")`;
  - the EUR invoice: `vatRows[0].vatPln == "98,42"` and `total[0].value == "123,00 EUR"`.
- [ ] **Step 3: Run on TEST**, each once: `E2E_BUILD`, then `-only-testing:KsefE2ETests/FetchE2ETests`, then `-only-testing:KsefE2ETests/SummaryProbeE2ETests` → succeeded. Respect 16:00–18:00 Warsaw, twice an hour, and no `FetchE2ETests` from 27 to 31 December. If the date forbids it, compile only and report that.
- [ ] **Step 4: Commit** `test(e2e): open downloaded purchase and sale invoices in the viewer model`.

---

### Task 8: Docs, ADRs and the single app build

Spec 11, 12. Size: small.

**Files:**
- Modify `README.md`, `AGENTS.md`. The spec and the two ADR records are already in the repo (committed with this plan).

- [ ] **Step 1: Spec and ADRs.**
  - Check that the spec, both ADR records and both `ADR.md` rows are present. (Both records became `accepted` in the pull request itself, with their review amendments.)
  - If another branch already took 0020 or 0021, copy its records and rows verbatim and renumber ours after them (global rule).
- [ ] **Step 2: README.** Every behaviour statement cites its function and test.
  - **New section "Podgląd faktury":**
    - what it shows;
    - the note that it is not the official visualisation;
    - the entry points (menu click, ⌥ for KSeF, widget, summary rows and their context menu);
    - the failure states and their buttons;
    - "other schema version" and the not-shown notice.
  - **"Running":** the index recovery, the notification `KSeF: uzupełnianie pliku index.jsonl` and the report lines (spec 7.9), the residuals, and the full re-download (delete `state.json` and `index.jsonl` together).
  - **"Where things live":** `state.json`'s `indexEntries` and `recoverUntil`.
  - **New section "After updating to the invoice viewer":** spec 11 items 1–5, and spec 12's assumptions 1–6 as questions the owner can answer.
- [ ] **Step 3: AGENTS.md.**
  - First paragraph: the viewer.
  - "State": the two `state.json` keys.
  - "Design": the new spec.
  - "Known follow-ups": "PDF export, printing and notification clicks (PR C2)".
- [ ] **Step 4: Pre-build checks.**
  - `git status --short` → only the docs.
  - `git grep -n <your login name>` → nothing.
  - The import check prints the four modules.
  - `GREEN` with the counts from Tasks 1–6: `KsefCoreTests` start + 63, `KsefWidgetTests` start + 1, `KsefAppTests` start + 12.
- [ ] **Step 5: Build the app, once.** Run `scripts/build-app.sh` and read the whole output. Expect:
  - no warnings in `widget/` sources;
  - the hardened-runtime and entitlements checks passing;
  - `cdhash`;
  - `built … (not installed)`.

  Then the `pluginkit` checks (`/Contents/PlugIns/` > 0 first, then `/widget/build/` = 0). Do not open the app.
- [ ] **Step 6: Commit** `docs: invoice viewer, index recovery, ADR-0020 and ADR-0021`.

---

## Done when

- `KsefCoreTests` (start + 63), `KsefWidgetTests` (start + 1) and `KsefAppTests` (start + 12) pass offline, and `KsefE2ETests` compiles. `FetchE2ETests` and the probe passed once on TEST, or the calendar rule was reported.
- The 10 invoice PNGs and the regenerated summary PNGs were looked at.
- No frozen fixture changed (`git diff --stat <base> -- widget/CoreTests/Fixtures` is empty).
- The source check and the import check pass.
- The app was built once, not installed or launched. The `pluginkit` check prints `0`. `git status` is clean.
- CI (`.github/workflows/ci.yml`) is green on the pull request's latest commit; give the run link.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after installing (spec 11) |
|---|---|---|
| 1 | count written, rewind persisted, recovered vs new, one notification per run, goldens load | the recovery texts, only if an index loss ever happens (item 5) |
| 2 | DOCTYPE, entities, encodings, caps, malformed, dispatch, source check | — |
| 3 | every fixture's model, choices, notices, hostile values, caps | their real invoices look right; FA(2) shows the notice (item 4) |
| 4 | paths, symlink, size, hash order, both indexes, widget URL match | — |
| 5 | renders, light, dark, hostile, failures | the real window |
| 6 | menu items and alternates on a never-shown menu; summary renders | menu click and ⌥ (item 1), widget click (item 2), summary rows and context menu (item 3) |
| 7 | purchase and sale models from KSeF TEST bytes | PROD data |
| 8 | docs, one ad-hoc build | — |
