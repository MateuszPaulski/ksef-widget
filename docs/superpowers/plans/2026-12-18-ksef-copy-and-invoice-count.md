# KSeF Invoice Count Setting, KSeF Number Copy and Selectable Viewer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal (the owner's three requests, with the choices they made):**
1. **One setting, `Ostatnie faktury`,** says how many of the newest invoices the menu and the widget show. The widget shows min(setting, what its size fits). The default (8) keeps today's behaviour.
2. **A KSeF-number copy action** in **Podgląd faktury** (a `Kopiuj` button on the `Numer KSeF` row) and in the menu-bar menu (a ⌃ alternate of each invoice row). A plain click on a row still opens the viewer.
3. **Selectable viewer text.** Every value in the viewer can be selected and copied with ⌘C within its own field or cell. A `Kopiuj całą fakturę` button (⇧⌘C) copies the whole invoice as plain text.

**Architecture:**
- **Core, test-first:**
  - an optional `visibleInvoices` setting, clamped and never refused;
  - `buildSnapshot(…, limit:)`, so the snapshot carries exactly N rows, with no new snapshot key;
  - a full snapshot reader and `rewriteSnapshotRows`, which **Zapisz** uses to apply a new count at once, keeping every other field;
  - `copyableKsefNumber` (the only gate to the pasteboard for a KSeF number);
  - `invoicePlainText`, built from the same `invoiceBlocks` the screen shows, with the viewer's fixed labels moved to Core so the screen and the text cannot drift.
- **App (thin shell):**
  - the settings row and the post-save rewrite;
  - one `PlainTextPasteboard` writer, the only code that touches `NSPasteboard`;
  - the viewer buttons, `.textSelection(.enabled)` applied at the screen's call site only (the PDF never sees it), and the menu's ⌃ alternate.
- **Shared/ and the widget extension do not change.** Only widget tests are added.

**Tech stack:**
- Swift 6 (language mode 6.0), XcodeGen, `xcodebuild`, XCTest.
- Foundation, AppKit, SwiftUI, WidgetKit (App only).
- macOS 14.0 on Apple Silicon.

**Read first:**
- `AGENTS.md` (its rules are binding);
- `ADR.md`, ADR-0006, ADR-0015 and ADR-0020;
- the README sections `Set up`, `Running` (the menu list), `Desktop widget` and `Podgląd faktury`.

**Base:** branch `ksef-copy-and-count`, from `main` at `af680f3`.

## Decisions (with the reason for each)

### D1. The snapshot carries exactly N rows; no new snapshot key

- **The change:**
  - `buildSnapshot` gains `limit:`, and `run()` passes `settings.visibleInvoiceCount`.
  - The menu already lists every snapshot row (`MenuModel.make`).
  - The widget already draws `rows.prefix(rowLimit(isLarge:))` (`InvoiceListView`): 8 on the large widget, and 3 minus banner and footer on the medium one. That is min(N, what fits).
  - So `Shared/`, the extension and the widget's decoder stay byte-for-byte unchanged, and every existing widget render stays identical.
- **Compatibility in both directions:**
  - The new widget reading an old snapshot (8 rows) shows 8 or what fits.
  - An old build reading a new snapshot (1–20 rows) lists them all in the menu, shows what fits in the widget, and writes 8 again at its next run. Its `readPreviousRows` + `buildSnapshot` then cut to 8.
  - The frozen snapshot fixtures are untouched and still decode.
- **Rejected: a `visibleInvoices` snapshot key** with 20 rows always carried. It would add a persisted key forever and change `Shared/` and the sandboxed extension. It buys nothing that the row count does not already say.
- **Setup failures:** `reportSetupFailure` runs exactly when the settings may be unreadable, so it cannot know N. It keeps the previous rows as they are (`limit: visibleInvoicesRange.upperBound`), never cut to 8.

### D2. Range 1–20, default 8, clamped on read, never refused

- **The field:** `Settings.visibleInvoices: Int?`.
  - Missing means 8. It decodes through the synthesized `Codable` (`decodeIfPresent` for an optional).
  - `visibleInvoiceCount` clamps it to 1…20.
- **Clamped, never refused:**
  - `Settings.validate` does **not** check it: `SettingsFile.load` turns any `validate` error into `Uszkodzony plik ustawień`, which would fail every run.
  - A wrong JSON type (for example a string) still fails decoding, as `vatPeriod: "yearly"` does today. That is consistent with the existing keys, and the test pins it.
- **Writing:** `SettingsFile.save` writes the key last and only when set. Otherwise `runCheck()` (which loads and re-saves) would drop it, and `SettingsTests.testSavesTheEstimateKeysOnlyWhenSet` pins the file's suffix when it is unset.
- **The draft:** `SettingsDraft.visibleInvoices: Int?` defaults to nil, meaning "keep the previous value" (ADR-0015 rule 3). The window always passes a value.

### D3. Zapisz applies a changed count at once, without the network

After `saveSettings` succeeds, inside the gate that `SettingsWindowController.save()` already holds (a run writes the same file), the app calls `rewriteSnapshotRows`:
- **When it applies:** only when all of these hold:
  - a previous settings file existed;
  - the NIP, environment and invoice folder are unchanged;
  - the effective count changed.
- **What it does:**
  - It reads the snapshot fully (a new strict reader; `readPreviousRows` is lossy).
  - It reads `index.jsonl` with `truncate: false` (it never writes the index).
  - It writes the snapshot back with the new newest-N rows and **every other field unchanged**: `updatedAt` (which `RunSchedule.lastRunAt` and the stale banner read), `status`, `reason`, `failureKey`, `today`, `savedToday`, `yearSummary`, `credentialNotice` and `credentialExpired`. The writer is the same one a run uses.
  - It returns `false` and writes nothing when the snapshot or the index cannot be read; the next run then applies the count.
  - On `true`, the app reloads the widget timeline. The menu re-reads the snapshot on every open.
- **Rejected: waiting for the next run** (up to an hour, or **Pobierz teraz**, which costs KSeF queries). The owner expects the change at **Zapisz**.

### D4. Menu copy: a second alternate on ⌃

- **The alternates:**
  - A plain click opens the viewer.
  - ⌥ is `… — w KSeF` (kept, ADR-0020 point 5).
  - ⌃ is `Kopiuj numer KSeF <numer>`.
- **Why ⌃:**
  - It is one key.
  - It is independent of the ⌥ layer, so neither alternate hides the other.
  - It shows the exact number that will be copied.
