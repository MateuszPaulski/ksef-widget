# KSeF Invoice PDF, Printing and Notification Clicks Implementation Plan (PR C2, F3 part 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:**
- In **Podgląd faktury**, **Zapisz PDF…** writes an A4, paginated PDF of the invoice shown. It has no links and no invoice metadata, and every page carries a footer saying it is not the official KSeF visualisation.
- **Drukuj…** prints exactly that PDF.
- A click on a new-invoice notification opens the announced invoices in the viewer, and `‹ ›` steps through them.

**Architecture:**
- **Core (test-first).**
  - A flat block order of the document (`invoiceBlocks`) and a pure greedy pagination (`paginate`), which never splits a block and repeats the line header on every page that continues the lines.
  - The PDF file name (`pdfFileName`).
  - The announced KSeF numbers passed to the shell through a defaulted `RunOptions.notifyInvoices`, and their re-validation from `userInfo`.
- **App.**
  - `InvoicePDF` measures and draws the C1 block views with `ImageRenderer` into one in-memory Quartz PDF context, forced to light.
  - The save panel, print, the toolbar and the notification delegate form a thin shell.
  - Task 1 settles the two UNCONFIRMED PDF facts first.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen, XCTest, Foundation, AppKit, SwiftUI, PDFKit (tests and `App/` only), UserNotifications; macOS 14.0 on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md`. Read sections 6, 7.5, 7.8, 7.10–7.13, 10 and 11 first. ADR-0020 is amended by this PR with the outcome of Task 1.

**Prerequisite:** PR C1 is merged into this branch's base. It provides `InvoiceDocument`, `InvoiceBody` and its subviews, `InvoiceWindowController`, `WindowPresenter.showInvoice`, `invoiceDocument(xml:facts:)` and the invoice fixtures.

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

  Work only in the worktree and on the branch the orchestrator gives you for PR C2.
- **Never launch, quit, kill or signal the app.** Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity. Never show a real notification.
- **Nothing visible or audible.**
  - Tests never show a window, save or print panel, alert, menu or notification, never play a sound, and never touch `NSApp` (no `NSApp.appearance`, no `runModal`).
  - The PDF tests use only `InvoicePDF.make` and PDFKit on in-memory data.
  - The save and print paths are compile-only and go to the owner's list.
- **Building.** Test bundles may run freely. **Build the app exactly once**, in Task 6 Step 4. Never build `-scheme KsefWidget` or `-scheme SnapshotProbe` elsewhere.
- **Network.**
  - Only `https://api-test.ksef.mf.gov.pl/v2`, only from `KsefE2ETests`, with self-signed certificates and random NIPs. Never between 16:00 and 18:00 Europe/Warsaw (check `TZ=Europe/Warsaw date`). Never DEMO or PROD.
  - Each E2E test runs at most twice an hour.
  - `FetchE2ETests` is not run between 27 and 31 December.
  - This plan needs no E2E run. `E2E_BUILD` must still pass.
- **After Task 6's build:** the filtered `pluginkit … | grep -c "/widget/build/"` prints `0`, after the `/Contents/PlugIns/` sanity check.

**Repository and git:**
- Never push or touch `main`.
- One `git` command per shell call.
- Commit with `git commit -F <file outside the worktree>`. Each task is one commit with the subject given in the task. The message ends with these two lines:
  ```
  Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01LsqcAj3XSPCgo5DWyuxt12
  ```
- Public repository: nothing personal. Run `git grep -n <your login name>` → nothing before each commit.
- Do not edit:
  - other specs or plans;
  - `docs/adr/*`, except the ADR-0020 amendment in Task 6;
  - the frozen fixtures (`widget/CoreTests/Fixtures/`, `widget/CoreTests/InvoiceFixtures/`).

**Coding guidelines (every task):**
1. Think first.
2. Simplicity.
3. Surgical changes.
4. Every task ends in a verifiable check.
5. Comments only for what the code cannot show.

**Schema rules (ADR-0015).** No persisted format changes in this PR. The notification `userInfo` is transient.

