// FIX-05: read-only doctor Patient Details (11/11b) and Doctor Patient
// History, live from DoctorDashboardProvider. Controlled per-patient
// streams, fixed clock: Fri 13 Nov 2026 12:00. Fictional data only.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/doctor_link.dart';
import 'package:medication_follow_up_app/models/dose_record.dart';
import 'package:medication_follow_up_app/models/medication.dart';
import 'package:medication_follow_up_app/screens/doctor_dashboard_screen.dart';
import 'package:medication_follow_up_app/screens/doctor_patient_history_screen.dart';
import 'package:medication_follow_up_app/screens/patient_details_screen.dart';
import 'package:medication_follow_up_app/services/doctor_records_repository.dart';
import 'package:medication_follow_up_app/services/dose_schedule.dart';
import 'package:medication_follow_up_app/state/doctor_dashboard_provider.dart';
import 'package:medication_follow_up_app/theme/app_theme.dart';
import 'package:provider/provider.dart';

final clock = DateTime(2026, 11, 13, 12);
const alex = 'alex';
const jordan = 'jordan';

Medication med(
  String id,
  String patientId,
  String name,
  List<String> times, {
  DateTime? created,
}) => Medication(
  id: id,
  patientId: patientId,
  name: name,
  doseAmount: 1,
  doseUnit: 'tablet',
  scheduledTimes: times,
  stockAmount: 30,
  refillThreshold: 7,
  unitsPerDose: 1,
  revision: 1,
  createdAt: created ?? DateTime(2026, 11, 1),
  scheduleChangedAt: created ?? DateTime(2026, 11, 1),
);

DoseRecord rec(Medication m, DateTime day, String time, DoseStatus status) {
  final parts = parseDoseTime(time)!;
  final at = DateTime(day.year, day.month, day.day, parts.hour, parts.minute);
  return DoseRecord(
    id: doseIdFor(m.id, day, time),
    medicationId: m.id,
    patientId: m.patientId,
    medicationName: m.name,
    scheduledTime: at,
    status: status,
    confirmedAt: status == DoseStatus.taken
        ? at.add(const Duration(minutes: 4))
        : null,
    doseAmount: 1,
    doseUnit: 'tablet',
  );
}

final alexVitamin = med('vit', alex, 'Fictional Vitamin D', ['08:00', '20:00']);
final alexB = med('medb', alex, 'Fictional Medicine B', ['09:00']);
final jordanVitamin = med('jvit', jordan, 'Fictional Jordan Tablet', ['08:00']);
final today = DateTime(2026, 11, 13);
final yesterday = DateTime(2026, 11, 12);

/// Alex this week: 2 taken, 1 missed (backfill-style), today's 09:00 is
/// overdue (3 h late) and 20:00 upcoming. 5 Nov is in Month only.
List<DoseRecord> alexRecords() => [
  rec(alexVitamin, today, '08:00', DoseStatus.taken),
  rec(alexVitamin, yesterday, '08:00', DoseStatus.taken),
  rec(alexVitamin, yesterday, '20:00', DoseStatus.missed),
  rec(alexVitamin, DateTime(2026, 11, 5), '08:00', DoseStatus.missed),
];

List<DoseRecord> jordanRecords() => [
  rec(jordanVitamin, today, '08:00', DoseStatus.taken),
];

DoctorLink link(String patientId, String name) => DoctorLink(
  id: '${patientId}_doctor',
  patientId: patientId,
  doctorId: 'doctor',
  patientName: name,
  linkCode: 'ABCDEFGH23',
  status: LinkStatus.active,
);

/// Links and per-patient streams released on command; re-listenable
/// (Retry re-subscribes).
class ControlledDoctorRecords implements DoctorRecordsRepository {
  var links = StreamController<List<DoctorLink>>.broadcast();
  final doses = <String, StreamController<List<DoseRecord>>>{};
  final medications = <String, StreamController<List<Medication>>>{};

  @override
  String? Function() get currentDoctorId =>
      () => 'doctor';

  @override
  Stream<List<DoctorLink>> watchActiveLinks() {
    links = StreamController<List<DoctorLink>>.broadcast();
    return links.stream;
  }

  @override
  Stream<List<DoseRecord>> watchPatientDoses(String patientId) =>
      (doses[patientId] = StreamController<List<DoseRecord>>.broadcast())
          .stream;

  @override
  Stream<List<Medication>> watchPatientMedications(String patientId) =>
      (medications[patientId] = StreamController<List<Medication>>.broadcast())
          .stream;
}

