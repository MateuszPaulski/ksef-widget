# ADR-0020 — Invoices are shown by a native viewer built from the stored XML, and exported as PDF from the same views

Date: 2026-12-17
Status: accepted

## Context

The owner wants to read a fetched invoice and save or print it, without going to the KSeF website. Each invoice is stored as its XML exactly as KSeF returned it (purchases in `invoices/`, sales in `sales/`, ADR-0019).

**What can be trusted.**
- Everything in that XML except the KSeF number and the hash is written by the issuer, and anyone can invoice this NIP. The XML is therefore hostile input.
- `index.jsonl` and `sales-index.jsonl` are files in the owner's folder. The widget snapshot, which feeds the menu, can be written by any process of the same user.

**The review's consensus** asked for:
- an `XMLParser` in `KsefCore` that builds a bounded, typed model;
- no WebKit, XSLT or HTML;
- a PDF drawn from the model;
- DOCTYPE refused;
- caps on size, depth and strings;
- inert payment links;
- a PDF without links or metadata;
- invoice paths derived from the validated KSeF number and issue date;
- the SHA-256 checked again before reading;
- notification-click handling.

Only the FA(3) schema (1-0E) was available to verify against.

Design: `docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md`.

## Decision

1. **Location.**
   - `KsefCore` finds an invoice only from a KSeF number that whole-matches `ksefNumberPattern`, and from the index entry's issue date, which must match `issueDatePattern` with a valid month.
   - The index's `file` field is never read.
   - The file is opened with `O_NOFOLLOW` and must be a regular file on the open descriptor. At most 5 MiB is read.
   - Its SHA-256 must equal the index's `invoiceHash` before anything parses it.
2. **Reading.**
   - The bytes must be UTF-8 and contain no `<!DOCTYPE` or `<!ENTITY`.
   - `XMLParser` then runs with external entities disabled explicitly, and aborts on any DTD callback.
   - The tree is bounded: depth 32, 200 000 elements, 10 000 lines, 20 000 scalars per text node.
3. **Model.**
   - A display model with app-owned labels and display-safe values (`displayText`, `displayParagraphs`).
   - Composed values isolate each issuer part with U+2068 … U+2069.
   - Every child of every container the builder enters is classified against the FA(3) XSD as read, silent or noticed. Anything else is named in a notice.
   - Other `Faktura` versions are rendered best-effort with a notice. Other roots are refused with a visible state.
   - No `URL` is built from XML content. The only link that opens is the allow-listed KSeF view URL from the index or the caller.
4. **Rendering.**
   - SwiftUI views of `Text(verbatim:)`, with no `Link`, `Form` or Markdown.
   - The issuer's free text appears only in one boxed section that says it is unchecked.
   - The screen and the PDF use the same views.
   - The PDF is A4. It is paginated by a pure Core function and drawn with `ImageRenderer` into a Quartz PDF context. It has no document metadata, no link annotations, and a footer on every page saying it is not the official KSeF visualisation.
   - **Fallback**, if the text cannot be extracted: draw each page from an `NSHostingView` and join the pages with PDFKit (decided in C2 Task 1; this record is amended with the outcome).
   - Printing prints the same PDF bytes. Saving goes through a save panel only.
5. **Entry points.**
   - Menu rows, widget links (matched exactly against recomputed view URLs from the index) and summary rows open the viewer.
   - ⌥ in the menu and a button in the viewer keep the KSeF page.
   - New-invoice notifications carry the announced KSeF numbers in `userInfo`. They are validated again on click.
6. **No new persisted state** for the viewer: no cache, no derived file, nothing in the snapshot.

## Consequences

- **The attack surface** is Foundation's `XMLParser` after a byte pre-check, plus SwiftUI text. There is no HTML engine and no XSLT, and the source check test forbids them.
- **Coverage.** Real invoices may carry data the model does not show. The notice names it, and the KSeF page remains one click away.
- **Strictness.** An invoice with a DOCTYPE or a non-UTF-8 encoding is not previewed. It can still be shown in Finder and opened in KSeF.
- **Only FA(3) is verified.** Earlier versions show a "may be incomplete" notice.
- **Pagination** depends on measured view heights. A block taller than a page fails the save visibly instead of clipping it, and the caps keep this unreachable.
- **UNCONFIRMED, checked by the owner:**
  - whether Preview turns URL-like text in a saved PDF into links;
  - whether a notification click reaches a quit app.

## Amendment (2026-12-17, from the reviews of PR C1)