**Swift and build:**
- `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto`. Check with `grep -rhoE "^import [A-Za-z0-9]+" widget/Core | sort -u`. PDFKit, CoreGraphics and SwiftUI code lives in `widget/App/` and `widget/AppTests/`.
- Every issuer value is already display-safe in the model; views use `Text(verbatim:)` only. No `Link` in any page view. `SourceCheckTests` (C1) must stay green.
- Regenerate after adding files: `xcodegen generate --spec widget/project.yml --project widget`.
- `CORE_TESTS`, `WIDGET_TESTS`, `APP_TESTS`, `E2E_BUILD` and `GREEN` are as in the PR 0 plan. App renders use `TEST_RUNNER_SETTINGS_RENDER_DIR`.
- **Counts at the start.** Run `GREEN` once before Task 1 and write down the counts (C1 ended at `KsefCoreTests` 582 executed with 1 skipped, `KsefWidgetTests` 80, `KsefAppTests` 45). All deltas below are from those counts.

**Copy:** Polish, exactly as pinned below and in spec 7.11, character for character. English for code, comments, logs and docs.

**Pinned texts in this PR:**
- `Zapisz PDF…` (⌘S), `Drukuj…` (⌘P), `Przygotowywanie PDF…`;
- the alert title `Nie można zapisać PDF`;
- `Nie można przygotować PDF: część faktury nie mieści się na stronie.`;
- the footer `Numer KSeF <n> · Podgląd pliku XML z KSeF, nie oficjalna wizualizacja · Strona <x> z <y>`;
- the stepper `‹`, `›`, `<i> z <n>`;
- the print job title `Faktura <ksefNumber>`;
- the file name `Faktura <YYYY-MM-DD> <numer>.pdf`.

## Review Focus