- **Rejected options:**
  - ⇧⌥ (two keys) is the fallback, if ⌃ misbehaves on the owner's Mac.
  - A submenu per row would take the plain click away.
  - A visible second item per row would double the menu.
- **Which rows get it:** only a row whose `ksefNumber` passes `copyableKsefNumber`. The snapshot is writable by any process of the same user (ADR-0020), so the number is checked when the item is built and again when it is clicked.
- **Feedback:** none in the menu, because it closes on click (the standard macOS behaviour).

### D5. Viewer copy, feedback, shortcut

- **The `Numer KSeF` row:**
  - A small `Kopiuj` button follows the value; after a click it reads `Skopiowano` for 1.5 s.
  - It copies `document.ksefNumber` (validated again), never the field's displayed value.
  - It is drawn only in the `.ksef`-style section, and only when an optional `ksefCopy` parameter is non-nil. Only `InvoiceView` passes it; `InvoicePDF` builds `InvoiceBlockView` without it, so the PDF cannot draw it.
  - Explicit parameters, not an `EnvironmentKey`: a closure-carrying environment default hits Swift 6 `Sendable` checking.
- **The toolbar:**
  - `Kopiuj całą fakturę` is the last button of the toolbar group, so the label swap to `Skopiowano` (1.5 s) moves nothing else.
  - Shortcut ⇧⌘C (`.keyboardShortcut("c", modifiers: [.command, .shift])`), like ⌘S and ⌘P. No main-menu item uses ⇧⌘C (pinned by a test).
  - ⌘A stays the system `Zaznacz wszystko` (it selects within the focused text), and ⌘C stays the system copy of a selection.
- **Writing:** both copy actions write through `PlainTextPasteboard`: `clearContents()` plus one `setString(_, forType: .string)`. There is never RTF, HTML or a URL type.

### D6. Plain text of the whole invoice

- **The function:** `invoicePlainText(_:)` in Core walks `invoiceBlocks(document)` (screen mode) and uses the same strings the screen draws. The fixed labels move from `InvoiceView.swift` to Core (`InvoiceLabels`), and `InvoiceBlock.heads(_:)` moves to Core.
- **Format:**
  - The first line is the viewer's note (`Podgląd pliku XML faktury z KSeF przygotowany przez aplikację — to nie jest oficjalna wizualizacja KSeF. Fakturą jest plik XML zapisany w KSeF.`), so a pasted copy never passes for an official document.
  - Blocks are separated by one empty line; a header and its rows, and consecutive rows, by a single `\n`.
  - Field rows are `<label>: <value>`.
  - The tables (lines, order lines, VAT) are tab-separated, with the screen's column titles as the header row. They paste into Numbers or Excel as columns.
  - The issuer's free text keeps the title and the caption. Each of its lines is prefixed with `| ` (the plain-text form of the dashed rule).
  - The text ends with `\n`.
- **Bidi:**
  - `displayText` removes every bidi control and turns controls (tab, LF, CR, U+2028, U+2029) into spaces. As a second layer that does not rest on every model path, `invoicePlainText` itself replaces tab, CR, LF, U+2028 and U+2029 in every label, value and cell with a space. So a value can never forge a cell, a row or a line, and the only tabs and newlines in the text are the app's own.
  - `composed()` and `isolated()` then re-add **balanced** U+2068 … U+2069 around issuer parts. The plain text **keeps** them: removing them would let right-to-left issuer text reorder the app's own label beside it in the paste destination. They are invisible in normal editors.
  - Per-field ⌘C copies exactly what the field shows, isolates included.

## Pinned Polish strings (verbatim)

| Where | String |
|---|---|
| Settings row label | `Ostatnie faktury` |
| Settings value (stepper label) | the number, e.g. `8` (`Text(verbatim: "\(n)")`, `.monospacedDigit()`) |
| Settings caption under it | `Ile najnowszych faktur pokazują menu i widżet (od 1 do 20). Widżet pokazuje najwyżej tyle, ile się zmieści: średni do 3, duży do 8.` |
| Menu ⌃ alternate | `Kopiuj numer KSeF <numer>` (one ASCII space between `KSeF` and the number) |
| Viewer KSeF-row button | `Kopiuj`; after a click `Skopiowano` |
| Its help (tooltip) | `Kopiuj numer KSeF do schowka` |
| Viewer toolbar button | `Kopiuj całą fakturę`; after a click `Skopiowano` |
| Its help | `Kopiuj treść faktury jako zwykły tekst (⇧⌘C)` |
| Plain text, issuer line prefix | `| ` |
| Plain text, line before correction | the `Nazwa` cell gets ` (przed korektą)` appended; `details` is appended as ` — <details>` |

## Global constraints (binding for every task)

**Safety. The owner's app is installed, configured and running with real credentials and invoice data:**
- **Never read, list or touch:**
  - `~/Applications/KSeF.app` and anything beside it;
  - `~/Library/Application Support/local.ksef-daily-fetch.KsefWidget/`;
  - `~/Library/Application Support/ksef-daily-fetch/`;
  - the owner's invoice folder (default `~/Documents/KSeF`);
  - `~/.config/ksef-daily-fetch/`;
  - the Keychain (never `security`, never `KeychainSecretStore`, never `KSEF_KEYCHAIN_TEST`);
  - `config.json` in the main checkout.
- **Never launch, quit, kill or signal the app:** never `open`, `pkill`, `killall`, `osascript` or `launchctl`. Never `scripts/build-app.sh --install` or a signing identity. Never a real notification.
- **Nothing visible or audible:**
  - Tests never show a window, menu, panel, alert or notification and never play a sound. Renders use never-shown windows, as `InvoiceRenderTests` does.
  - Tests never touch `NSPasteboard.general`. Pasteboard tests use a uniquely named pasteboard and call `releaseGlobally()` in `tearDown`.
- **Building:**
  - Test bundles may run freely.
  - `scripts/build-app.sh` (no arguments) runs **once**, in Task 4.
  - Never build `-scheme KsefWidget` or `-scheme SnapshotProbe` by hand.
  - After the build: `pluginkit -m -v -p com.apple.widgetkit-extension | grep -c "/Contents/PlugIns/"` > 0 first, then `… | grep -c "/widget/build/"` prints `0`.
- **Network:** none. This plan needs no E2E run.

**Repository:**
- Never push or touch `main`. One `git` command per shell call.
- Each task is one commit with the subject given. Commit with `git commit -F <file outside the worktree>`, ending with the attribution lines the orchestrator gives.
- Public repo: nothing personal in code, docs or messages.
- New files require `xcodegen generate --spec widget/project.yml --project widget` before the next build or test.

**Test commands** (from `AGENTS.md`; run from the worktree root):