- The hash check proves agreement with the hash recorded in `index.jsonl` when the invoice was downloaded, not with KSeF itself: both live in the invoice folder. The viewer's texts say exactly that. An independent hash list outside the folder would close the gap and is left as a follow-up.
- Bytes containing 0x00 are refused, so UTF-16 and UTF-32 cannot slip past the DOCTYPE scan. The file is opened with `O_NONBLOCK` as well.
- Unknown element names, schema codes and currency codes that are not plain ASCII of a bounded length are never placed in the app's own notices and titles.
- `displayText` keeps at most four combining marks per character and collapses runs of blank characters, for every caller.
- The PDF and notification parts of decisions 4 and 5 are delivered by PR C2; this record is amended again with the outcome of its text-extraction check.

## Amendment (2026-12-17, PR C2: the PDF as built)

- **The fallback was not needed.** The text-extraction check passed (`InvoicePDFTests.testImageRendererPdfTextIsExtractable`), so the main path of decision 4 stands: one `ImageRenderer` per page, drawn into one Quartz PDF context over in-memory data.
- **Document keys.** Quartz adds only `Producer`, `CreationDate` and `ModDate`. The test allows exactly those and fails on any other key (`testQuartzDocumentAttributes`, `testPdfCarriesNoInvoiceMetadata`). The producer string names the macOS version, which is accepted.
- **Layout.** The pages are laid out at a 756 pt width and drawn scaled by 9/13, so that the screen's views fit A4 with a 9 pt body. Captions and the title keep the screen's ratio; the footer is a real 7 pt. The issuer's free text carries a dashed rule on its left edge instead of a box, because a page break cannot cut a frame.
- **Decision 2 overstated the parser.** "Aborts on any DTD callback" is too strong: the byte check before parsing is the layer that refuses a DOCTYPE. The hardened parser alone reports no callback for an external entity declaration and returns empty text without reading anything (found by a review probe; `InvoiceXmlTests.testTheParserNeverReadsAnExternalEntity`).
- **Notification clicks (decision 5).**
  - The new-invoice, partial and recovery notifications carry at most 50 KSeF numbers of new invoices in `userInfo` (`RunTests.testRunPassesTheAnnouncedNumbers`, `testAPartialRunPassesTheNumbersItSaved`, `testTheRecoveryNotificationCarriesOnlyNewNumbers`, `testNumbersAreCappedAtFifty`).
  - The failure notification carries none, also when it says `Zapisano wcześniej: n.` (`testAFailureNotificationCarriesNoNumbers`, `testAFailureAfterSavingCarriesNoNumbersEither`).
  - A click re-validates every number and opens each invoice through the normal path (`InvoiceLocateTests.testInvoiceRefsFromUserInfoKeepOnlyValidNumbers`).
- **Accepted limits.**
  - Making the PDF runs on the main thread; the window shows `Przygotowywanie PDF…` and does not respond meanwhile (the times are in "Measured costs" below). `InvoicePDFTests.testLongInvoicesPaginate` prints the times and asserts the page count against the computed layout and a range, not seconds: 13 pages for 500 lines and 371 for 10 000 lines were measured on the development Mac and on the CI runner (both macOS 27.0.1).
  - A failed run that saved invoices earlier gives no click path to them.
- **Over-tall blocks (corrects the Consequences).** The Consequences sentence saying that the caps keep an over-tall block unreachable does not hold. For the PDF a section is a caption plus one block per field row, so it breaks between rows (`InvoicePDFTests.testThirtyCorrectedInvoicesBreakBetweenRowsAndRepeatTheCaption`, which checks the caption on page 2 only; `paginate` puts a caption at the top of every continuation page and never ends a page with it, `InvoiceBlocksTests.testPaginate`); a single row taller than a page, or a block wider than the page, still fails the export visibly and nothing is clipped (`testASingleRowTallerThanAPageStillFails`, `testABlockWiderThanThePageFailsInsteadOfBeingCutOff`). The issuer's heading and its unchecked-text caption are present on every page of that part (`testTheIssuerCaptionRepeatsOnEveryPageOfThatPart` checks presence, not position).
- **Measured costs.** About half a second for 500 lines and about 10 seconds for 10 000 short lines on the development Mac; the CI runner is slower and varies between runs, roughly 1.5 to 3 seconds and 35 to 55 seconds; an invoice at the reader's caps (10 000 lines plus 10 000 order lines, or long names) measured 22 to 27 seconds, a PDF of 60 to 100 MiB and a peak memory use above 1 GB. These are review measurements, not test assertions.
