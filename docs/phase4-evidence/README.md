# Phase 4 evidence index

The Android captures use a Pixel 5 API 33 emulator and fictional records. The
web captures document earlier checks on local emulators. The Phase 4
implementation baseline is `4e230d4`. See the [limitations and verification notes](../PHASE4_LIMITATIONS.md).

## Recommended report figures

| Essential feature | Screenshot | What it shows |
|---|---|---|
| 1. Accounts and doctor linking | [Link success](fix07_android_doctor_linked.png), [Access revoked](fix07_android_doctor_revoked.png) | The patient approved sharing and the doctor later lost access. Registration and the consent form are outside these captures. |
| 2. Medication management | [Medication deleted](fix07_android_deletion_cancelled.png) | The app reports deletion and shows the remaining active medications. Alarm cancellation was verified separately. |
| 3. Medication reminders | [Scheduled dose reminder](fix07_android_dose_reminder_shade.png) | Android posted the medication name, dose amount, and scheduled time. |
| 4. Dose confirmation and history | [Dose confirmed](fix07_android_dose_confirmed.png), [Patient Week history](fix07_android_historical_backfill.png) | A dose was recorded and the timeline shows past missed entries. The runtime check established backfill and the absence of past alarms. |
| 5. Doctor dashboard | [Dashboard](fix07_android_doctor_dashboard.png), [Patient Details](fix07_android_doctor_patient_details.png), [Doctor Month history](fix07_android_doctor_history_month.png) | The doctor sees a linked patient, follow-up counts, and read-only schedule and history. |
| 6. Missed-dose follow-up | [Follow-up notification](fix07_android_followup_delivered.png) | Android posted a follow-up for the fictional 22:11 dose. The dashboard figure shows the physician's follow-up counts. |
| 7. Adherence statistics | [Patient Insights](fix07_android_patient_insights.png), [Doctor Dashboard](fix07_android_doctor_dashboard.png) | Weekly results match across roles at 25%, or 2 of 8 evaluated doses. |
| 8. Medication refill reminder | [Refill notification](fix07_android_refill_delivered.png) | Android posted a low-stock reminder at 09:00 with five tablets remaining. |

## Supporting Android captures

| Screenshot | What it shows |
|---|---|
| [Reopened app after force-stop](fix07_android_alarms_restored_after_restart.png) | Today after explicit reopening. The verification notes record the alarm counts. |
| [Reminder shade during background test](fix07_android_background_reminder.png) | Two posted medication reminders. The background state comes from the test procedure. |
| [Doctor Week history](fix07_android_doctor_history_week.png) | Read-only history grouped by date. |
| [Doctor revocation dialog](fix07_android_doctor_revoke_dialog.png) | Confirmation prompt and the access that will end. |
| [Dashboard after revocation](fix07_android_doctor_dashboard_after_revocation.png) | No remaining shared patient records in this fixture. |
| [Tray before confirmation](fix07_android_tray_before_confirmation.png), [Tray after confirmation](fix07_android_tray_after_confirmation.png) | The confirmed dose's reminder disappears while an unrelated follow-up remains. |
| [Notifications disabled](fix07_android_settings_denied.png), [In-app reminders](fix07_android_inapp_reminders_denied.png), [Notifications restored](fix07_android_settings_restored.png) | The disabled state, in-app fallback, and the restored permission and scheduling status. |
| [Offline start](fix07_android_offline_start.png), [Offline save attempt](fix07_android_offline_save.png) | Cached Today data and the medication editor's connection error. |
| [Today after schedule edit](fix07_android_today_after_edit.png) | The resulting eligible upcoming slots. The image does not include the editor or the prior schedule. |

## Earlier web captures

| Screenshot | What it shows |
|---|---|
| [Dashboard after revocation](doctor_dashboard_after_revocation.png) | A revocation message and a different patient still listed. |
| [Patient Details](doctor_patient_details.png) | Read-only schedule and weekly adherence for a different fixture. |
| [Doctor follow-up summary](doctor_patient_follow_up.png) | Missed and overdue counts in Patient Details. |
| [Doctor Week history](doctor_patient_history_week.png), [Doctor Month history](doctor_patient_history_month.png) | Read-only history in both periods. |
| [Revocation confirmation](doctor_revoke_confirmation.png) | The doctor-side confirmation dialog. |

## Evidence gaps

The current Edge banner was verified manually. The repository has no screenshot
of that Edge run. Other uncaptured steps include the successful medication edit
before-and-after, patient Month history, monthly Insights, the dedicated
patient follow-up screen, and a completed supply update. A web screenshot
showing a linking code was excluded from the published evidence.