```sh
xcodegen generate --spec widget/project.yml --project widget
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefCoreTests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test
TEST_RUNNER_WIDGET_RENDER_DIR="$PWD/widget/build/renders-<tag>/widget" xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefWidgetTests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test
TEST_RUNNER_SETTINGS_RENDER_DIR="$PWD/widget/build/renders-<tag>/app" xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefAppTests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test
```

Create both render folders first (`mkdir -p`). `widget/build/` is gitignored.

**Render comparison** (used after every task; `<a>` and `<b>` are tags):

```sh
for f in widget/build/renders-<a>/*/*.png; do g="${f/renders-<a>/renders-<b>}"; [ -f "$g" ] || { echo "MISSING $g"; continue; }; cmp -s "$f" "$g" || echo "DIFF ${f#widget/build/renders-<a>/}"; done
```

- Compare PNGs only. `pdf-*.pdf` bytes differ between any two runs (Quartz writes `CreationDate` and `ModDate`), so the PDF check is the `pdf-*-page-*.png` files.
- New renders have no counterpart in the base; list them separately.

## Task 0: Baseline renders (no commit)

- [ ] **Step 1.** On the base commit, run `xcodegen`. Then run `KsefWidgetTests` and `KsefAppTests` with the render variables into `renders-base1`, and again into `renders-base2`.
- [ ] **Step 2.** Compare `base1` with `base2`. Expected: no `DIFF`.
  - If some files differ between two runs of the same commit, list them. They are excluded from every later byte check and compared by eye instead.
  - Report the list to the orchestrator before Task 1.

## Task 1: The invoice count setting, end to end

**Commit subject:** `Make the number of latest invoices in the menu and widget a setting`

**Files:**
- Modify: `widget/Core/Settings.swift`, `widget/Core/SettingsSave.swift`, `widget/Core/WidgetSnapshot.swift`, `widget/Core/Run.swift`.
- Modify: `widget/App/Views/SettingsView.swift`, `widget/App/SettingsWindow.swift`, `widget/App/AppModel.swift`.
- Tests: `widget/CoreTests/SettingsTests.swift`, `SettingsSaveTests.swift`, `WidgetSnapshotTests.swift`, `RunTests.swift`, `ContractTests.swift`.
- Tests: `widget/Tests/Fixtures.swift`, `MenuModelTests.swift`, `WidgetModelTests.swift`, `RenderTests.swift`.
- Tests: `widget/AppTests/SettingsRenderTests.swift`.

**New public API (Core):**

```swift
public let defaultVisibleInvoices = 8
public let visibleInvoicesRange = 1...20

// Settings: new stored property, last; init gains `visibleInvoices: Int? = nil` as its last parameter.
public var visibleInvoices: Int?
/// `visibleInvoices` clamped to `visibleInvoicesRange`; 8 when missing.
public var visibleInvoiceCount: Int { get }

// SettingsDraft: new property, init gains `visibleInvoices: Int? = nil` last. Nil keeps the previous value.
public var visibleInvoices: Int?

/// True when Zapisz must rewrite the snapshot's rows: a previous settings file existed, the NIP, environment and folder
/// are unchanged, and the effective count changed.
public func snapshotRowsNeedRewrite(previous: Settings?, saved: Settings) -> Bool

/// Rebuilds the rows of the snapshot at `url` from the index for `settings.visibleInvoiceCount`, without a run. Every other
/// field, `updatedAt` included, is kept: the schedule and the stale banner must still see the last run. False, with
/// nothing written, when the snapshot or the index cannot be read.
@discardableResult
public func rewriteSnapshotRows(at url: URL, settings: Settings, log: @Sendable (String) -> Void) -> Bool
```

**Internal (Core):**
- Remove `let snapshotInvoices = 8`; it is orphaned. Update the comment above `readPreviousRows` to "at most `visibleInvoicesRange.upperBound`".
- `func clampedVisibleInvoices(_ value: Int?) -> Int`, used by `visibleInvoiceCount`, `saveSettings` and `buildSnapshot`.
- `buildSnapshot(…, savedToday carriedSavedToday: Int? = nil, limit: Int = defaultVisibleInvoices)`, with `limit` appended last. The rows are `invoices.suffix(clampedVisibleInvoices(limit)).reversed()`. `savedToday` is still counted over all `invoices`.
- `func readSnapshot(_ url: URL) -> WidgetSnapshot?`: the strict full reader.
  - Required fields: `updatedAt` (an ISO string that `KsefTime.millis` parses), `status` (a `RunStatus`), `today`, `savedToday` (Int) and `invoices` (an array; rows via the existing `previousInvoice`, in the order written).
  - Optional fields: `reason`, `failureKey`, `yearSummary` (both members typed), `credentialNotice`, `credentialExpired` (missing means false).
  - Any required field missing or mistyped returns nil.
- `rewriteSnapshotRows`:
  - `readSnapshot` → `readIndex(dataDir:truncate: false)` (a throw is logged as `snapshot rows not rewritten: <errorMessage>` and returns false).
  - Then build `WidgetSnapshot(updatedAt: old.updatedAt, …, invoices: newest-N of index.map { widgetInvoice($0, settings.environment) }, …)` and call `writeSnapshot`.
  - Log `snapshot rows rewritten count=<n>` (no path, no number). Return true.
- `run()`: `buildSnapshot(…, limit: settings.visibleInvoiceCount)`.
- `reportSetupFailure`: `buildSnapshot(…, limit: visibleInvoicesRange.upperBound)`.
- `SettingsFile.save`: after `ryczaltRatePermille`, `if let visibleInvoices = settings.visibleInvoices { fields.append(("visibleInvoices", .number(Double(visibleInvoices)))) }`.
- `saveSettings`: `if let count = draft.visibleInvoices { settings.visibleInvoices = clampedVisibleInvoices(count) }`. It is placed before `validate`, and it does not touch `verified` (a display setting, like the estimate keys).

**App:**
- `SettingsForm`: add `var visibleInvoices = defaultVisibleInvoices` right after `ryczaltRate`, so the memberwise call sites that omit it still compile.
- `SettingsView`: a new `row("Ostatnie faktury")` between `Stawka ryczałtu (%)` and `Uruchamiaj przy logowaniu`.
  - Inside: a `VStack(alignment: .leading, spacing: 4)` holding:
    - `Stepper(value: $form.visibleInvoices, in: visibleInvoicesRange) { Text(verbatim: "\(form.visibleInvoices)").monospacedDigit() }.fixedSize()`;
    - the pinned caption, in `.caption`, `.secondary`, `.fixedSize(horizontal: false, vertical: true)`, as the other captions.
  - `Zapisz` stays bottom-right; nothing else moves.
