# Phase 4: known limitations and design decisions (draft for the final report)

All eight Phase 4 development fixes are on `origin/main`. The implementation
baseline for this report is `4e230d4`.

## FIX-01: Patient Insights

- **Adherence formula differs from the Phase 2 mock-up.** The mock-up's "9 of 12 doses
  confirmed" counted overdue doses in the denominator. The approved, shared calculation is
  `confirmed ÷ (confirmed + missed)`: overdue and upcoming doses are shown in their cards but
  do not change the percentage (`DosePolicy.overdueCountsAsMissed = false`). The caption
  therefore reads "X of Y evaluated doses confirmed". Patient Insights and the Doctor
  Dashboard use the same `AdherenceCalculator`, so they always agree (covered by a test).
- **Theme:** the existing theme tokens were kept. Muted (#5F7383) and amber (#926025) are
  slightly darker than the brief's #738697 and #AF772E. The Inter font is not bundled.
- **Header:** standard app bar title; the mock-up's back button is not used because Insights
  is a top-level tab.

## FIX-02: Medication creation-time filtering

- **Device clock.** `createdAt` comes from the phone's clock, the same clock that decides
  overdue/missed statuses, so the two always agree. A wrong or manually changed phone clock
  shifts the creation time; it is not checked against server time.
- **Minute-level comparison.** Schedules are "HH:mm", so a slot is eligible when it is at or
  after the creation *minute*. A medication created at 08:00:59 still has its 08:00 dose.
- **Legacy medications.** Medications created before FIX-02 have no `createdAt`; all of their
  slots are still evaluated (previous behaviour). Invalid pre-creation records already saved
  for them are kept unchanged. Excluding them would need a one-time, opt-in backfill of
  `createdAt`, which was not performed. Nothing was deleted or migrated.
- **Confirmed doses are always kept.** A dose the patient marked as taken is never hidden,
  even if it was scheduled before creation, and its stock receipt is untouched.
- **Schedule editing.** FIX-08 extends the eligibility check to each newly added time.

## FIX-03: Missed-dose history backfill

How it works: on every status check (app start/sign-in after loading, resume, the minute
ticker, a new day, a medication change) the app finds past doses of the last 30 days that were
never saved and are already *missed* under the existing policy (4 hours late, or the next dose
of the same medication is due, also across midnight), and saves them as `missed` with the
existing per-dose transaction. Saved doses are skipped, so repeated runs write nothing.

- **Only known schedules are backfilled (no invented history).** Editing a medication
  overwrites its daily times, and the app keeps no schedule history. A new field,
  `scheduleChangedAt`, records when the *current* times took effect (set at creation, moved
  only when the times actually change; Firestore rules enforce this and only allow "now"
  within 10 minutes, so it cannot be backdated). Backfill never goes before it. Consequences:
  - Medications saved before FIX-03 (no `scheduleChangedAt`) and legacy medications are not
    backfilled at all until their times are next changed.
  - Days before a schedule change are not backfilled, even though the medication existed.
  - Deleted (inactive) medications are not backfilled: the deletion time is not stored, so the
    days the medication was still active are unknown.
  - These gaps make adherence *under-counted* for those days (no record rather than a wrong
    "missed"). A per-revision schedule history would be needed to close them.
- **30-day window.** Only the last 30 days (today included) are backfilled, matching the data
  the app loads and the Monthly statistics. After a longer absence, older days stay empty.
- **Snapshots use current details.** A backfilled record copies the medication's *current*
  name and dose amount; earlier edits of name/dose are not reflected in old records.
- **Time zone.** Past days are rebuilt in the device's *current* time zone; travelling across
  time zones can shift reconstructed slots.
- **Device clock.** Same trust assumption as FIX-02 (`scheduleChangedAt` is device time,
  bounded by the rules to ±10 minutes of the server).
- **Revalidation window.** Eligibility is re-checked against the latest medication data the
  app has received right before each write; a medication edited on another device in the last
  instant before a write can still receive one already-planned record. Rules do not cross-check
  dose records against medication schedules.
- **First run after a long absence** performs one small transaction per missing dose
  (roughly medications × daily times × days, e.g. ~260 for 3 × 3 × 29) in the background;
  History and Insights fill in as records arrive. A connection failure stops the run and the
  next check continues. Concurrent devices may both attempt the same dose; transactions and
  the "create only if absent" rule keep one record.
- **Unaffected:** missed doses never deduct stock and never schedule notifications (follow-ups
  still cover only today's and tomorrow's upcoming doses). Taken and missed remain final.

## FIX-04: Initial-loading state (resolved)

Cause: Today is built from two independent streams (the medication list and the saved dose
records), but `DoseProvider` only tracked the second. With medications first, Today showed
schedule-only statuses (a confirmed dose as Overdue, "0 of N"); with doses first it showed
false empty states. Resolution: an explicit readiness flag, `DoseProvider.isReady`
(medication list of *this* patient loaded **and** first saved-record snapshot received).
Until ready, all derived data is empty, Today/History/Insights show a loading (or error +
Retry) state, Mark as Taken is unavailable, and no status write, backfill or follow-up sync
runs. Once ready, background reloads (Retry, new day), confirmations and the backfill never
bring the full loading state back. No timers or delays are used.

- **Medication-list failures now block Today/History/Insights** with an error and Retry
  instead of showing a possibly wrong list (intended behaviour change).
- **A slow medication list delays Today's content**, instead of showing incomplete content.
- **Standalone screen tests** keep `PatientHomeScreen.isReady` defaulting to true; the app
  always passes the real value, and `DoseProvider.updateSession(medicationsLoaded:)` is a
  required argument so no caller can omit it.
- **Firestore offline/cache behaviour** (e.g. starting with no connection) is unchanged and
  was not part of FIX-04.
- **Manual slow-network check:** with Firestore requests artificially delayed in the
  browser, no incorrect intermediate state appeared; the loading block itself is brief
  locally because the web SDK delivers both snapshots together once its channel opens. Both
  arrival orders are verified by controlled widget tests.

## FIX-05: Doctor Patient Details and Patient History

Implemented: live, read-only Patient Details (11/11b) and a doctor-only Patient History
(Week/Month), both reading `DoctorDashboardProvider` by patient ID (no extra Firestore
subscriptions). One state gate for both screens: dashboard loading → dashboard error →
access removed (only once links have loaded) → patient loading → patient error → data, so a
revoked link never leaves stale records visible, including when going back from History.
Doctors have no editing/confirmation/stock/refill controls; Firestore rules (unchanged)
deny every linked-doctor write (covered by a new rules test). The patient History widgets
were moved unchanged into `widgets/dose_history_widgets.dart` and are shared.

Design differences from the Phase 2 references (`phase4-references`, evidence in
`docs/phase4-evidence/`):
- **Schedule cards are per dose time, for today.** The mock-up shows one card per medication
  with a single time; real medications can have several daily times, so each scheduled dose
  of today has its own card (name, "1 tablet • 8:00 AM", Upcoming/Taken/Overdue/Missed).
- **Header:** a standard Material app bar ("Patient Details" / "Dose history" with back
  arrow) and a "{name} • Read-only doctor view" line, instead of the mock-up's
  "MedFollow • Medication care" subtitle and boxed back button.
- **Follow-up card wording** follows the real data: "N missed confirmations · M overdue",
  "No missed confirmations this week", or "No evaluated doses this week yet" (the last one is
  new: never a success message without data). Overdue doses only exist today; older ones
  become missed (FIX-03).
- **Summary card caption** uses the shared "X of Y evaluated doses confirmed" (same formula
  as Insights and the dashboard), not the mock-up's "9 of 12 doses confirmed".
- **Medication cards open the patient's whole history**, not a per-medication view (the
  design does not define a per-medication filter).
