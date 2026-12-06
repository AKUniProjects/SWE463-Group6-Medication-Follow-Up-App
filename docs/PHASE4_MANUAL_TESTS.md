# Phase 4 manual verification

## Android runtime results

Source: [Phase 4 verification notes](PHASE4_LIMITATIONS.md#verification-notes) and [original screenshot index](phase4-evidence/README.md). Platform: Pixel 5 API 33, fictional Firebase-emulator records. The evidence index identifies the Phase 4 implementation baseline. The table summarizes the team's recorded Android test observations.

| Flow | Expected result | Recorded observation | Evidence |
|---|---|---|---|
| Role access and linking | Correct role navigation and consented sharing. | Patient session resumed, doctor signed in, and patient consent created an active link. | Android linked-patient and dashboard captures. |
| Medication edit/deletion | Eligible slots update; obsolete alarms are removed. | Today reflected eligible slots; deletion removed the 22:43 alarm and 23:13 follow-ups. | Today-after-edit and deletion captures; runtime notes. |
| Scheduled reminders | Android delivers reminders and rebuilds future scheduling after reopening. | Reminder delivery and force-stop/reopen alarm restoration are recorded. | Reminder shade and restart captures. |
| Confirmation/history | Saved Taken record; related notification removed; history updates. | Confirmation removed the corresponding tray item/follow-up and kept the next daily reminder; historical missed records were visible. | Confirmation, tray and history captures. |
| Doctor details/history/revocation | Read-only data for the selected linked patient; access ends after revocation. | Week/Month history opened; revocation hid records while patient dose records remained. | Doctor history, revoked-access and dashboard captures. |
| Additional follow-up | Notify at the configured overdue boundary. | The 22:11 dose posted a follow-up at 22:41. | Follow-up notification and runtime notes. |
| Insights | Patient and doctor use the same calculation. | Both displayed 25%, or 2 of 8 evaluated doses. | Patient Insights and dashboard captures. |
| Refill reminder | Low stock triggers the reminder. | The 09:00 refill notification was recorded with a controlled clock adjustment. | Refill notification and runtime notes. |
| Permissions/offline | Explain denied permissions or connection problems. | Permission restoration and cached/offline-save feedback were captured. | Settings and offline captures. |

## Automated test results

The 6 December verification passed analysis with no issues, 468 Flutter tests and 62 Firestore-rule tests. [Results and saved output](phase4-evidence/final-verification/README.md).