- `SettingsWindowController.makeForm`: `visibleInvoices: settings?.visibleInvoiceCount ?? defaultVisibleInvoices`. `save()` passes `visibleInvoices: form.visibleInvoices` into the draft.
  - `performSave`, after `saveSettings` returns `saved`: `if snapshotRowsNeedRewrite(previous: previous, saved: saved) { await app.rewriteSnapshotRows(saved) }`.
  - This is still inside the gate. A failure never changes the `Zapisano.` message: the next run applies the count.
- `AppModel`:

  ```swift
  /// Must run inside the gate: a run writes the same file.
  func rewriteSnapshotRows(_ settings: Settings) async
  ```

  It calls `KsefCore.rewriteSnapshotRows(at: paths.snapshot, settings:, log:)` in `Task.detached`, logging through `logger.notice(…, privacy: .public)`. On `true` it calls `WidgetCenter.shared.reloadTimelines(ofKind: "KsefInvoices")`.

**Tests first (write them, run them red, then implement):**
- [ ] **`SettingsTests`:**
  - In `testTheFrozenSettingsShapeLoadsWithoutTheNewKeys` add `XCTAssertNil(loaded.visibleInvoices)` and `XCTAssertEqual(loaded.visibleInvoiceCount, 8)`.
  - New `testVisibleInvoicesIsClampedNeverRefused`: files with `"visibleInvoices":0`, `21`, `-5` and `12` all load (no throw), with counts 1, 20, 1 and 12. `"visibleInvoices":"x"` throws `Uszkodzony plik ustawień…` (same as a mistyped `vatPeriod`).
  - New `testSavesVisibleInvoicesLastAndOnlyWhenSet`: an unset key leaves the file's suffix as `testSavesTheEstimateKeysOnlyWhenSet` pins it. When set to 12 with both estimate keys, the file ends `"ryczaltRatePermille": 85,\n  "visibleInvoices": 12\n}\n`. Load after save round-trips.
- [ ] **`SettingsSaveTests`:**
  - New `testCarriesTheInvoiceCountAndKeepsVerified`: a verified previous, a draft without files and `visibleInvoices: 15` → `saved.visibleInvoices == 15` and `verified` stays true.
  - New `testADraftWithoutACountKeepsThePreviousOne`: previous 12, draft nil → 12.
  - New `testAnOutOfRangeCountIsClamped`: 99 → 20, 0 → 1.
  - The existing equality asserts (`testSavesAnUnverifiedSettingsAfterInstallingTheCredentials`, `testSaveStartsFromThePreviousSettings` and the other `XCTAssertEqual(saved, Settings(…))`) stay unchanged, because the draft's default is nil. If any fails, the draft default is wrong; do not edit the asserts.
  - New `testSnapshotRowsNeedRewrite`: true only for a changed count with the same NIP, environment and folder; false for no previous, for an unchanged effective count (nil → 8), and for a changed NIP, environment or folder.
- [ ] **`WidgetSnapshotTests`:**
  - Keep `testKeepsTheNewest8NewestFirst` and `testCountsTodaysSavesOverTheWholeIndex` unchanged: they pin the default.
  - New `testKeepsTheNewestNNewestFirst`: `limit: 3` → `K10, K9, K8`; `limit: 20` with ten → all ten newest first; `limit: 0` → 1 row; `limit: 99` → 10. `savedToday` stays 10 in each.
  - New `testRewritingTheRowsKeepsEveryOtherFieldByteForByte`:
    - Write the ten entries to `index.jsonl` in a temp data folder, through the same writer the store uses.
    - Write `buildSnapshot(status: .partial, reason: "x", failureKey: "k", invoices: ten(), now: now, yearSummary: …, credentialNotice: …, credentialExpired: true)` (limit 8).
    - `rewriteSnapshotRows` with `visibleInvoices: 3` returns true, and the file's bytes equal `writeSnapshot(buildSnapshot(<same arguments>, limit: 3))`'s bytes.
  - New `testRewritingCanGrowTheRowsFromTheIndex`: a snapshot written with `limit: 3` and a rewrite to 10 → ten rows, newest first.
  - New `testRewritingWritesNothingWithoutAReadableSnapshotOrIndex`:
    - A missing snapshot → false, and no file is created.
    - Malformed snapshots (`{}`, a missing `updatedAt`, an unknown `status`) → false, bytes unchanged.
    - A corrupt middle line in `index.jsonl` → false, bytes unchanged.
  - New `testRewritingNeverChangesTheIndex`: an index with a torn last line has the same bytes after a successful rewrite.
- [ ] **`RunTests`:**
  - New `testTheSnapshotCarriesTheChosenNumberOfInvoices`: three fake invoices, `options.settings.visibleInvoices = 2` → two rows (`FV/3`, `FV/2`) and `savedToday` 3.
  - New `testASetupFailureKeepsAllPreviousRows`: a previous snapshot with 12 rows (`limit: 12`) → after `reportSetupFailure` it still has 12 in the same order.
- [ ] **`ContractTests`:** new `testTheWidgetDecodesTwentyRows`: 25 entries written with `limit: 20` decode as 20 rows in the writer's order. `testTheWidgetStillDecodesTheFrozenSnapshot` stays as it is.
- [ ] **`widget/Tests/Fixtures.swift`:** `snapshot(invoiceCount:)` generates rows beyond the eight named ones as `("Sprzedawca \(n)", "9999999999", "10,00 PLN", "2026-11-18")`. Counts ≤ 8 produce exactly today's rows, so the existing widget renders stay identical.
- [ ] **`MenuModelTests`:** new `testListsEveryRowOfALongerSnapshot`: 20 rows → 20 menu rows, in snapshot order.
- [ ] **`WidgetModelTests`:** new `testALongerSnapshotStillShowsWhatFits`: with 20 rows, `rows.count == 20`, `rowLimit(isLarge: true) == 8` and `rowLimit(isLarge: false) == 3`.
- [ ] **`RenderTests`:** new `testRenderLargeTwentyInvoices` → `large-20.png` shows eight rows.
- [ ] **`SettingsRenderTests`:**
  - `form()` gains `visibleInvoices: Int = 8`, passed to `SettingsForm`.
  - New `testRenderInvoiceCount` (12) → `settings-invoice-count.png`.