- **Doctor history leaves out upcoming doses** (not yet history); Month is a single list like
  the patient's Month view.
- **Taken doses in the doctor history show both times** on two lines ("Scheduled: 8:00 PM" /
  "Confirmed: 4:47 PM · Taken", with the date in Month view). The patient's History keeps its
  original single line (confirmation time only).

Remaining limitations:
- Doctor screens show the **last 30 days** (the window the dashboard loads).
- "Access removed" covers revocation and links that are no longer active; the doctor's own
  Revoke Link action is FIX-06.
- Manual two-session testing used a separate local build on `127.0.0.1:3001` (a different
  web origin keeps a separate sign-in), because a debug `flutter run` web build only starts in
  the browser it controls.

## FIX-06: Doctor-side link revocation

Implemented: a red outlined **Revoke link** action on the doctor's Patient Details with a
confirmation dialog (names the patient; explains that access to schedule, history and adherence
ends and that medications and dose records are NOT deleted; Cancel / Revoke link). Pending
state with duplicate prevention; success returns to the dashboard with a snackbar; failures show
the error with Retry.

Implementation decisions:
- **No rule changes.** The existing `doctorLinks` rules already allow only a party of an ACTIVE
  link to change `status`, `revokedAt` (server time) and `revokedBy` (= the signed-in user);
  links cannot be deleted; a doctor cannot reactivate. Revocation touches only
  `doctorLinks/{patient_doctor}`; medications, dose records, stock and consumption receipts are
  unchanged (rules test added; verified manually: same 11 dose records and stock values).