1. **The PDF carries no links and no invoice metadata.** Tests: Task 3 (`testPdfPagesHaveNoAnnotations`, `testPdfCarriesNoInvoiceMetadata`).
2. **Nothing is clipped.** A block taller than a page fails visibly. The caps provably fit. Tests: Task 2 (`testPaginate`, `testTenThousandLinesPaginate`); Task 3 (`testTheCapsFitOnAPage`).
3. **Notification numbers are never trusted.**
   - Only strings that whole-match `ksefNumberPattern` survive, capped at 50.
   - Recovered invoices (C1's index recovery) are never in the list.
   - Tests: Task 5.
4. **No temp files, no writes but the chosen file.** Test: Task 3 (`testMakingAPdfWritesNoFiles`).

---

## File structure

```
widget/
  Core/
    InvoiceBlocks.swift          # T2 NEW: InvoiceBlock, invoiceBlocks, PageBreaks, paginate, pdfFileName
    Run.swift                    # T5: RunOptions.notifyInvoices, the numbers passed
    InvoiceLocate.swift          # T5: invoiceRefs(fromUserInfo:)
  App/
    InvoicePDF.swift             # T3 NEW
    Views/InvoiceView.swift      # T2: the body iterates invoiceBlocks; T3: InvoiceBlockView; T4: toolbar; T5: stepper
    InvoiceWindow.swift          # T4: save, print; T5: refs and index
    Notifier.swift AppModel.swift AppDelegate.swift   # T5
  CoreTests/ InvoiceBlocksTests.swift (NEW) RunTests.swift InvoiceLocateTests.swift
  AppTests/ InvoicePDFTests.swift (NEW) InvoiceRenderTests.swift InvoiceStepperTests.swift (NEW)
README.md AGENTS.md docs/adr/0020-invoice-viewer.md
```

---

### Task 1: Spike — is `ImageRenderer` PDF text extractable, and which document keys does Quartz add?

Spec 5.4, 6. Size: small. Verified headlessly: two pinning tests.

**Files:** Create `widget/AppTests/InvoicePDFTests.swift`, with only these two tests for now.

- [ ] **Step 1: Write the two tests.**
  1. `testImageRendererPdfTextIsExtractable`:
     - Make one A4 page with `CGContext(consumer: CGDataConsumer(data: NSMutableData), mediaBox: &box, nil)`, `beginPDFPage(nil)`, `ImageRenderer(content: Text(verbatim: "Należność ogółem 15\u{00A0}460,15 PLN").font(.system(size: 9)).environment(\.colorScheme, .light)).render { size, draw in … draw(ctx) }`, `endPDFPage()`, `closePDF()`.
     - `PDFDocument(data:)!.page(at: 0)!.string` contains `Należność ogółem` and `460,15`.
  2. `testQuartzDocumentAttributes`: the same PDF made with `auxiliaryInfo: nil` → print `documentAttributes?.keys` sorted. Assert that none of `PDFDocumentAttribute.titleAttribute`, `.authorAttribute`, `.subjectAttribute`, `.keywordsAttribute` or `.creatorAttribute` is present.
- [ ] **Step 2: Run** `APP_TESTS` and record the outcome.
  - **Test 1 passes** → the main mechanism (spec 7.11) stands.
  - **Test 1 fails** → Task 3 uses the fallback: one `NSHostingView` per page, sized to the page, never shown, `dataWithPDF(inside:)`, pages joined with `PDFDocument.insert(_:at:)`. Change test 1 to make its page through that path, and make it pass.
  - **Test 2**: write the printed key list into the test as `let quartzKeys: Set<String> = [...]` and assert equality, so a macOS change is noticed. If any forbidden key is present, stop and report to the orchestrator.
- [ ] **Step 3: Verify.** `GREEN`; `KsefAppTests` start + 2.
- [ ] **Step 4: Commit** `test(app): pin PDF text extraction and Quartz document keys`. The body states the outcome (main path or fallback) and the pinned keys.

---

### Task 2: Blocks, pagination and the file name (Core)

Spec 7.10, 7.11 (file name). Size: medium. Verified headlessly: fully.

**Files:**
- Create `widget/Core/InvoiceBlocks.swift`, `widget/CoreTests/InvoiceBlocksTests.swift`.
- Modify `widget/App/Views/InvoiceView.swift`: the body iterates `invoiceBlocks(document)` through `InvoiceBlockView`. Rendering is unchanged.

**Interfaces:**
- Produces:
  ```swift
  public enum InvoiceSectionPart: Hashable, Sendable { case head(Int), tail(Int) }
  public enum InvoiceBlock: Hashable, Sendable {
      case notices, title, section(InvoiceSectionPart), linesHeader(orders: Bool), line(Int), orderLine(Int),
           vat, total, issuerCaption, issuerField(Int)
  }
  public func invoiceBlocks(_ document: InvoiceDocument) -> [InvoiceBlock]
  public struct PageBreaks: Equatable, Sendable { public let pages: [Range<Int>]; public let repeatsHeader: [Bool] }
  /// Greedy; never splits a block. headers: header block index → the block indices of the lines it heads.
  public func paginate(heights: [Double], pageHeight: Double, headers: [Int: ClosedRange<Int>]) -> PageBreaks?
  public func pdfFileName(issueDate: String, invoiceNumber: String, ksefNumber: String) -> String
  // App: struct InvoiceBlockView: View { let document: InvoiceDocument; let block: InvoiceBlock }   (reuses the C1 subviews)
  ```
  - **Block order** (spec 7.10):
    1. `notices` (only when any);
    2. `title`;
    3. head sections;
    4. `linesHeader(false)` + lines (only when any);
    5. `linesHeader(true)` + order lines (only when any);
    6. `vat` (only when rows);
    7. `total`;
    8. tail sections, where the `.issuer` section becomes `issuerCaption` + one `issuerField(j)` per field.
  - **`paginate`:**
    - A page that starts at a block inside a header's range repeats that header; its height counts.
    - A header never ends a page: if the next block does not fit after it, the header opens the next page.
    - It returns nil when a block (plus a repeated header where it applies) is taller than `pageHeight`.
    - Empty input → `PageBreaks(pages: [], repeatsHeader: [])`.
  - **`pdfFileName`** follows spec 7.11 exactly.

- [ ] **Step 1: Write the failing tests** (`InvoiceBlocksTests`; the documents come from `invoiceFixture` + `invoiceDocument(xml:facts:)` with C1 Task 3's `facts`).
  1. `testBlocksFollowTheDocumentOrder` (`fa3-full`):
     ```
     [.title, .section(.head(0)), .section(.head(1)), .section(.head(2)), .section(.head(3)), .section(.head(4)), .section(.head(5)),
      .linesHeader(orders: false), .line(0), .line(1), .line(2), .line(3), .line(4), .line(5), .vat, .total,
      .section(.tail(0)), .section(.tail(1)), .section(.tail(2)), .issuerCaption,
      .issuerField(0), .issuerField(1), .issuerField(2), .issuerField(3), .issuerField(4), .issuerField(5),
      .section(.tail(4)), .section(.tail(5))]
     ```
  2. `testBlocksOfTheAdvanceFixture` (`fa3-zal`):
     ```
     [.title, .section(.head(0)), .section(.head(1)), .section(.head(2)), .section(.head(3)),
      .linesHeader(orders: true), .orderLine(0), .orderLine(1), .vat, .total, .section(.tail(0)), .section(.tail(1))]
     ```
     A document with notices starts `[.notices, .title, …]`. Use the Task 3 test 16 document from C1.
  3. `testPaginate`:

     | heights | pageHeight | headers | pages | repeatsHeader |
     |---|---|---|---|---|
     | [100, 50, 300, 300, 300] | 700 | [1: 2...4] | [0..<3, 3..<5] | [false, true] |
     | [350, 350] | 700 | [:] | [0..<2] | [false] |
     | [] | 700 | [:] | [] | [] |
     | [800] | 700 | [:] | nil | — |
     | [600, 50, 100] | 700 | [1: 2...2] | [0..<1, 1..<3] | [false, false] |
     | [50, 680, 680] | 700 | [0: 1...2] | nil | — |
     | [10, 50, 345, 345, 650] | 700 | [1: 2...4] | [0..<3, 3..<4, 4..<5] | [false, true, true] |
  4. `testTenThousandLinesPaginate`: heights `[30, 20] + Array(repeating: 14, count: 10_000)`, pageHeight `747.89`, headers `[1: 2...10_001]`:
     - 197 pages;
     - the first page is `0..<51` (title, header, 49 lines);
     - every later page holds 51 lines, except the last, which holds 6;
     - `repeatsHeader` is false for page 1 and true for all others.
  5. `testPdfFileName`, with `N = "1234567890-20261210-ABCDEF012345-01"` and issue date `2026-12-10` unless stated:

     | invoiceNumber | Expected |
     |---|---|
     | `FV/2026/12/0001` | `Faktura 2026-12-10 FV-2026-12-0001.pdf` |
     | `A:B\C..` | `Faktura 2026-12-10 A-B-C.pdf` |
     | `FV\u{202E}1` | `Faktura 2026-12-10 FV1.pdf` |
     | `` | `Faktura 2026-12-10 1234567890-20261210-ABCDEF012345-01.pdf` |
     | `///` | `Faktura 2026-12-10 1234567890-20261210-ABCDEF012345-01.pdf` |
     | 200 × `a` | `Faktura 2026-12-10 ` + 59 × `a` + `.pdf` |
     | `Faktura nr 1 / 2026` | `Faktura 2026-12-10 Faktura nr 1 - 2026.pdf` |
     | `ąę/1` | `Faktura 2026-12-10 ąę-1.pdf` |
     | `FV/1` with issue date `2026/12/10` | `Faktura FV-1.pdf` |

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement.** Then switch `InvoiceView`'s body to `ForEach(invoiceBlocks(document), id: \.self) { InvoiceBlockView(document: document, block: $0) }` inside the existing body stack. C1 ended with a plain `VStack` for the body and a `LazyVStack` only around the line rows (one lazy stack around everything did not draw the tail sections offscreen; spec section 16): keep that shape, with the line blocks in the lazy part.
- [ ] **Step 3: Verify.**
  - `TEST_RUNNER_SETTINGS_RENDER_DIR=<tmp> APP_TESTS`: the ten C1 invoice renders still pass. Compare each PNG with C1's by eye: same content, same order.
  - `GREEN`: `KsefCoreTests` start + 5.
- [ ] **Step 4: Commit** `feat(core): invoice block order, pagination and PDF file name`.

---

### Task 3: The PDF maker

Spec 7.11. Size: medium–large. Verified headlessly: PDFKit assertions and page renders.

**Files:**
- Create `widget/App/InvoicePDF.swift`.
- Modify `widget/AppTests/InvoicePDFTests.swift`, `widget/App/Views/InvoiceView.swift` (a `pdfFooter` view only).

**Interfaces:**
- Produces:
  ```swift
  @MainActor enum InvoicePDF {
      static let pageSize = CGSize(width: 595.28, height: 841.89)
      static let margin: CGFloat = 36, footerHeight: CGFloat = 22
      static var pageHeight: Double { 841.89 - 2 * 36 - 22 }   // 747.89, given to paginate
      enum Failure: Error, Equatable { case doesNotFit }      // text: "Nie można przygotować PDF: część faktury nie mieści się na stronie."
      /// `ambient` exists for the dark-mode test: the pages are always drawn light inside it.
      static func make(_ document: InvoiceDocument, ambient: ColorScheme = .light) throws -> Data
      static func pageBreaks(for document: InvoiceDocument) -> PageBreaks?          // internal, for tests
      static func pageContent(for document: InvoiceDocument, page: Int) -> some View // internal: the page stack without the footer
  }
  ```
  1. Measure each block's `InvoiceBlockView` at width 523.28 with `ImageRenderer(…).render { size, _ in }`. The closure reports the size without drawing. The space between blocks belongs to the block: each `InvoiceBlockView` in the PDF carries `.padding(.bottom, 12)` and is measured with it, and the page stack uses `spacing: 0`, so the heights given to `paginate` are exactly what is drawn.
  2. `paginate(heights:pageHeight:headers:)`, with each `linesHeader` mapped to its following line blocks. nil → throw `.doesNotFit`.
  3. For each page: a `VStack(alignment: .leading, spacing: 0)` of the page's blocks, preceded by the repeated header when `repeatsHeader`, with the footer pinned at the bottom.
     - Wrap it as `.environment(\.colorScheme, .light)` inside `.environment(\.colorScheme, ambient)`.
     - Draw it into the single PDF context, which has `auxiliaryInfo: nil`, at the 36 pt margin.
     - Or use Task 1's fallback, if that is the recorded outcome.
  4. Return the `Data` from the consumer. Write no file.

- [ ] **Step 1: Write the failing tests** (`InvoicePDFTests`, documents built as in Task 2).
  1. `testPdfTextIsExtractable`:
     - `fa3-minimal` → `pageCount == 1`, and the page string contains `Faktura nr`, `1234567890-20261210-ABCDEF012345-01`, `Należność ogółem`, `123,00`, `Podgląd pliku XML z KSeF, nie oficjalna wizualizacja` and `Strona 1 z 1`.
     - `fa3-full` → `pageCount == InvoicePDF.pageBreaks(for: document).pages.count` (not pinned to 1: about a hundred rows and three tables may not fit one A4 page); page 1 contains `Strona 1 z <that count>`; the joined page strings contain `460,15`.
  2. `testFiveHundredLinesPaginateWithRepeatedHeaders` (C1 Task 3 test 24's document):
     - `pageCount` equals the number of pages `paginate` gives for the measured heights (expose `InvoicePDF.pageBreaks(for:)` as `internal` for the test) and is ≥ 2;
     - every page's `bounds(for: .mediaBox)` is 595.28 × 841.89 ± 0.01;
     - every page from 2 on contains `Cena jedn. netto`;
     - the last page contains `Strona <n> z <n>`.
  3. `testPdfPagesHaveNoAnnotations`: `fa3-full` and the hostile document (C1 Task 5) → every page's `annotations.isEmpty`.
  4. `testPdfCarriesNoInvoiceMetadata`: `documentAttributes` keys equal Task 1's `quartzKeys`; no title, author, subject, keywords or creator.
  5. `testHostileTextHasNoBidiOverride`: the hostile document → no page string contains U+202E.
  6. `testDarkInputStillRendersLight`:
     - `make(fa3-full, ambient: .dark)`;
     - rasterize page 1 with `page.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox)`;
     - the pixel at (20, 20) has r, g, b ≥ 0.95;
     - some pixel in the title area has luminance ≤ 0.3.
  7. `testTheCapsFitOnAPage`: `make` does not throw for a document built from `fa3-minimal` with:
     - a 512-character `P_7`;
     - a 3500-character single-paragraph `StopkaFaktury`;
     - a seller with every field at its schema maximum (A.1): `Nazwa` 512, `AdresL1` 512, `AdresL2` 512, three `DaneKontaktowe` with `Email` 255 and `Telefon` 16.
  8. `testEveryPageFitsItsBudget`: for `fa3-full` and the 500-line document, render each page's content stack (without the footer) through the internal `InvoicePDF.pageContent(for:page:)` with `ImageRenderer` and measure it → height ≤ 747.89 + 0.5 on every page. This catches any spacing that `paginate` did not see.
  9. `testMakingAPdfWritesNoFiles`: the contents of `NSTemporaryDirectory()` and of the test's own temp folder are the same before and after `make(fa3-full)`.
  10. `testRenderPdfPages`: write PNG renders of page 1 and the last page, for `fa3-full` and for 500 lines (`page.thumbnail`), to `SETTINGS_RENDER_DIR` when set.

  Run `APP_TESTS` → compile failure.
- [ ] **Step 2: Implement** as in Interfaces.
- [ ] **Step 3: Verify.**
  - Look at the four PNGs:
    - A4 proportions;
    - nothing clipped;
    - the repeated header on page 2;
    - the footer on every page;
    - light colours.
  - `GREEN`: `KsefAppTests` start + 2 + 10.
- [ ] **Step 4: Commit** `feat(app): A4 invoice PDF drawn from the viewer's block views`.

---

### Task 4: Save, print and the toolbar

Spec 7.11. Size: small. Verified headlessly: a toolbar render; the panels compile. Left for the owner: saving and printing.

**Files:** Modify `widget/App/InvoiceWindow.swift`, `widget/App/Views/InvoiceView.swift`, `widget/AppTests/InvoiceRenderTests.swift`.

- [ ] **Step 1: Write the render test.** `testRenderToolbarWithDocument`: an `InvoiceView` whose state holds `fa3-full`'s document renders the buttons `Zapisz PDF…` and `Drukuj…`, beside `Otwórz w KSeF` and `Pokaż w Finderze`. Look at the PNG.
- [ ] **Step 2: Implement.**
  - **Zapisz PDF…** (⌘S):
    1. Set the phase to `Przygotowywanie PDF…` and disable the toolbar.
    2. Call `InvoicePDF.make`.
    3. Open an `NSSavePanel` with `nameFieldStringValue = pdfFileName(...)` and `allowedContentTypes = [.pdf]`, as a sheet on the viewer window.
    4. `data.write(to:options: .atomic)`.
    5. On error, show an `NSAlert` with the title `Nie można zapisać PDF` and `informativeText` = the error's `localizedDescription`. `.doesNotFit` shows its pinned text instead.
  - **Drukuj…** (⌘P):
    1. `PDFDocument(data:)` of the same bytes.
    2. `printOperation(for: NSPrintInfo` with an A4 paper size and zero margins, `scalingMode: .pageScaleNone, autoRotate: false)`.
    3. `jobTitle = "Faktura \(document.ksefNumber)"`.
    4. `runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)`.
  - **No path is fixed.** Nothing is written anywhere except the chosen file.
- [ ] **Step 3: Verify.** `GREEN`; `KsefAppTests` start + 2 + 10 + 1.
- [ ] **Step 4: Commit** `feat(app): save and print the invoice PDF`.

---

### Task 5: Notification clicks open the announced invoices

Spec 7.11 (Notification clicks). Size: medium. Verified headlessly: the numbers reach the shell; `userInfo` re-validation; the stepper. Left for the owner: the real click, including a cold launch.

**Files:**
- Modify `widget/Core/Run.swift`, `widget/Core/InvoiceLocate.swift`, `widget/CoreTests/RunTests.swift` (the rig gains an optional `notifyInvoices:` parameter, default nil), `widget/CoreTests/InvoiceLocateTests.swift`.
- Modify `widget/App/Notifier.swift`, `widget/App/AppModel.swift`, `widget/App/AppDelegate.swift`, `widget/App/InvoiceWindow.swift`, `widget/App/Views/InvoiceView.swift`.
- Create `widget/AppTests/InvoiceStepperTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  // RunOptions: public var notifyInvoices: (@Sendable (String, String, [String]) async throws -> Void)? = nil
  // run(): when set, called instead of notify; numbers = summary.saved.map(\.ksefNumber).prefix(50) for the
  //        complete, partial and recovery notifications; [] for the failure notification
  public func invoiceRefs(fromUserInfo userInfo: [AnyHashable: Any]) -> [InvoiceRef]   // key "ksefNumbers"
  // Notifier.post(_ title: String, _ body: String, ksefNumbers: [String] = []); userInfo only when non-empty
  // Notifier: userNotificationCenter(_:didReceive:withCompletionHandler:) → refs → onOpenInvoices(refs) on the main actor
  struct InvoiceStepper: Equatable { let count: Int; var index: Int
      var label: String; var canGoBack: Bool; var canGoForward: Bool }   // label "<index+1> z <count>"; no wrap-around
  ```
  - `AppModel` wires `notifyInvoices: { try await Notifier.post($0, $1, ksefNumbers: $2) }`.
  - The delegate is installed in `applicationWillFinishLaunching(_:)` when the settings load as ready, through a new `Notifier.installDelegate(onOpenInvoices:)`. An unconfigured launch never calls it.

- [ ] **Step 1: Write the failing tests.**
  1. `RunTests.testRunPassesTheAnnouncedNumbers`: `rig(invoices: [fakeInvoice(1), fakeInvoice(2)], notifyInvoices: <recorder>)` → one call, with title `KSeF: 2 nowe faktury`, and numbers `[fakeInvoice(1).metadata.ksefNumber, fakeInvoice(2).metadata.ksefNumber]`. The legacy `notify` recorder stays empty.
  2. `RunTests.testAFailureNotificationCarriesNoNumbers`: an authentication failure → one call with title `KSeF: błąd pobierania faktur` and numbers `[]`.
  3. `RunTests.testTheRecoveryNotificationCarriesOnlyNewNumbers`: C1 Task 1 test 11's setup → numbers `[fakeInvoice(4).metadata.ksefNumber]`.
  4. `RunTests.testNumbersAreCappedAtFifty`: 55 fake invoices → `numbers.count == 50`, `numbers.first == fakeInvoice(1).metadata.ksefNumber`.
  5. `InvoiceLocateTests.testInvoiceRefsFromUserInfoKeepOnlyValidNumbers`, with `N1 = "1234567890-20261210-ABCDEF012345-01"`, `N2 = "1234567890-20261210-ABCDEF012345-02"`:
     - `["ksefNumbers": [N1, "../x", 5, N2]]` → `[InvoiceRef(side: .purchase, ksefNumber: N1, knownViewUrl: nil), InvoiceRef(side: .purchase, ksefNumber: N2, knownViewUrl: nil)]`;
     - `[:]` → `[]`;
     - `["ksefNumbers": "N1"]` → `[]`;
     - 60 valid numbers → 50.
  6. `InvoiceStepperTests.testLabelsAndBounds`:
     - `InvoiceStepper(count: 3, index: 0)` → label `1 z 3`, `canGoBack == false`, `canGoForward == true`;
     - index 2 → `3 z 3`, forward false;
     - count 1 → the stepper is hidden (the view shows it only when `count > 1`).

  Run `CORE_TESTS` and `APP_TESTS` → compile failures.
- [ ] **Step 2: Implement.**
  - `‹` and `›` call `InvoiceViewState.load(refs[index])` with the new index.
  - The window is reused. A new click replaces the refs.
- [ ] **Step 3: Verify.**
  - Every earlier `RunTests` test passes unchanged, because the rig's default leaves `notifyInvoices` nil.
  - `GREEN`: `KsefCoreTests` start + 5 + 5; `KsefAppTests` start + 2 + 10 + 1 + 1.
- [ ] **Step 4: Commit** `feat: open announced invoices from a notification click`.

---

### Task 6: Docs, the ADR-0020 amendment and the single app build

Spec 11, 12. Size: small.

**Files:** Modify `README.md`, `AGENTS.md`, `docs/adr/0020-invoice-viewer.md`.

- [ ] **Step 1: ADR-0020.** Under `## Decision` item 4, replace "decided in C2 Task 1; this record is amended with the outcome" with the outcome and the pinned Quartz keys. This record is still `proposed` and not yet accepted, so an in-place amendment is allowed. If the orchestrator has already marked it accepted, add ADR-0022 instead, superseding that clause.
- [ ] **Step 2: README** (every statement cites its function and test).
  - "Podgląd faktury" gains PDF (the file name, no metadata or links, the footer), print, and notification clicks with `‹ ›`.
  - New section "After updating to PDF export": spec 11 items 6–7, and the residual (Preview auto-linking).
- [ ] **Step 3: AGENTS.md.** Remove the "PDF export… (PR C2)" follow-up, and mention PDF and notification clicks in the first paragraph.
- [ ] **Step 4: Pre-build checks.**
  - `git status --short` → the three docs.
  - `git grep -n <your login name>` → nothing.
  - The import check prints the four modules.
  - `GREEN`: `KsefCoreTests` start + 10, `KsefWidgetTests` start + 0, `KsefAppTests` start + 14.
  - `E2E_BUILD` succeeded.
- [ ] **Step 5: Build the app, once.** Run `scripts/build-app.sh` and read the whole output. Expect:
  - no warnings;
  - the hardened-runtime and entitlements checks passing;
  - `cdhash`;
  - `built … (not installed)`.

  Then the `pluginkit` checks. Do not open the app.
- [ ] **Step 6: Commit** `docs: invoice PDF, printing and notification clicks`.

---

## Done when

- `KsefCoreTests` (start + 10) and `KsefAppTests` (start + 14) pass offline, `KsefWidgetTests` is unchanged, and `KsefE2ETests` compiles.
- Task 1's outcome is recorded in ADR-0020 and in its commit body.
- The four PDF page PNGs and the toolbar PNG were looked at. The C1 invoice renders are unchanged by eye after the block refactor.
- No frozen fixture changed.
- The app was built once, not installed or launched. The `pluginkit` check prints `0`. `git status` is clean.
- CI is green on the pull request's latest commit; give the run link.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after installing (spec 11) |
|---|---|---|
| 1 | text extraction and Quartz keys pinned | — |
| 2 | block order, page ranges, 10 000 lines, file names | — |
| 3 | A4 pages, footer, every page within its height budget, no annotations, no metadata, light on dark, caps fit, no temp files | the PDF in Preview: selectable text, URL-like text not clickable (item 7) |
| 4 | toolbar render; panels compile | **Zapisz PDF…** proposes the name; **Drukuj…** prints the same pages (item 7) |
| 5 | numbers reach the shell, recovered excluded, capped, re-validated; stepper | a notification click opens the viewer, also when the app was quit; `‹ ›` steps (item 6) |
| 6 | docs, one ad-hoc build | — |