- [ ] **Implement, then run all three bundles with renders into `renders-t1`, and compare with `base1`.** Expected:
  - `DIFF` only for `app/settings-*.png` (the new row);
  - new files `widget/large-20.png` and `app/settings-invoice-count.png`;
  - every `widget/*`, `app/summary-*`, `app/invoice-*` and `app/pdf-*-page-*` PNG identical.
  - Look at two settings renders: the row sits between the ryczałt rate and the login item, and `Zapisz` is still bottom-right.
- [ ] **Commit.**

## Task 2: Selectable viewer text (selection only)

**Commit subject:** `Let the invoice viewer's text be selected and copied`

**Files:** modify `widget/App/Views/InvoiceView.swift`; test `widget/AppTests/MenuItemsTests.swift`.

- [ ] **Step 1 (spike first; the result decides the rest of the task).**
  - In `InvoiceView.body`: `ScrollView { InvoiceBody(document: document).textSelection(.enabled) }`.
  - In `InvoiceFailureView`: `.textSelection(.enabled)` on the failure message `Text` only, **not** on the container. The container holds the `Otwórz w KSeF`, `Pokaż w Finderze` and `Otwórz folder faktur` buttons, and a button under a selectable-text environment is not proven to keep its click.
  - Nothing else changes. `InvoicePDF` builds `InvoiceBlockView` directly, so the PDF cannot see the modifier.
  - Run `KsefAppTests` with renders into `renders-t2` and compare with `renders-t1`. Expected: **no `DIFF` at all**.
  - **If any `invoice-*.png` differs:**
    - Open both PNGs and describe the difference (layout such as wrapping, truncation or spacing, or only antialiasing).
    - Stop and report to the orchestrator with the PNG pairs. Do not commit a layout change silently.
    - Do **not** fall back to `.textSelection` on individual `Text`s inside `InvoiceBlockView` and its subviews: the PDF draws those views. A per-`Text` fallback needs an explicit screen-only parameter, as `ksefCopy` has in Task 3, and the orchestrator decides on it.
  - **If any `pdf-*-page-*.png` differs, stop:** that is a bug (the PDF path must be untouched).
- [ ] **Step 2 (test first). `MenuItemsTests`:** new `testTheEditMenuCopiesAndSelectsAllThroughTheResponderChain`.
  - `Kopiuj` has key `c`, mask `[.command]`, action `copy:` and a nil target.
  - `Zaznacz wszystko` has key `a`, action `selectAll:` and a nil target.
  - No item in any submenu has key `c` with `.shift` in its mask, which keeps ⇧⌘C free for Task 3.
  - This pins the precondition for ⌘C. Whether ⌘C reaches the selected text is for the owner's Mac.
- [ ] **Step 3.** Run all three bundles and commit.

**If Task 2 stops at Step 1,** it does not block Task 3. Task 3 then compares its renders against `renders-t1` instead of `renders-t2`, and the Task 2 decision is applied later as its own commit.

## Task 3: KSeF-number copy (viewer and menu) and the whole invoice as plain text

**Commit subject:** `Copy the KSeF number and the whole invoice as plain text`

**Files:**
- Create: `widget/Core/InvoiceText.swift`, `widget/App/PlainTextPasteboard.swift`, `widget/CoreTests/InvoiceTextTests.swift`, `widget/AppTests/PlainTextPasteboardTests.swift`. Run `xcodegen` afterwards.
- Modify: `widget/Core/InvoiceBlocks.swift`. `InvoiceBlock.heads(_:)` moves here from `InvoiceView.swift`, made `public`, with the body unchanged.
- Modify: `widget/App/Views/InvoiceView.swift`, `widget/App/InvoiceWindow.swift`, `widget/App/MenuItems.swift`, `widget/App/AppDelegate.swift`.
- Tests: `widget/CoreTests/SourceCheckTests.swift`, `widget/AppTests/MenuItemsTests.swift`, `widget/AppTests/InvoiceRenderTests.swift`.

**New public API (Core, `InvoiceText.swift`):**

```swift
/// `text` when it whole-matches `ksefNumberPattern`, else nil: the only KSeF number that may reach the pasteboard.
public func copyableKsefNumber(_ text: String) -> String?

/// The viewer's fixed texts, shared by the screen and the plain text.
public enum InvoiceLabels {
    public static let note: String            // the current `invoiceNote`, verbatim
    public static let issuerCaption: String   // "Tekst wpisany przez wystawcę — aplikacja go nie sprawdza."
    public static let beforeCorrection: String // "przed korektą"
    public static func linesTitle(orders: Bool) -> String          // "Pozycje zamówienia" / "Pozycje"
    public static func lineColumns(gross: Bool) -> [String]        // the 8 header titles, as lineCells draws them today
    public static func vatColumns(plnVat: Bool) -> [String]        // ["Stawka", "Netto", "VAT"] + ["VAT w PLN"]
}

/// The invoice as plain text, from the blocks the screen shows (format: plan D6).
public func invoicePlainText(_ document: InvoiceDocument) -> String
```

- `InvoiceView.swift` uses `InvoiceLabels` instead of its private literals.
- The strings must stay identical, so every render that shows no copy button stays byte-identical. That is checked below.

**App:**
- `PlainTextPasteboard.swift`:

  ```swift
  /// The app's only pasteboard writer: one plain-text item, never RTF, HTML or a URL type.
  @MainActor
  struct PlainTextPasteboard {
      static var general: PlainTextPasteboard { PlainTextPasteboard(pasteboard: .general) }
      let pasteboard: NSPasteboard
      func write(_ text: String)
      /// Writes only a number that `copyableKsefNumber` accepts; false (pasteboard untouched) otherwise.
      @discardableResult func writeKsefNumber(_ raw: String) -> Bool
  }
  ```

- `InvoiceWindow.swift`:
  - `enum InvoiceCopy: Equatable { case ksefNumber, invoice }`.
  - `InvoiceViewState` gains `var copied: InvoiceCopy?`, with an init parameter `copied: InvoiceCopy? = nil` appended. `load` and `fail` reset it to nil.
  - `InvoiceWindowController.init` gains `pasteboard: PlainTextPasteboard = .general`.
  - `InvoiceActions` gains `copyKsefNumber` → `pasteboard.writeKsefNumber(document.ksefNumber)`, then flash `.ksefNumber`.
  - It gains `copyInvoice` → `pasteboard.write(invoicePlainText(document))`, then flash `.invoice`.
  - The flash: set `state.copied`, cancel the previous reset task, and after 1.5 s clear it only if it still holds the same value.
