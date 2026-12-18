# ADR-0019 — The XML of sales invoices is stored too, never announced, within a ceiling of the shared download cap

Date: 2026-12-15
Status: accepted

## Context

ADR-0013 keeps sales invoices as summary data only: their metadata is in the ledger, and nothing is downloaded. The owner decided that the XML of sales invoices is stored too, so that a client row in the summary window can open its invoice (the KSeF page now, the coming invoice viewer later).

KSeF allows 64 single-invoice downloads per hour per context, and the app keeps a cap of 60 per rolling hour. Purchase downloads and their notifications are the app's purpose and must never be starved or delayed by sales.

Ledger v2 lines (ADR-0018) carry each invoice's hash, number and dates, so no extra metadata query is needed. Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (7.13.1).

## Decision

**Where.** Sales XML is saved byte for byte under `sales/YYYY/MM/<ksefNumber>.xml` in the invoice folder, under the same `identity.json`. A new append-only `sales-index.jsonl` lists the saved invoices, with keys in order: `ksefNumber, invoiceNumber, issueDate, buyerType, buyerId?, buyerName?, grossAmount, currency, permanentStorageDate, invoiceHash, file, savedAt`. It is deduplicated by KSeF number.

**What is downloaded.** Every sales line of the ledger without a sales-index entry, oldest first, verified against `invoiceHash`.

**When.** As the last step of a run, only after a complete purchase download, its announcement and the ledger, and only while the rolling-hour count of all downloads (purchases and sales) is below 30. The cap of 60 counts both indexes.

**Nothing announced.** Sales invoices are never notified, reported or shown as widget or menu rows. A sales failure never changes the run's outcome. It is shown in the summary window and as a health warning, never only in the log.

## Consequences

**Budget.** Purchases keep at least 30 downloads in any rolling hour, and their notification always comes first. A purchase burst above 30 in an hour that also had sales downloads continues the next hour, as any burst above 60 does today.

**Backfill.** The first backfill of the covered years takes a few hourly runs and no metadata queries.

**Disk.** The invoice folder grows by the sales XML. `invoices/`, `index.jsonl` and `state.json` are unchanged.

**Amendment (2026-12-17, from the reviews).**
- The widget snapshot is written before the sales step, so sales never delay it.
- A hash mismatch or a 4xx answer other than 401 and 429 skips that invoice for the run (at most three per run) and is reported; the step goes on, and in later runs the invoice is retried after the others (the app remembers the failed numbers until it is relaunched). A 429 stops the step without a warning. Other errors stop it and are reported.
- With an unreadable `sales-index.jsonl` the purchase cap for the run is 30, so both sides stay within 60.
- The reported problem is kept in memory only: after a relaunch it is shown again by the next run that meets it.

**Relation to other records.** Supersedes ADR-0013's "the sales side exists only as summary data". Extends ADR-0003's per-run download rules to a second index.