- **"Already revoked" is only reported after a fresh read confirms it.** A failed write is
  re-checked with `linksForDoctor(activeOnly: false)`; network and permission errors that cannot
  be confirmed are reported as errors with Retry (the patient stays on the dashboard).
- **Immediate local removal + late-snapshot guard.** After success, `DoctorDashboardProvider.
  forgetPatient(link)` cancels that patient's subscriptions and drops cached records, counts and
  statistics at once. A late snapshot that still shows the SAME consent (`consentedAt`) as
  active is ignored; a fresh consent (re-link with a new code) is accepted.
- **Session safety.** Results that arrive after sign-out or an account switch are discarded
  (`DoctorRevokeOutcome.ignored`) and never change the new session.
- **Live patient-side state.** The patient's Doctor Linking screen now subscribes to its links
  while open (new optional `watchLinksWhere` / `watchLinksForPatient`), so a doctor-side
  revocation shows immediately ("Access ended by doctor. Ask for a new code to reconnect.").
- **Re-linking** after a doctor revocation needs a code issued after the revocation (existing
  lifecycle). Verified: the old code is refused ("Your doctor ended this link…"); a replaced
  code plus fresh consent restores access.

Remaining limitations:
- The patient sees the change live only while the Doctor Linking screen is open (no push
  notification); elsewhere it shows the next time that screen is opened.
- The confirmation dialog scrolls as a whole on very small screens with large text (found and
  fixed during testing: it overflowed at 320×568 with 1.6× text).
- FIX-07 gives network and service errors their own sign-in messages.

## FIX-08: Schedule-editing eligibility (resolved)

Problem: a daily time added by editing a medication (e.g. 12:00 added at 15:00) was treated as
if it existed since creation, so today's slot became overdue/missed. A single per-medication
timestamp cannot fix this without wrongly excluding unchanged times.

Implementation decisions:
- **Per-time start moments only for added times.** New optional field `timeAddedAt`
  (`"HH:mm" -> timestamp`). Times from creation have no entry and keep the FIX-02 rule; an added
  time is eligible from its entry (minute precision, so a slot at the edit minute counts). One
  shared helper (`slotEligibleFrom`) is used by `scheduledDosesForDay`, so Today, follow-ups,
  History/Insights, backfill and both doctor screens behave the same. No migration: missing =
  previous behaviour.
- **Repository computes it from the STORED medication** inside the edit transaction (never from
  the editor's draft; stale drafts are rejected by the revision check): added times get the edit
  moment (the same value as `scheduleChangedAt`), kept times keep their entry, removed times
  lose it. Reordering, name/dose/stock edits, supply updates, stock deductions and deactivation
  keep it unchanged.
- **Saved records are never filtered by it** (only generation is): confirmed, missed and overdue
  history of removed or re-added times stays visible exactly once (deterministic dose IDs), and
  stock receipts are unchanged. A time removed and re-added on the same day is treated as newly
  added at the re-add moment (earlier slots that day are not regenerated).
- **Daily reminders** already schedule each time's next future occurrence and cancel removed
  times; follow-ups come from the same generator, so removed or not-yet-eligible slots get none.
- **Malformed metadata never makes a slot eligible earlier.** A scheduled time whose stored
  entry is present but not a timestamp (or a `timeAddedAt` field that is not a map) is treated
  as "start unknown": it is eligible only from the medication's latest `scheduleChangedAt` (the
  real start cannot be later), and never at all if that is missing. It does NOT fall back to
  `createdAt`. Unknown entries are never written back; an edit of such a document is rejected
  by the rules (kept entries cannot be removed or changed), which fails safely. Keys that are
  not valid "HH:mm" times are ignored (they cannot match a scheduled time).
- **Firestore rules** (no deployment): `timeAddedAt` must be a map keyed only by scheduled
  times, empty at creation; unchanged times ⇒ unchanged map; changed times ⇒ existing entries
  cannot change, entries are added for exactly the new times, only removed times may lose theirs,
  and every new value must equal the new `scheduleChangedAt` (itself ±10 minutes of server time).

