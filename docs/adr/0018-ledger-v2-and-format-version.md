# ADR-0018 — Ledger v2 lines, a folder format version, a rebuild from the previous year, dedupe on read and a tolerated torn last line

Date: 2026-12-15
Status: accepted

## Context

The month breakdown, the top suppliers and clients, and the tax estimates need each ledger line's counterparty. KSeF metadata gives the seller's NIP and name and the buyer's identifier (`type` Nip|VatUe|Other|None, `value`) and name. The ADR-0013 line has neither, nor `permanentStorageDate`.

The owner's ledger already holds the year's lines. The installed build sums every line it reads. A torn last line makes the file unreadable. Two writers (two app copies, or a synced folder) can append the same invoice twice.

The architecture review agreed to:
- rebuild from the start of the previous year rather than patch the old lines;
- add a folder format version;
- dedupe on read;
- tolerate a torn last line.

Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (6.5, 7.13).

## Decision

**Lines.** New ledger lines add `permanentStorageDate`, `invoiceNumber`, `invoiceHash`, `counterpartyType`, `counterpartyId` and `counterpartyName` after `vatAmount`, the last two omitted when null. The hash lets sales XML be downloaded and verified without another query (ADR-0019). The counterparty fields are:
- for purchases: `Nip`, the seller's NIP and the seller's name;
- for sales: the buyer's identifier type and value and the buyer's name, verbatim.

**Folder format.** `identity.json` gains `formatVersion` (missing means 1; this change makes it 2). A folder with a newer version than the app knows is refused before anything is read.

**Upgrade.** On the first run with a version-1 folder that has ledger files, at the ledger step after a complete download (never in a dry run or after a failed login):
1. `ledger.jsonl` and `ledger-state.json` are renamed to `ledger-v1.jsonl` and `ledger-state-v1.json`, with a numeric suffix if those names exist;
2. a new `ledger-state.json` records `since` = the previous year before any query;
3. `identity.json` is written with version 2;
4. the ledger is synced.

A subject without a usable checkpoint always starts at 1 January of `since` (ADR-0016's explicit start). A rebuild interrupted by a rate limit therefore resumes the previous year in later runs.

**Dedupe on read.** Readers keep the first line per (subject, KSeF number), and per KSeF number in `index.jsonl`, and count the dropped duplicates. There is no lock now; if one is ever needed, it is `flock` on a file in the private app folder.

**Torn last line.** An unterminated, undecodable last line of `index.jsonl` or `ledger.jsonl` is truncated by the run and reported. A bad line anywhere else still stops loudly. Read-only loaders skip such a line and never write.

This amends ADR-0013's line format and its append-only rule (the one-time rename), and its "deleting both files rebuilds the current year".

## Consequences

**Cost.** The upgrade run spends up to 17 metadata queries, 19 from 22 December, 11 in January. The summary line says "w przygotowaniu" until both sides complete once. The v1 files stay as a backup.

**Rollback.** A rollback to the installed build reads the v2 lines and ignores `formatVersion`. It rewrites `ledger-state.json` without `since`, so the previous year is hidden until the next rebuild.

**Amendment (2026-12-17, from a rollback probe and the reviews).** No rebuild followed such a rollback on its own: the returning build pinned `since` to the current year and kept the old-shape lines the installed build had appended. The rebuild rule is therefore wider than the upgrade above. The ledger files are moved aside (`ledger-state.json` first, then `ledger.jsonl`) and rebuilt from the previous year when ledger files exist and any of these holds:
- the identity is version 1;
- there is no `identity.json`;
- the identity is version 2 and `ledger-state.json` has no `since`, which only a build without `since` writes.

A version-2 folder is marked version 1 before the first rename, so a stop between the steps is finished by the next run. A later backup gets the next free suffix (`ledger-v1-2.jsonl`). The cost is that of the upgrade. A refusal of a newer folder still appends the run's failure section to that folder's report, as every refused folder does.

**Counterparty shapes.** They are stored verbatim, so a different shape on PROD needs no migration.