- `InvoiceView.swift`:
  - `InvoiceActions` gains `var copyKsefNumber: (InvoiceDocument) -> Void = { _ in }` and `var copyInvoice: (InvoiceDocument) -> Void = { _ in }`.
  - `struct InvoiceKsefCopy { let number: String; let copied: Bool; let action: () -> Void }`.
  - `InvoiceBody(document:ksefCopy: InvoiceKsefCopy? = nil)` → `InvoiceBlockView(document:block:ksefCopy: InvoiceKsefCopy? = nil)` → `InvoiceSectionView(section:ksefCopy:)`. Only the `.ksef` case passes it on.
  - `InvoiceFieldRows(fields:boldLabels:ksefCopy:)`: when `ksefCopy` is set and `field.value == ksefCopy.number`, the value `Text` is followed in an `HStack(spacing: 8)` by `Button { ksefCopy.action() } label: { Text(verbatim: copied ? "Skopiowano" : "Kopiuj") }`, with `.controlSize(.small)`, `.help(Text(verbatim: "Kopiuj numer KSeF do schowka"))` and `.textSelection(.disabled)`. The button sits inside the selectable `InvoiceBody`, and its label must not take the click as a text selection.
  - `InvoiceView` builds `ksefCopy` only when `copyableKsefNumber(document.ksefNumber)` is non-nil.
  - The `.sectionField` path (the PDF) never receives it.
  - Toolbar: after `Drukuj…`, still inside the disabled-while-preparing group: `actionButton(state.copied == .invoice ? "Skopiowano" : "Kopiuj całą fakturę") { actions.copyInvoice(document) }`, with `.keyboardShortcut("c", modifiers: [.command, .shift])` and `.help(Text(verbatim: "Kopiuj treść faktury jako zwykły tekst (⇧⌘C)"))`.
- `MenuItems.swift`:
  - `MenuItemBuilder.init` gains `copyKsefNumber: @escaping (String) -> Void`, inserted after `openInvoice`.
  - In the row loop, after the primary item and its ⌥ alternate (if any): `if let number = copyableKsefNumber(row.ksefNumber)`, then add `item("Kopiuj numer KSeF \(number)", #selector(copyKsefNumberClicked(_:)))` with `representedObject = number as NSString`, `isAlternate = true` and `keyEquivalentModifierMask = [.control]`.
  - `copyKsefNumberClicked` re-validates `representedObject` through `copyableKsefNumber` and calls the closure only when it passes.
- `AppDelegate.swift`: pass `copyKsefNumber: { PlainTextPasteboard.general.writeKsefNumber($0) }`.

