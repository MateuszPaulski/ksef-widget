# ADR-0022 — The number of latest invoices is a setting carried by the snapshot's row count, and Zapisz rewrites only the rows

Date: 2026-12-18
Status: accepted

## Context

ADR-0006 fixed "the newest 8" for the menu and the widget. The owner wants one setting for how many of the newest invoices both show. The sandboxed widget reads only the snapshot, and the menu reads the same file.

## Decision

1. **The setting.** `settings.json` gains the optional `visibleInvoices` (1–100; missing means 8). An out-of-range value is clamped on read and never refused, and a value of the wrong type (text, a fraction, `null`, `true`, overflow) is read as missing, that is 8, because `Settings.validate` failing would make the whole file "damaged" and stop every run. It is written last, and only when set (ADR-0015).
2. **The snapshot carries exactly that many newest invoices; no snapshot key is added.**
   - The menu lists every row it finds.
   - The widget shows min(rows, what its size fits): the medium widget 3 less the banner and the footer, the large one 8.
   - The widget extension, its decoder and `Shared/` are unchanged.
   - A setup failure cannot read the setting, so it keeps the previous rows as they are (at most 100).
3. **Zapisz applies a changed count at once.** When the saved settings are verified, the NIP, environment and folder are unchanged, and the effective count changed (other fields may change in the same save), the app rewrites the snapshot's rows from `index.jsonl` (read-only), inside the run gate, and reloads the widget. It keeps every other field, `updatedAt` included, so the schedule and the stale banner still see the last run. Unverified settings (a changed NIP or environment that no run has accepted yet) never rewrite the rows: their environment's links would reach the snapshot before anything accepted them. No network is used. If the snapshot or the index cannot be read, nothing is written and the next run applies the count.
4. **Rejected.**
   - A `visibleInvoices` snapshot key with 100 rows always carried: a permanent key and changes to the extension, for nothing the row count does not already say.
   - Applying the count only at the next run: up to an hour of waiting, or KSeF queries through **Pobierz teraz**.

## Consequences

- Amends ADR-0006's "newest 8".
- The snapshot is now also written outside a run, but `updatedAt` still means "the last run".
- An older build that reads a 100-row snapshot lists 100 rows in the menu until its next run writes 8.
- Up to 100 rows make a long menu (NSMenu scrolls), by the owner's choice. The widget extension and its decoder are unchanged: the widget decodes any row count and shows only what fits.
- Invoices saved by a run that was quit during the download (the index ahead of the snapshot) can appear in the rows while `savedToday` keeps the old count, until the next run.
