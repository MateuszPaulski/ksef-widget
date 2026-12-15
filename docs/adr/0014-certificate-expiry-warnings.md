# ADR-0014 — Certificate expiry: local reminders, an optional snapshot notice, and the cause named after a failed login

Date: 2026-12-15
Status: accepted

## Context

An expired KSeF certificate stops every fetch. The app stores the owner's certificate and can read its `notAfter` without the network. The owner wants a warning well ahead of that: a notification at 30, 7 and 1 days left, each sent once and remembered across restarts, and a state they can see in the menu, the settings window and the widget. The widget is sandboxed: it can read only the snapshot (ADR-0006), not the certificate. What KSeF answers for an expired certificate is not documented. It is probably either code 460 "Nieważny certyfikat" from the status poll, or 400 / 21115 "Nieprawidłowy certyfikat." at upload, and neither says "expired". The frozen test certificates expire on 2026-12-26. Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (6.2, 6.3, 7.2–7.5).

## Decision

- **Reading the date.** `notAfter` is parsed from the stored certificate, leniently: a parse problem gives no date, and never an error. It is never checked inside certificate loading.
- **Remembering which reminder was sent.** A new file in the app folder, `certificate-reminder.json` (`{"notAfter":"<ISO instant>","threshold":<1|7|30>}`, 0600), records the last threshold notified for the certificate with that `notAfter`. It is written only after the notification was posted. A new certificate starts over, because its `notAfter` differs.
- **When the reminder runs.** After each scheduled or manual run, in the app, never during a connection check.
- **The widget.** The snapshot (ADR-0006) gains an optional, display-ready `certificateNotice` string, present from 30 days before expiry. The widget shows it as its lowest-priority banner. A snapshot without it is unchanged, and the installed widget ignores it.
- **No local stop.** The app does not refuse to log in after `notAfter`. Only when a login fails and `notAfter` has passed does the run's reason become a Polish message naming the expired certificate. KSeF's own reason goes to the log.

## Consequences

- A parser bug or a wrong clock cannot stop a working certificate. They can only relabel a login failure that happened anyway.
- An expired certificate still costs one login attempt per hourly run, and no metadata query.
- The menu and the settings window read the certificate when shown. The widget notice is as current as the last run, so it can outlive a renewal by up to an hour.
- The medium widget loses one invoice row while the notice is shown.
- Deleting `certificate-reminder.json` re-sends at most the current threshold.
- Extends ADR-0006 (an optional snapshot field) and ADR-0011 (a file in the app folder); supersedes neither.