Remaining limitations:
- **Timestamp reuse (rules value check is per value, not per key).** The rules language cannot
  loop, `Map.removeKeys` is not available, and a 24-position per-time check exceeded the
  per-request evaluation limit (verified on the emulator). The rules therefore check, in one
  step, that every value in the new map that is not already an existing entry's value equals
  the new `scheduleChangedAt` (itself within ±10 minutes of server time). Exactly one case is
  not caught: a modified client (not this app) could give a NEWLY added time the same value as
  an EXISTING entry of the same medication, i.e. the moment of an earlier schedule edit. That
  value is still a real past edit moment of this medication and is never before its
  `createdAt`, so at most the new time's slots between that earlier edit and now would be
  treated as eligible (possible extra "missed" doses in the patient's own records). Kept entries
  cannot be changed, removed or backdated, and arbitrary or future values are rejected. Valid
  edits up to the maximum of 24 daily times are accepted (tested).
- **Unsaved removed slots:** removing a time drops an unsaved late dose of that time for today
  (it was never recorded, so nothing is lost, but that miss is not counted).
- **No full schedule history:** backfill still starts at the last schedule change (FIX-03), so
  days before an edit are not reconstructed even for unchanged times.
- The `scheduledTimes` rule check still allows up to 24 daily times (unchanged).

## FIX-07 environment and Android reminders

- Builds require an explicit Firebase target. Emulator builds carry the local fictional-data banner and refuse release mode. Cloud builds require explicit opt-in. The Phase 4 rules were exercised on a local emulator.
- Android's time detector logged an automatic telephony correction from 21:11:29 to 22:11:29 in Asia/Riyadh, crossing the 21:37 alarm for the 21:07 Fictamin A dose. A later notification dump contained that specific follow-up. The original observation missed the delivery window during the clock change. The dump did not establish its precise posting time.
- The app also had a cancellation race at the overdue boundary. An eligible overdue dose now keeps its pending follow-up through that transition. A pending follow-up is cancelled when the dose is confirmed, becomes missed, or leaves the eligible schedule. Opening the app with old data does not create a past alarm.
- Confirming a dose dismisses the original Android tray item through the notification manager. The repeating alarm stays registered for later days. Upcoming doses remain confirmable because the agreed dose policy gives no earliest confirmation time.
- A fresh process re-registers future one-time reminders even if the plugin lists them as pending. That persisted list can outlive the Android alarms after a force-stop. Android removes alarms at force-stop and the user must open the app again before it can restore reminders. Android can delay delivery, including with exact access disabled and when power management applies.
- Native reminder delivery depends on Android notification permission, an enabled reminder channel, and OS alarm scheduling. Without exact-alarm access the app uses inexact scheduling. Web reminders appear inside the app.

## Verification notes

- Firestore security-rule tests (49 after FIX-02, 52 after FIX-03, 53 after FIX-05, 54 after FIX-06, 58 after FIX-08) ran on a separate temporary emulator (port 8085,
  `demo-medfollow`) so the running development emulators and their data were not touched.
- Manual checks used fictional accounts and medications on the local emulators only.
- FIX-07 automated checks finished with 468 passing Flutter tests, zero analyzer issues, and 62 passing Firestore rule tests on port 8085.
- The Pixel 5 API 33 emulator showed the brown `LOCAL EMULATOR` banner. The
  project owner also verified the banner manually in Edge with the local web
  build. The evidence folder contains Android captures and earlier web captures.
- Android notification permission was granted and the medication channel had high importance.
  Exact-alarm access was explicitly enabled for the controlled delivery checks. The emulator
  returned to its original automatic time and alarm-permission settings afterward.

| Essential feature | Runtime evidence |
|---|---|
| 1. Authentication and role navigation | Android resumed the fictional patient session, signed in as the fictional doctor after patient sign-out, and showed the appropriate role navigation and local indicator. |
| 2. Medication management | Earlier Android edit evidence was preserved. The new deletion check removed the 22:43 daily alarm and its 23:13 follow-ups. |
| 3. Scheduled reminders | Earlier foreground/background screenshots were preserved. The new 22:42 tray reminder delivered. Force-stop removed all 15 registered MedFollow alarms. Reopening rebuilt 17 alarms at the controlled 08:59 test time. |
| 4. Dose confirmation and history | Confirming the 22:42 dose removed its tray item and follow-up while preserving the next day's daily reminder. Android History displayed backfilled fictional missed records, with no past alarms for those slots. |
| 5. Doctor Dashboard | Android patient consent created an active link. The doctor saw one linked patient, read-only Patient Details, and Week and Month History. Doctor-side revocation hid the details and emptied the dashboard. The 10 patient dose records remained. |
| 6. Missed-dose follow-up | A controlled 22:11 fictional dose posted an Android follow-up at 22:41 while Today changed to Overdue. |
| 7. Adherence statistics | Android patient Insights and the Doctor Dashboard agreed on 25% weekly adherence, with 2 of 8 evaluated doses confirmed. |
| 8. Refill reminders | Android posted the 09:00 refill reminder for Fictamin A at low stock. The test temporarily moved the emulator clock to just before the existing reminder time, then restored automatic time. |

See the [Phase 4 evidence index](phase4-evidence/README.md) for report figures,
supporting screenshots, and the limits of what each capture shows.
