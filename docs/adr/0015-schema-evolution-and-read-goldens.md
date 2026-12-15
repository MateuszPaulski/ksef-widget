# ADR-0015 — Persisted formats evolve additively; inherited data fixtures are read-compatibility goldens

Date: 2026-12-15
Status: accepted

## Context

The persisted types use synthesized or strict decoders, so adding a non-optional field would make the owner's existing files unreadable and stop every run, while the tests stay green. `saveSettings` rebuilds the settings from the form's draft, so a field the draft lacks would be reset.

The writers are pinned byte for byte to fixtures frozen from the removed TypeScript fetcher. That blocks even additive changes, although nothing but this app reads those files.

The coming features add settings, ledger fields and snapshot fields. Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (7.3).

## Decision

1. **New fields.** Every new field of a persisted type is optional or has a default and decodes with `decodeIfPresent`. Fields are never removed or retyped. The fields required today stay strict.
2. **Unknown keys.** Readers ignore unknown keys, so a rollback to an older build keeps reading newer files. Each file has a test for this.
3. **Writers keep what they cannot see.** A writer that rebuilds a file from partial input starts from the previous value; `saveSettings` starts from the previous settings.
4. **Frozen shapes.** Today's real file shapes are frozen once in `widget/CoreTests/Fixtures/shapes-2026-12.json`, and every later reader must load them.
5. **Read-compatibility goldens.** The inherited data-format fixtures (the index lines, `state.json` and the snapshot in `formats.json`, plus the new shapes) are never edited, and readers must keep reading them. Writers may change additively or by a recorded decision, and the writer test then changes with a stated reason. Display formats (amounts, notifications, the report, view URLs) stay byte-pinned, because the owner's existing reports and links use them.
6. **Round trips.** Load-after-save is tested for every file the app rewrites.

## Consequences

- A new field costs a default and a test, never a migration.
- A rollback stays safe for reading. An older build rewrites its files without the fields it does not know, so a later upgrade must tolerate their absence (rule 1).
- The folder's format version (`formatVersion` in `identity.json`) comes with the first change that cannot be additive (ADR-0018).
- Amends the fixture rule recorded in `AGENTS.md` and `widget/CoreTests/Fixtures/README.md`.
