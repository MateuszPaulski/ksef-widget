# ADR-0016 — The year ledger resumes across the year boundary and accepts an explicit rebuild start

Date: 2026-12-15
Status: accepted

## Context

ADR-0013 starts each ledger subject at the later of its checkpoint and Warsaw midnight on 1 January of the current year. On the first run of a new year the old checkpoint is therefore skipped. Invoices stored between the old year's last run and midnight (issued in the old year) are never recorded, and the old year's totals stay short for good. Deleting the ledger files rebuilds only the current year.

The coming month breakdown and its "previous period" depend on those invoices, and a later ledger format change needs to rebuild from an earlier year. The first affected run is on 1 January 2027. Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (7.1).

## Decision

- **Start.** A subject starts at its checkpoint when the checkpoint lies at or after 1 January of the previous year (Warsaw), and otherwise at the floor.
- **Floor.** The floor is 1 January of the current year, unless the caller passes an explicit rebuild year.

This supersedes ADR-0013's start rule. ADR-0013 is otherwise unchanged.

## Consequences

- The first run of a year finishes the old year with one or two extra metadata queries.
- After a pause of more than a year, the ledger still starts at the current year's 1 January, as before.
- The year summary line and its states are unchanged.