void main() {
  late ControlledDoctorRecords records;
  late DoctorDashboardProvider dashboard;

  Future<void> pumpApp(WidgetTester tester, {bool tall = true}) async {
    if (tall) {
      tester.view
        ..physicalSize = const Size(420, 1800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    records = ControlledDoctorRecords();
    dashboard = DoctorDashboardProvider(records, now: () => clock);
    addTearDown(dashboard.dispose);
    dashboard.updateSession('doctor');
    await tester.pumpWidget(
      ChangeNotifierProvider<DoctorDashboardProvider>.value(
        value: dashboard,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Consumer<DoctorDashboardProvider>(
            builder: (context, d, _) => DoctorDashboardScreen(
              patients: [
                for (final p in d.patients)
                  if (p.isReady) p.summary,
              ],
              linkedPatientCount: d.linkedPatientCount,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> loadBoth(WidgetTester tester) async {
    records.links.add([
      link(alex, 'Alex Fictional'),
      link(jordan, 'Jordan Fictional'),
    ]);
    await tester.pump();
    records.doses[alex]!.add(alexRecords());
    records.medications[alex]!.add([alexVitamin, alexB]);
    records.doses[jordan]!.add(jordanRecords());
    records.medications[jordan]!.add([jordanVitamin]);
    await tester.pumpAndSettle();
  }

  Future<void> openDetails(WidgetTester tester, String name) async {
    final card = find.ancestor(
      of: find.text(name),
      matching: find.byType(Card),
    );
    final button = find.descendant(
      of: card.first,
      matching: find.text('View patient'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// Like testWidgets, but ends the doctor session inside the test so the
  /// dashboard's one-minute refresh timer is cancelled before the check
  /// for pending timers.
  void doctorTest(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      await body(tester);
      dashboard.updateSession(null);
      await tester.pump();
    });
  }

  void expectNoPatientActions() {
    for (final text in [
      'Mark as Taken',
      'Add medication',
      'Save medication',
      'Delete medication',
      'Update quantity',
      'Update supply',
      'Refill tracking',
    ]) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  }

  doctorTest('dashboard opens the selected patient\'s live details', (
    tester,
  ) async {
    await pumpApp(tester);
    await loadBoth(tester);
    await openDetails(tester, 'Alex Fictional');

    expect(find.text('Patient Details'), findsOneWidget);
    expect(find.text('Alex Fictional • Read-only doctor view'), findsOneWidget);
    expect(find.text('Alex Fictional • this week'), findsOneWidget);
    // Same formula as Insights: 2 taken / (2 taken + 1 missed).
    expect(find.text('67%'), findsOneWidget);
    expect(find.text('2 of 3 evaluated doses confirmed'), findsOneWidget);
    expect(find.text('Jordan Fictional'), findsNothing);
    expectNoPatientActions();
  });

  doctorTest('schedule: one card per dose time with policy statuses', (
    tester,
  ) async {
    await pumpApp(tester);
    await loadBoth(tester);
    await openDetails(tester, 'Alex Fictional');

    expect(find.text('Medication schedule'), findsOneWidget);
    expect(find.text('Fictional Vitamin D'), findsNWidgets(2)); // 08:00, 20:00
    expect(find.text('Fictional Medicine B'), findsOneWidget);
    expect(find.text('1 tablet • 8:00 AM'), findsOneWidget);
    expect(find.text('1 tablet • 9:00 AM'), findsOneWidget);
    expect(find.text('1 tablet • 8:00 PM'), findsOneWidget);
    expect(find.text('Taken'), findsOneWidget);
    expect(find.text('Overdue'), findsOneWidget);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('1 missed confirmation · 1 overdue'), findsOneWidget);
  });

  doctorTest('another patient (11b) shows only their own records', (
    tester,
  ) async {
    await pumpApp(tester);
    await loadBoth(tester);
    await openDetails(tester, 'Jordan Fictional');

    expect(find.text('Jordan Fictional • this week'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Fictional Jordan Tablet'), findsOneWidget);
    expect(find.text('Fictional Vitamin D'), findsNothing);
    expect(find.text('Fictional Medicine B'), findsNothing);
    expect(find.text('No missed confirmations this week'), findsOneWidget);

    await tester.tap(find.text('Back to dashboard'));
    await tester.pumpAndSettle();
    await openDetails(tester, 'Alex Fictional');
    expect(find.text('Fictional Jordan Tablet'), findsNothing);
    expect(find.text('Alex Fictional • this week'), findsOneWidget);
  });

  doctorTest('history: Week/Month in place, same patient, backfilled and '
      'confirmation times', (tester) async {
    await pumpApp(tester);
    await loadBoth(tester);
    await openDetails(tester, 'Alex Fictional');
    await tester.tap(find.text('View dose history'));
    await tester.pumpAndSettle();

    expect(find.byType(DoctorPatientHistoryScreen), findsOneWidget);
    expect(find.text('Alex Fictional'), findsOneWidget);
    expect(find.text('Doctor view · read-only'), findsOneWidget);
    expect(find.text("Today's doses"), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    // Taken: both the scheduled and the confirmation time.
    expect(find.text('Scheduled: 8:00 AM'), findsNWidgets(2));
    expect(find.text('Confirmed: 8:04 AM · Taken'), findsNWidgets(2));
    expect(find.text('8:04 AM · Confirmed • Taken'), findsNothing);
    expect(find.text('8:00 PM · Not confirmed • Missed'), findsOneWidget);
    expect(find.text('9:00 AM · Not confirmed • Overdue'), findsOneWidget);
    expect(find.text('Upcoming'), findsNothing); // 20:00 is not history
    expect(find.textContaining('Nov 5'), findsNothing); // Month only

    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(find.text('5 scheduled doses recorded'), findsOneWidget);
    expect(find.text('Nov 5, 8:00 AM • Missed'), findsOneWidget);
    // Month keeps the date context on both lines.
    expect(find.text('Scheduled: Nov 13, 8:00 AM'), findsOneWidget);
    expect(find.text('Confirmed: Nov 13, 8:04 AM · Taken'), findsOneWidget);
    expect(find.text('Scheduled: Nov 12, 8:00 AM'), findsOneWidget);
    expect(find.text('Confirmed: Nov 12, 8:04 AM · Taken'), findsOneWidget);
    expect(find.text('Alex Fictional'), findsOneWidget); // same patient
    expect(find.byType(DoctorPatientHistoryScreen), findsOneWidget);
    expectNoPatientActions();

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Alex Fictional • this week'), findsOneWidget);
  });

  doctorTest('schedule card and dashboard chip open the right history', (
    tester,
  ) async {
    await pumpApp(tester);
    await loadBoth(tester);
    // Alex needs follow-up: the chip opens Alex's history.
    await tester.tap(find.text('1 missed · 1 overdue'));
    await tester.pumpAndSettle();
    expect(find.text('Alex Fictional'), findsOneWidget);
    expect(find.text('Fictional Jordan Tablet'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await openDetails(tester, 'Jordan Fictional');
    await tester.tap(find.text('Fictional Jordan Tablet'));
    await tester.pumpAndSettle();
    expect(find.byType(DoctorPatientHistoryScreen), findsOneWidget);
    expect(find.text('Jordan Fictional'), findsOneWidget);
    expect(find.text('Fictional Vitamin D'), findsNothing);
  });

  doctorTest('live: patient confirmation and medication change update the '
      'doctor\'s screens', (tester) async {
    await pumpApp(tester);
    await loadBoth(tester);
    await openDetails(tester, 'Alex Fictional');
    expect(find.text('Overdue'), findsOneWidget);

    // The patient confirms the 09:00 dose.
    records.doses[alex]!.add([
      ...alexRecords(),
      rec(alexB, today, '09:00', DoseStatus.taken),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Overdue'), findsNothing);
    expect(find.text('Taken'), findsNWidgets(2));
    expect(find.text('75%'), findsOneWidget); // 3 of 4
    expect(find.text('1 missed confirmation · 0 overdue'), findsOneWidget);

    // The patient adds a medication.
    records.medications[alex]!.add([
      alexVitamin,
      alexB,
      med('newmed', alex, 'Fictional New Drops', ['18:00']),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Fictional New Drops'), findsOneWidget);
    expect(find.text('1 tablet • 6:00 PM'), findsOneWidget);
  });

  doctorTest('revoked while viewing history: no stale records, also after '
      'going back to details', (tester) async {
    await pumpApp(tester);
    await loadBoth(tester);
    await openDetails(tester, 'Alex Fictional');
    await tester.tap(find.text('View dose history'));
    await tester.pumpAndSettle();
    expect(find.text('8:00 PM · Not confirmed • Missed'), findsOneWidget);

    records.links.add([link(jordan, 'Jordan Fictional')]); // Alex revoked
    await tester.pumpAndSettle();
    expect(
      find.text('Patient records are no longer shared with you.'),
      findsOneWidget,
    );
    expect(find.text('Fictional Vitamin D'), findsNothing);
    expect(find.textContaining('Missed'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.text('Patient records are no longer shared with you.'),
      findsOneWidget,
    );
    expect(find.text('Alex Fictional • this week'), findsNothing);
    expect(find.text('67%'), findsNothing);

    await tester.tap(find.text('Back to dashboard'));
    await tester.pumpAndSettle();
    expect(find.byType(DoctorDashboardScreen), findsOneWidget);
    expect(find.text('Alex Fictional'), findsNothing);
    expect(find.text('Jordan Fictional'), findsOneWidget);
  });

  doctorTest('loading never shows zeros or false empty states; errors '
      'show Retry, which recovers', (tester) async {
    await pumpApp(tester);
    records.links.add([link(alex, 'Alex Fictional')]);
    await tester.pump();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const PatientDetailsScreen(
            patientId: alex,
            patientName: 'Alex Fictional',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.bySemanticsLabel('Loading patient records'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.text('No active medications.'), findsNothing);
    expect(find.textContaining('No missed confirmations'), findsNothing);

    records.medications[alex]!.add([alexVitamin, alexB]);
    records.doses[alex]!.addError(StateError('connection failed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Retry'), findsOneWidget);
    expect(
      find.text('Patient records are no longer shared with you.'),
      findsNothing,
    ); // an error is not a revocation
    expect(find.textContaining('%'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    records.links.add([link(alex, 'Alex Fictional')]);
    await tester.pump();
    records.doses[alex]!.add(alexRecords());
    records.medications[alex]!.add([alexVitamin, alexB]);
    await tester.pumpAndSettle();
    expect(find.text('Alex Fictional • this week'), findsOneWidget);
    expect(find.text('67%'), findsOneWidget);
  });

  doctorTest('empty states: no active medications vs no doses today', (
    tester,
  ) async {
    await pumpApp(tester);
    records.links.add([
      link(alex, 'Alex Fictional'),
      link(jordan, 'Jordan Fictional'),
    ]);
    await tester.pump();
    records.doses[alex]!.add(const []);
    records.medications[alex]!.add(const []);
    // Jordan's only medication was created at 11:00 today: its 08:00 slot
    // is excluded (FIX-02), so nothing is scheduled today.
    records.doses[jordan]!.add(const []);
    records.medications[jordan]!.add([
      med('late', jordan, 'Fictional Late Tablet', [
        '08:00',
      ], created: DateTime(2026, 11, 13, 11)),
    ]);
    await tester.pumpAndSettle();

    await openDetails(tester, 'Alex Fictional');
    expect(find.text('No active medications.'), findsOneWidget);
    expect(find.text('No evaluated doses this week yet'), findsOneWidget);
    expect(find.text('No missed confirmations this week'), findsNothing);
    await tester.tap(find.text('View dose history'));
    await tester.pumpAndSettle();
    expect(find.text('No dose records in this period'), findsOneWidget);
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(find.text('No dose records in this period'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to dashboard'));
    await tester.pumpAndSettle();

    await openDetails(tester, 'Jordan Fictional');
    expect(find.text('No doses scheduled today.'), findsOneWidget);
    expect(find.text('No active medications.'), findsNothing);
  });

  doctorTest('unlinked patient: no records, access unavailable', (
    tester,
  ) async {
    await pumpApp(tester);
    records.links.add([link(jordan, 'Jordan Fictional')]);
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const PatientDetailsScreen(
            patientId: 'stranger',
            patientName: 'Unlinked Fictional',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Patient records are no longer shared with you.'),
      findsOneWidget,
    );
    expect(records.doses.containsKey('stranger'), isFalse); // never read
  });

  for (final size in const [Size(390, 844), Size(320, 568)]) {
    doctorTest(
      'details and history fit ${size.width.toInt()}x${size.height.toInt()} '
      'with large text',
      (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpApp(tester, tall: false);
        await loadBoth(tester);
        unawaited(
          tester
              .state<NavigatorState>(find.byType(Navigator))
              .push(
                MaterialPageRoute<void>(
                  builder: (_) => const PatientDetailsScreen(
                    patientId: alex,
                    patientName: 'Alex Fictional',
                  ),
                ),
              ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text('View dose history'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('View dose history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Month'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
