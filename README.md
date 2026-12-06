# MedFollow — Medication Follow-up App

**SWE463 · Mobile Application Development | Group 06 | Phase 4 — Final Integrated Application**

MedFollow is a Flutter application for patients managing daily medications and doctors monitoring patients who have agreed to share their records. Patients can manage medication schedules, confirm doses, review history and stock levels, and receive reminders. Doctors can link to patients through consent-based codes and view adherence summaries. **The prototype uses fictional medical data only.**

**Repository:** https://github.com/AKUniProjects/SWE463-Group6-Medication-Follow-Up-App

## Team and responsibilities

| Person | Team member | Student ID | Phase 3 contribution |
|---|---|---|---|
| 1 | Hashim Alramadhan | 202021320 | Medication reminders, dose confirmation/history, and missed-dose follow-up |
| 2 | Khaled Mathbaq | 202283100 | Medication management, refill tracking, and feature integration |
| 3 | Ali Kamal Aloryd | 202322750 | Authentication, doctor linking, Firebase security, and role navigation |
| 4 | Abdulaziz Alwarthan | 202160310 | Doctor dashboard, linked-patient records, and adherence calculations |

Contribution evidence for each member, including the later Phase 4 work, is recorded in [Contribution record](docs/CONTRIBUTIONS.md).

## Implemented features

| Essential feature | Status | Working prototype scope |
|---|---|---|
| 1. Accounts and Doctor Linking | **IMPLEMENTED** | Patient/Doctor sign-up and sign-in, secure linking codes, doctor preview, patient consent, and link management |
| 2. Medication Management | **IMPLEMENTED** | Firestore-backed add, edit, soft-delete, and daily medication schedules |
| 3. Medication Reminders | **IMPLEMENTED** | Scheduled Android notifications, notification permissions, and in-app reminders |
| 4. Dose Confirmation and History | **IMPLEMENTED** | Mark as Taken, saved dose records, and Week/Month history |
| 5. Doctor Dashboard | **IMPLEMENTED** | Linked-patient list, weekly adherence summaries, and follow-up indicators |
| 6. Missed-Dose Follow-up | **IMPLEMENTED** | Overdue/missed status handling, reminder notifications, and follow-up screen |
| 7. Adherence Statistics | **IMPLEMENTED** | Seven- and 30-day adherence for patients (Insights tab) and doctors |
| 8. Medication Refill Reminder | **IMPLEMENTED** | Stock tracking, low-stock warnings, supply updates, and Android refill reminders |

Optional enhancements from the Phase 2 plan (A: doctor follow-up notes; B: appointment reminders) were **not implemented**; they were deferred to protect the eight essential features.

## Application screenshots

Original Pixel 5 API 33 captures with fictional local-emulator records. These are the existing Phase 4 evidence captures; captions and additional states are in the [evidence index](docs/phase4-evidence/README.md).

<table>
<tr>
<td><strong>Patient Insights</strong><br><img src="docs/phase4-evidence/fix07_android_patient_insights.png" width="230" alt="Weekly patient Insights"></td>
<td><strong>Doctor dashboard</strong><br><img src="docs/phase4-evidence/fix07_android_doctor_dashboard.png" width="230" alt="Linked patient dashboard"></td>
<td><strong>Read-only patient details</strong><br><img src="docs/phase4-evidence/fix07_android_doctor_patient_details.png" width="230" alt="Patient details and medication schedule"></td>
</tr>
<tr>
<td><strong>Dose confirmed</strong><br><img src="docs/phase4-evidence/fix07_android_dose_confirmed.png" width="230" alt="Dose confirmation success"></td>
<td><strong>Follow-up reminder</strong><br><img src="docs/phase4-evidence/fix07_android_followup_delivered.png" width="230" alt="Android follow-up notification"></td>
<td><strong>Refill reminder</strong><br><img src="docs/phase4-evidence/fix07_android_refill_delivered.png" width="230" alt="Android low-stock reminder"></td>
</tr>
</table>

## Technology and project structure

- **UI:** Flutter, Dart, and Material 3.
- **State management:** Provider / ChangeNotifier for authentication, doctor links, medications, doses, and the doctor dashboard.
- **Data:** Firebase Authentication and Cloud Firestore, accessed through repositories and tested using local Firebase emulators.
- **Notifications:** Android local notifications with timezone-aware scheduling.
- **Security:** Firestore rules restrict patient data to its owner and doctors with an active, consented link.

The main application code is organized in `lib/screens/` (pages), `lib/widgets/` (reusable UI), `lib/models/` (data), `lib/state/` (providers), and `lib/services/` (repositories and business logic). Automated Flutter tests are in `test/`; Firestore authorization tests are in `firestore_rules_test/`.

## Setup and run

**Prerequisites:** Flutter with Dart **3.13+** (team-used Flutter 3.47.9), Android Studio/emulator or Chrome, Node.js (team-used Node 24), Java JDK 21+, and Git. The team used Firebase CLI **15.35.0**. A Firebase Console account or cloud database is **not required** for local testing.

