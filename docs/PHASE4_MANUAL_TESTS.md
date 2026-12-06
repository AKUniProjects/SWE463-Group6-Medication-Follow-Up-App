# Phase 4 manual verification

## Existing team runtime record

Source: [Phase 4 verification notes](PHASE4_LIMITATIONS.md#verification-notes) and [original screenshot index](phase4-evidence/README.md). Platform: Pixel 5 API 33, fictional Firebase-emulator records. The evidence index identifies the Phase 4 implementation baseline. The following outcomes summarize those recorded observations; they are not a newly executed run.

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

## Final-version replay

Record the source version, date, device, expected result, actual result and pass/fail when performing the final run. Do not mark an unchecked row as passed.

- [x] Dependency installation, analysis (no issues) and Flutter tests (468 passed); see the [current verification record](phase4-evidence/final-verification/README.md).
- [x] Isolated Firestore-rule tests (62 passed), with current output saved.
- [ ] Confirm formatting using the team SDK; the read-only Dart 3.13.1 check reports 26 files would change.
- [ ] Register and link two fictional roles; test invalid input and consent.
- [ ] Add/edit/delete medication; update supply and check persistence.
- [ ] Confirm a dose; verify stock is consumed once and all shared views agree.
- [ ] Check Weekly/Monthly patient Insights and doctor Week/Month history.
- [ ] Verify Android reminders, follow-up, refill, permission denial and restoration.
- [ ] Verify doctor revocation, Back behavior and session isolation.
- [ ] Test a connection interruption between confirmation and stock deduction, including restart recovery; resolve any essential failure before tagging.
- [ ] Confirm that the today/tomorrow follow-up horizon and documented data environment meet the approved final scope.
- [ ] Confirm report/repository links and final member review.
- [ ] Create final-submission only for the exact final version that passed the checks.

Historical handoffs describe their original phase snapshots. Current Phase 4 behavior and resolved defects are recorded in PHASE4_LIMITATIONS.md.