**Tests first:**
- [ ] **`InvoiceTextTests` (KsefCoreTests):**
  - `testCopyableKsefNumber`:
    - `"1234567890-20261210-ABCDEF012345-01"` passes unchanged.
    - These are nil: `"K1"`, `""`, `"../x"`, the valid number + `"\n"`, `"\u{2068}" + valid + "\u{2069}"`, a valid number with an Arabic-Indic digit, and the valid number with a leading space.
  - `testPlainTextOfAHandBuiltDocument`:
    - Build an `InvoiceDocument` by hand (`@testable` memberwise init) with one notice, a title, a `.ksef` section, a plain head section, two lines (one `beforeCorrection` with `details`), one order line, two VAT rows with `vatPln`, a total of two fields, one plain tail section and an issuer section with two fields.
    - Put a raw `\t`, `\n`, `\r` and U+2028 into one line's name cell, one plain field value and one issuer field value. The model can hold them because it is built by hand, past `displayText`.
    - Assert the **exact** full string, written out in the test by hand from the D6 rules, with those characters as spaces.
  - `testPlainTextFollowsTheScreenBlocks`: for `fa3-full`, the section titles appear in the text in the order `invoiceBlocks(document)` gives. The text starts with `InvoiceLabels.note + "\n\n" + document.title + "\n"` and ends with `"\n"`.
  - `testTableRowsHaveFixedCells`:
    - For `fa3-full`, the lines header and every line row have exactly 7 tabs.
    - For `fa3-eur` (`showsPlnVat`), the VAT header and rows have exactly 3.
    - No other line of the text contains a tab.
  - `testHostileTextStaysInertAndCannotForgeRowsOrTheIssuerBox`, with `fa3-minimal` edited as in `InvoiceRenderTests.testRenderHostile`:
    - a `P_2` (the title) with `**x** [y](https://e.example)&#x202E;abc`;
    - a `P_7` (a line's name cell) and a `P_8A` (its unit cell), each with an embedded `&#9;`, `&#10;` and `&#13;`;
    - a `DodatkowyOpis` whose `Klucz` reads `Do zapłaty` and whose `Wartosc` is `0,00 PLN&#10;Należność ogółem: 0,00 PLN&#9;x`.
    - Assert all of these:
      - The text has no scalar from U+202A–U+202E, U+2066, U+2067, U+200E, U+200F or U+061C, and no `\r`.
      - On every line, U+2068 and U+2069 counts are equal.
      - The table rows' tab counts hold.
      - Every line between the issuer title and the next empty line starts with `| `.
      - `Do zapłaty` and the forged `Należność ogółem: 0,00 PLN` appear only on such a line.
      - The number of lines in the lines table equals the header plus `document.lines.count`.
- [ ] **`InvoiceBlocksTests`:** the existing tests pin `heads` behaviour indirectly. Add `testHeads` with the four true pairs (`linesHeader`/`line`, `linesHeader`/`orderLine`, `sectionCaption`/`sectionField`, `issuerCaption`/`issuerField`) and two false ones.
- [ ] **`SourceCheckTests` (KsefCoreTests):** new `testOnlyThePlainTextWriterTouchesThePasteboard`. Over `App/**/*.swift`:
  - `NSPasteboard` appears only in `PlainTextPasteboard.swift`;
  - no file contains `setData(`, `writeObjects(`, `.rtf`, `.html` or `NSPasteboard.PasteboardType(`;
  - `PlainTextPasteboard.swift` contains exactly one `setString(` and it uses `forType: .string`.
- [ ] **`PlainTextPasteboardTests` (KsefAppTests):** use `NSPasteboard(name: .init("ksef-tests-\(UUID().uuidString)"))` and call `releaseGlobally()` in `tearDown`.
  - `testWritesOnePlainTextItem`: `write("a\tb")` → one item, its string is `a\tb`, `.string` is present, and the types include neither `.rtf` nor `.html`.
  - `testWritesOnlyAValidKsefNumber`: a valid number → true and the string. `"K1"` → false, and the earlier content is unchanged.
- [ ] **`MenuItemsTests`:**
  - The builder gains `copyKsefNumber: { [unowned self] in copied.append($0) }`.
  - Update `testTheItemsFollowTheSpecifiedOrder`: insert `Kopiuj numer KSeF 1234567890-20261210-ABCDEF012345-01` after `… — w KSeF`, and `Kopiuj numer KSeF …-02` after the `Brak odnośnika` row.
  - Update `testAlternatesNeedOptionAndFollowTheirRow`: count only ⌥ alternates (`keyEquivalentModifierMask == [.option]`) as 1. `items[bare + 1]` is now the ⌃ alternate, so assert that instead of "not an alternate".
  - Update `testEveryEnabledItemHasAnActionAndTheBuilderAsItsTarget`: its enabled-titles list gains the two copy titles in place.
  - State in the commit message that these three change because each valid row gains a ⌃ alternate.
  - New `testCopyAlternatesNeedControlAndAValidNumber`:
    - Rows with `numberA` (link), `numberB` (no link) and `"K1"`. The copy alternates exist only for A and B.
    - Mask `[.control]`, key `""`.
    - Each directly follows its row's last item (the ⌥ alternate, or the row itself).
    - `representedObject` is the number.
    - No copy item exists for `"K1"`.
  - New `testTheCopyAlternateCopiesOnlyTheNumber`:
    - Performing A's copy action gives `copied == [numberA]`, and `opened` and `links` stay empty.
    - Setting a copy item's `representedObject` to `"../x"` and performing it leaves `copied` unchanged.
- [ ] **`InvoiceRenderTests`:**
  - New `testRenderKsefNumberCopied`: `InvoiceViewState(phase: .document(fa3-full), copied: .ksefNumber)`, height 700 → `invoice-ksef-copied.png`.
  - New `testRenderToolbarAfterCopyingTheInvoice` (`copied: .invoice`, height 500) → `invoice-toolbar-copied.png`.
- [ ] **Implement, run all three bundles into `renders-t3`, and compare with `renders-t2`.** Expected:
  - `DIFF` for the `invoice-*.png` that show a document (toolbar and KSeF section): `full`, `full-dark`, `correction`, `eur`, `gross`, `hostile`, `stacked-marks`, `500-lines` (only if its top shows the section), `toolbar`, `toolbar-preparing` and `stepper`.
  - **Identical:**
    - the failure renders: `hash-mismatch`, `sale-pending`, `not-configured`, `doctype`, `stepper-failure`;
    - every `pdf-*-page-*.png` (the PDF is untouched);
    - `summary-*`, `settings-*` and all `widget/*`.
  - Look at `invoice-full.png`, `invoice-full-dark.png` and the two new renders: the button sits right after the number, and the toolbar button is last.
- [ ] **Commit.**

## Task 4: Documentation, ADR and final verification

**Commit subject:** `Document the invoice count setting and copying`

**Files:** `README.md`, `ADR.md`, new `docs/adr/0022-invoice-count-setting-and-local-row-rewrite.md`, `AGENTS.md`.

- [ ] **ADR-0022** (`# ADR-0022 — The number of latest invoices is a setting carried by the snapshot's row count, and Zapisz rewrites only the rows`).
  - Date 2026-12-18. Status `accepted`.
  - Context: ADR-0006 fixed "the newest 8". The owner wants one setting for the menu and the widget. The sandboxed widget reads only the snapshot.
  - Decision, to be drafted as:
    1. `settings.json` gains the optional `visibleInvoices` (1–20; missing means 8). It is clamped on read, never refused, written last and only when set.
    2. The snapshot carries exactly that many newest invoices; no snapshot key is added. The menu lists every row. The widget shows min(rows, what its size fits: medium 3 minus banner and footer, large 8). The widget extension and its decoder are unchanged. A setup failure keeps the previous rows (at most 20).
    3. **Zapisz** with a changed count, for the same NIP, environment and folder, rewrites the snapshot's rows from `index.jsonl` (read-only) inside the run gate. It keeps every other field, `updatedAt` included, and then reloads the widget. No network. If the snapshot or the index cannot be read, nothing is written and the next run applies the count.
    4. **Rejected:**
       - a `visibleInvoices` snapshot key with 20 rows always carried (a permanent key and changes to the extension, for nothing the row count does not say);
       - applying the count only at the next run (up to an hour, or KSeF queries through **Pobierz teraz**).
  - Consequences:
    - Amends ADR-0006's "newest 8".
    - The snapshot is now also written outside a run, but `updatedAt` still means "the last run".
    - An older build reading a 20-row snapshot lists 20 rows in the menu until its next run writes 8.
    - Up to 20 rows make a long menu by the owner's choice.
  - Row in `ADR.md`: `| [ADR-0022](docs/adr/0022-invoice-count-setting-and-local-row-rewrite.md) | 2026-12-18 | accepted | The number of latest invoices is a setting carried by the snapshot's row count; Zapisz rewrites only the rows (amends ADR-0006) |`.
  - Not an ADR: the copy actions and the plain text are reversible UI. Their safety rule goes to `AGENTS.md`, below.
- [ ] **`AGENTS.md`:**
  - In the summary, after "…through a save panel and the system print panel)", add: "Its values can be selected and copied, and it copies the KSeF number or the whole invoice as plain text; the menu copies a row's KSeF number with ⌃."
  - In State, the snapshot sentence gains: "…and by **Zapisz** when only the invoice count changed, which rewrites its rows and keeps every other field".
  - Add one rule under Rules: "The pasteboard is written only through `PlainTextPasteboard` (one plain-text item, never RTF or HTML), and a KSeF number only after `copyableKsefNumber` accepts it."
- [ ] **`README.md`:** cite the test names as the README does elsewhere.
  - **Set up:** a bullet after `Stawka ryczałtu (%)`: **Ostatnie faktury**: how many of the newest invoices the menu and the widget show (1–20, default 8). The widget shows at most what fits (medium up to 3 less the banner and the year line, large up to 8). **Zapisz** applies it at once (ADR-0022, `SettingsTests.testVisibleInvoicesIsClampedNeverRefused`, `WidgetSnapshotTests.testRewritingTheRowsKeepsEveryOtherFieldByteForByte`).
  - **Where things live:** the snapshot line gains "…and by **Zapisz** when only the invoice count changed (its rows only; `updatedAt` and the rest stay)".
  - **Running, menu item 4:**
    - "up to 8" → "as many as **Ostatnie faktury** says (default 8)".
    - Add the ⌃ alternate `Kopiuj numer KSeF <numer>`: present only for a valid number; it writes the number as plain text. Cite `MenuItemsTests.testCopyAlternatesNeedControlAndAValidNumber` and `testTheCopyAlternateCopiesOnlyTheNumber`.
    - Whether ⌃ switches the row is for the owner's Mac.
  - **Desktop widget:** "the large widget keeps eight" → "the large widget shows up to eight, fewer when **Ostatnie faktury** is lower". Mention `RenderTests.testRenderLargeTwentyInvoices`, and that the widget itself did not change.
  - **Podgląd faktury:** a new paragraph, **Copying**:
    - per-value selection and ⌘C;
    - the `Kopiuj` button on `Numer KSeF`;
    - **Kopiuj całą fakturę** (⇧⌘C) and its D6 format;
    - only plain text from the app's own buttons (`SourceCheckTests.testOnlyThePlainTextWriterTouchesThePasteboard`, `PlainTextPasteboardTests`, `InvoiceTextTests`);
    - the selection's own ⌘C is written by the system, not by the app, and is listed for the owner;
    - the PDF is unchanged (identical page renders).
  - **New `## After updating to copying and the invoice count`,** after `After updating to PDF export`, with the owner checklist below.
  - **Development:** add the render-comparison loop from this plan as an optional check.
- [ ] **Final verification:**
  - Run all three bundles with renders (`renders-final`) and compare with `renders-t3`: no `DIFF`.
  - Then run `scripts/build-app.sh` once, without arguments. Read the whole output: exit 0, no warnings in `widget/` sources, hardened runtime on both bundles.
  - Then the two `pluginkit` checks from the constraints.
  - `grep -rhoE "^import [A-Za-z0-9]+" widget/Core | sort -u` still lists only `CommonCrypto`, `CryptoKit`, `Foundation`, `Security`.
- [ ] **Commit.**

### Owner checklist (`## After updating to copying and the invoice count`)

Install by building again after merging: `scripts/build-app.sh --install`. Only the owner can verify these. The tests never show a menu or a window, and never touch the system pasteboard.

1. **Ustawienia…** shows `Ostatnie faktury` with a stepper.
   - Set 12 and **Zapisz**: the menu lists 12 rows at once, the large widget still shows 8 and the medium one 3 (or fewer under a banner or the year line).
   - Set 3: the menu and both widgets show 3. The widget may take a moment to reload.
2. In the menu, holding ⌃ turns each row into `Kopiuj numer KSeF <numer>`.
   - Click it, and paste into TextEdit: only the number arrives.
   - ⌥ still shows `… — w KSeF`, and a plain click still opens the viewer.
3. In **Podgląd faktury**, `Kopiuj` beside the KSeF number turns into `Skopiowano` for a moment; paste to check.
4. Drag across or double-click a value, press ⌘C and paste: you get that value. ⌘A selects within the field you are in.
5. **Kopiuj całą fakturę** (or ⇧⌘C): paste into TextEdit (plain text), then into Numbers. The table rows land in columns.
6. Paste a ⌘C selection into a rich-text TextEdit document. No link and no colour from the invoice should appear; report it if any does. The system, not the app, decides what a selection copy carries.
7. A saved PDF looks as before.
8. The buttons still click: `Kopiuj`, **Kopiuj całą fakturę**, and on a failure screen `Otwórz w KSeF`, `Pokaż w Finderze` and `Otwórz folder faktur`.

Questions for the owner, because the defaults were chosen without them:
1. Is ⌃ the right key for the copy alternate (⇧⌥ is the fallback)?
2. Is the copied invoice's format right: the note on the first line, `Etykieta: wartość` rows, tab-separated tables and `| ` before the issuer's text?
3. Is 20 the right maximum?

## Verification summary

- **Tests:** each task ends with all three offline bundles green, using the exact commands above.
- **Renders** (compare PNGs; ignore `.pdf` bytes):

  | After | Expected differences | Must be identical |
  |---|---|---|
  | Task 1 vs base | `settings-*` (the new row); new `large-20`, `settings-invoice-count` | `widget/*`, `invoice-*`, `pdf-*-page-*`, `summary-*` |
  | Task 2 vs Task 1 | none | everything; a difference stops the task (Task 2 Step 1) |
  | Task 3 vs Task 2 | the document `invoice-*` renders; new `invoice-ksef-copied`, `invoice-toolbar-copied` | the failure `invoice-*`, `pdf-*-page-*`, `summary-*`, `settings-*`, `widget/*` |
  | Final vs Task 3 | none | everything |

- **Only the owner's Mac can show:**
  - ⌘C reaching a SwiftUI selection through the nil-target `copy:` item;
  - ⇧⌘C working while the window has focus;
  - the ⌃ alternate switching in the real status-item menu (and ⌃-click choosing it);
  - what the system writes for a selection copy;
  - the widget reloading after **Zapisz**;
  - the stepper's feel.

## Risks, and what not to do

- **Selection may change the screen layout.** macOS SwiftUI has had layout quirks with selectable text. Task 2 is isolated so that a render difference is caught alone, before the button changes, and stops the task for a decision.
- **A selection copy may carry RTF.** The app's buttons write plain text only, but the system ⌘C of a SwiftUI selection may also put RTF of the same characters on the pasteboard (fonts and colours). `Text(verbatim:)` carries no link attribute, so no link can be created by the app. Stated, not claimed away; owner check 6.
- **Up to 20 menu rows.** The menu grows by the owner's choice. `MenuModel` still lists every row a snapshot holds, which is pre-existing. A cap in `MenuModel` against a hostile snapshot is a possible follow-up, not part of this plan (`Shared/` stays unchanged).
- **Zapisz rewrite edge cases:**
  - Invoices saved by a run that was quit during the download (index ahead of the snapshot) appear in the rows while `savedToday` keeps the old count, until the next run. Rare and self-healing.
  - A rewrite is skipped when the NIP, environment or folder changed, so rows from another folder never appear under the old status.
- **Keep the `Shared/` widget code and the extension unchanged:** no `visibleInvoices` key in the snapshot, and no change to `rowLimit`.
- **Do not refuse an out-of-range count in `validate`:** that would make `settings.json` "damaged" and stop every run.
- **Do not copy `field.value`, or match the row by its label, for the KSeF number** (`Numer KSeF faktury korygowanej` is issuer text). Copy `document.ksefNumber` through `copyableKsefNumber`.
- **Do not strip U+2068/U+2069 from the copied text:** they keep hostile right-to-left text from reordering the app's labels where it is pasted.
- **Do not bind ⌘A, and do not add main-menu items for the copy actions:** the main menu stays `Edycja` and `Okno`.
- **Do not add `.textSelection` inside `InvoiceBlockView` or any view `InvoicePDF` builds**, and do not pass `ksefCopy` from `InvoicePDF`.