Clone the repository and install dependencies:

```powershell
git clone https://github.com/AKUniProjects/SWE463-Group6-Medication-Follow-Up-App.git
cd SWE463-Group6-Medication-Follow-Up-App
flutter pub get
```

**Terminal 1 — Start Firebase Authentication and Firestore emulators:**

```powershell
npx -y firebase-tools@15.35.0 emulators:start --only auth,firestore
```

Keep this terminal running. The Authentication emulator uses **9099**, Firestore **8080**, and the Emulator UI is at http://127.0.0.1:4000. The configured project ID is `swe463-group06-medication-app`.

**Terminal 2 — Run the app in Chrome:**

```powershell
flutter run -d chrome --dart-define=USE_FIREBASE_EMULATORS=true
```

**Or run on an Android emulator:**

```powershell
flutter devices
flutter run -d emulator-5554 --dart-define=USE_FIREBASE_EMULATORS=true
```

Replace `emulator-5554` with the device ID reported by `flutter devices`. Android emulators connect to the host at `10.0.2.2`; Chrome uses `localhost`. Always include `USE_FIREBASE_EMULATORS=true` when testing fictional accounts. Emulator data is temporary unless explicitly exported.

### Firebase environments (Phase 4)

Every build must name its Firebase backend explicitly. A build with **no** selection, **both** selections, or an unknown value does not start: it shows a "This build has no Firebase environment" screen and never contacts Firebase. This prevents a demo build from reaching the cloud project by accident.

| Environment | Build flag | Allowed build modes | On-screen indicator |
|---|---|---|---|
| Local emulators (**final demonstration**) | `--dart-define=USE_FIREBASE_EMULATORS=true` | Android debug for local HTTP, web debug/profile | Brown strip: "LOCAL EMULATOR · fictional test data only" |
| Cloud project `swe463-group06-medication-app` | `--dart-define=FIREBASE_TARGET=cloud` | debug, profile, release | Blue strip "CLOUD FIREBASE · development build" (none in release) |

The Phase 4 Firestore rules have **not** been deployed to the cloud project. The cloud environment is documented only for completeness; it would need the rules deployed and the Email/Password sign-in provider enabled first.

### Android demonstration build (emulator-connected)

The demonstration APK is a **debug** build, because only debug builds may use plain HTTP to the emulators at `10.0.2.2` and release builds refuse emulator mode:

```powershell
flutter build apk --debug --dart-define=USE_FIREBASE_EMULATORS=true
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

Start the Firebase emulators on the host first. The app appears as **MedFollow** and shows the brown emulator strip at the bottom. On Android 13+ allow notifications when asked (or later from the app's Notification settings).

### Cloud-connected release APK (not used for the demonstration)

```powershell
flutter build apk --release --dart-define=FIREBASE_TARGET=cloud
```

This APK talks only to the cloud project and cannot use the emulators. It keeps the coursework application ID `com.example.medication_follow_up_app` and is signed with the debug key, so it is **not** suitable for store distribution.

## Demonstration flow

1. On **Create an account**, register a fictional **Doctor**, open **Linking code**, and generate a code.
2. In another browser session, register a fictional **Patient**. Open **Link with Doctor**, preview the doctor, accept the consent checkbox, and confirm the link.
3. As the patient, open **Medications**, add a medication and schedule, and confirm a dose from **Today**. Check the **History** tab and updated stock/refill indicators.
4. Return to the doctor session. On the **Dashboard**, verify the linked patient and their adherence summary; open **Patient Details**.

5. Open patient **Insights**, switch Weekly/Monthly, and compare the weekly result with the doctor summary. Open the doctor's Week/Month history and use Back to return.
6. Demonstrate the Android medication, follow-up and refill reminders; then show notification permission denial/restoration and in-app fallback.
7. Show one invalid form input, an offline/save-error state, and a supply update. Revoke the doctor link and verify patient records disappear from the doctor routes.

The [manual test results](docs/PHASE4_MANUAL_TESTS.md) summarize the recorded Android observations and link to the automated test results.

Do not enter real patient information or use production credentials.

## Testing and evidence

```powershell
flutter analyze
flutter test
```

Run the Firestore security-rule tests on an isolated emulator. The tests erase data in their target project. From the repository root, use port 8085 to leave the development emulator on port 8080 available.

```powershell
$config = Join-Path (Get-Location) ".rules-test-$([guid]::NewGuid().ToString('N')).json"
$previousHost = $env:FIRESTORE_EMULATOR_HOST
@{
  firestore = @{ rules = 'firestore.rules' }
  emulators = @{
    firestore = @{ host = '127.0.0.1'; port = 8085 }
    ui = @{ enabled = $false }
    hub = @{ port = 4445 }
    logging = @{ port = 4545 }
  }
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $config
try {
  $env:FIRESTORE_EMULATOR_HOST = '127.0.0.1:8085'
  npx -y firebase-tools@15.35.0 --config $config emulators:exec --only firestore --project demo-medfollow "node --test --test-concurrency=1 firestore_rules_test/*.test.mjs"
} finally {
  $env:FIRESTORE_EMULATOR_HOST = $previousHost
  Remove-Item -LiteralPath $config
}
```

The Phase 3 integration logs report **330 passing Flutter tests**, **47 passing Firestore-rule tests**, and **no analyzer issues**. The team's Phase 4 verification notes record **468 passing Flutter tests**, **62 passing Firestore-rule tests**, and **no analyzer issues**. These later counts are recorded in the Phase 4 notes; the saved Phase 3 logs retain their original 330/47 counts. [Phase 3 integration logs](docs/integration-evidence/) · [Phase 4 evidence](docs/phase4-evidence/) · [Phase 4 runtime results](docs/PHASE4_LIMITATIONS.md)

### Current verification evidence

On 6 December 2026, the source passed analysis with no issues, **468 Flutter tests**, and **62 Firestore-rule tests**. Dart formatting was then applied, the formatting check passed for **117 files**, and analysis plus all **468 Flutter tests** passed again. The rule tests used an isolated local emulator and disposable namespace. [Saved results and environment](docs/phase4-evidence/final-verification/README.md). Historical Phase 3 logs remain unchanged.

## Phase 4 changes

| Fix | Change |
|---|---|
| FIX-01 | Patient **Insights** tab (7/30-day adherence) connected to navigation |
| FIX-02 | Dose slots before a medication was created are never generated or evaluated |
| FIX-03 | Missed doses are backfilled for past days the app was closed (30-day window) |
| FIX-04 | Screens wait for synchronized medication and dose data before rendering |
| FIX-05 | Doctor **Patient Details** and read-only dose **History** |
| FIX-06 | Doctors can revoke a patient link; access ends immediately |
| FIX-07 | Explicit Firebase environment selection and on-screen indicator, Android release networking, clearer sign-in errors, stricter dose-record rules, and Android reminder fixes |
| FIX-08 | Times added by an edit only count from the moment they were added |

Detailed decisions and remaining limitations are recorded in the Phase 4 limitations document (`docs/PHASE4_LIMITATIONS.md`).

## Known limitations

- Native notifications are available on **Android**. The web build shows in-app reminders. Android can delay inexact alarms when exact-alarm access is unavailable. After a force-stop, the user must reopen the app for reminders to be restored.
- Any of today's doses can be marked as taken before its scheduled time (no early-confirmation window in the agreed dose policy).
- The Firestore rules were tested **locally** only and have not been deployed to the cloud project. Doctors are self-registered for this coursework prototype, not professionally verified.
- A patient can still write inaccurate records about their **own** doses (for example a false "missed"); the rules ensure records match their ID's day and time and are never earlier than the medication, but cannot verify what actually happened.

Additional operating boundaries: follow-up alarms are pre-scheduled for today and tomorrow; stock-deduction retry state is held in memory if confirmation succeeds before a transient stock-update failure. If that session ends before recovery, a supply correction may be needed. See the [operating limitations](docs/PHASE4_LIMITATIONS.md).

## Main packages

| Package(s) | Purpose | License |
|---|---|---|
| `firebase_core`, `firebase_auth`, `cloud_firestore` | Firebase initialization, login, and database persistence | BSD-3-Clause |
| `provider` | Shared application state | MIT |
| `flutter_local_notifications` | Android medication and refill notifications | BSD-3-Clause |
| `timezone` | Timezone-aware notification scheduling | BSD-2-Clause |
| `flutter_timezone` | Device timezone detection | Apache-2.0 |
| `flutter_test`, `flutter_lints` | Widget/unit testing and static analysis | Flutter/Dart SDK and package licenses |

Package license files remain the authoritative source for exact license terms.

## Design and supporting documentation

- [Phase 2 Figma design](https://www.figma.com/design/hSyXUqyLPNyfsx5bOzb5tr/SWE463---Group-06---Medication-Follow-up-App--Phase-2-UI-Design?node-id=3-2)
- [Phase 3 integration and test evidence](docs/PHASE3_INTEGRATION.md)
- [Doses and reminders handoff](docs/PERSON1_HANDOFF.md) · [Medication and refills handoff](docs/PERSON2_HANDOFF.md)
- [Phase 3 report screenshots](docs/phase3-screenshots/)
- [Phase 4 screenshots and provenance](docs/phase4-evidence/README.md)
- [Contribution evidence](docs/CONTRIBUTIONS.md)
- [Manual test results](docs/PHASE4_MANUAL_TESTS.md)

## AI-use disclosure

The team used AI-assisted tools during Phases 3 and 4 to **generate portions of application code and tests**, inspect errors, help fix widget overflows, review code, and assist with the report and README preparation. Team members reviewed and tested the resulting work and remain responsible for understanding and explaining the submitted implementation. AI-assisted work is disclosed here in accordance with the course requirements.
