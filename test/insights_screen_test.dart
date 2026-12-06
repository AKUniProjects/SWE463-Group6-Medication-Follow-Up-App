// FIX-01: 08 Adherence Statistics ("Your insights") with a real
// DoseProvider, the in-memory store and a fixed clock (13 Nov 2026, 12:00).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/adherence_stats.dart';
import 'package:medication_follow_up_app/models/doctor_link.dart';
import 'package:medication_follow_up_app/models/dose_record.dart';
import 'package:medication_follow_up_app/models/medication.dart';
import 'package:medication_follow_up_app/screens/insights_screen.dart';
import 'package:medication_follow_up_app/services/adherence_calculator.dart';
import 'package:medication_follow_up_app/services/doctor_records_repository.dart';
import 'package:medication_follow_up_app/services/dose_repository.dart';
import 'package:medication_follow_up_app/state/doctor_dashboard_provider.dart';
import 'package:medication_follow_up_app/state/dose_provider.dart';
import 'package:medication_follow_up_app/widgets/adherence_widgets.dart';
import 'package:provider/provider.dart';

import 'support/memory_dose_store.dart';

final clock = DateTime(2026, 11, 13, 12);

DoseRecord saved(String id, DateTime scheduled, DoseStatus status) =>
    DoseRecord(
      id: id,
      medicationId: 'm1',
      patientId: 'patient-1',
      medicationName: 'Vitamin D',
      scheduledTime: scheduled,
      status: status,
      confirmedAt: status == DoseStatus.taken
          ? scheduled.add(const Duration(minutes: 4))
          : null,
    );

/// Week (7–13 Nov): 2 taken, 1 missed, 1 overdue.
/// Month adds 1 taken (1 Nov) and 1 missed (20 Oct): 3 taken, 2 missed.
/// 10 Oct is outside both periods and must never be counted.
List<DoseRecord> sampleRecords() => [
  saved('m1_20261113_0800', DateTime(2026, 11, 13, 8), DoseStatus.taken),
  saved('m1_20261112_0800', DateTime(2026, 11, 12, 8), DoseStatus.taken),
  saved('m1_20261112_2000', DateTime(2026, 11, 12, 20), DoseStatus.missed),
  // Overdue only lasts until missedAfter (4 h), so it is today at 11:00.
  saved('m1_20261113_1100', DateTime(2026, 11, 13, 11), DoseStatus.overdue),
  saved('m1_20261101_0800', DateTime(2026, 11, 1, 8), DoseStatus.taken),
  saved('m1_20261020_0800', DateTime(2026, 10, 20, 8), DoseStatus.missed),
  saved('m1_20261010_0800', DateTime(2026, 10, 10, 8), DoseStatus.taken),
];

const morning = Medication(
  id: 'm1',
  patientId: 'patient-1',
  name: 'Vitamin D',
  doseAmount: 1,
  doseUnit: 'tablet',
  scheduledTimes: ['08:00', '20:00'],
  stockAmount: 30,
  refillThreshold: 7,
);

/// Doctor read model fed with the same records (agreement test).
class _DoctorRecords implements DoctorRecordsRepository {
  final links = StreamController<List<DoctorLink>>.broadcast();
  final doses = StreamController<List<DoseRecord>>.broadcast();
  final medications = StreamController<List<Medication>>.broadcast();
  @override
  String? Function() get currentDoctorId =>
      () => 'doctor';
  @override
  Stream<List<DoctorLink>> watchActiveLinks() => links.stream;
  @override
  Stream<List<DoseRecord>> watchPatientDoses(String patientId) => doses.stream;
  @override
  Stream<List<Medication>> watchPatientMedications(String patientId) =>
      medications.stream;
}

/// Holds the first snapshot until [release] (loading state).
class _SlowDoseStore extends MemoryDoseStore {
  final _gate = Completer<void>();
  void release() => _gate.complete();
  @override
  Stream<List<DoseRecord>> watchPatient(String patientId) async* {
    await _gate.future;
    yield* super.watchPatient(patientId);
  }
}

void main() {
  late MemoryDoseStore store;
  late DoseProvider provider;
  late int backTaps;

  Future<void> pumpInsights(
    WidgetTester tester, {
    List<Medication> medications = const [],
    bool settle = true,
    bool tall = true,
  }) async {
    // Tall phone-width window so every card is built (ListView is lazy);
    // the overflow tests set their own sizes first.
    if (tall) {
      tester.view
        ..physicalSize = const Size(420, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    provider = DoseProvider(
      StoredDoseRepository(store, currentPatientId: () => 'patient-1'),
      now: () => clock,
      tickInterval: null,
    );
    addTearDown(provider.dispose);
    provider.updateSession(
      patientId: 'patient-1',
      medicationsLoaded: true,
      medications: medications,
    );
    backTaps = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<DoseProvider>.value(
        value: provider,
        child: MaterialApp(
          home: InsightsScreen(onBackToToday: () => backTaps++),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  /// Fresh store inside the fake-time zone (see dose_history_screen_test).
  void insightsTest(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      store = MemoryDoseStore();
      final semantics = tester.ensureSemantics();
      await body(tester);
      semantics.dispose();
    });
  }

  Finder countCard(int count, String label) =>
      find.bySemanticsLabel('$count $label');

  /// Icon inside the adherence card (the Weekly segment has its own check).
  Finder cardIcon(IconData icon) => find.descendant(
    of: find.byType(AdherenceProgressCard),
    matching: find.byIcon(icon),
  );

  insightsTest('header, weekly statistics and disclaimer', (tester) async {
    sampleRecords().forEach(store.seed);
    await pumpInsights(tester);

    expect(find.text('Your insights'), findsOneWidget);
    expect(find.text('Every confirmed dose counts'), findsOneWidget);
    expect(find.text('Weekly adherence'), findsOneWidget);
    // 2 taken / (2 taken + 1 missed); overdue is not in the denominator.
    expect(find.text('67%'), findsOneWidget);
    expect(find.text('2 of 3 evaluated doses confirmed'), findsOneWidget);
    expect(countCard(2, 'Confirmed'), findsOneWidget);
    expect(countCard(1, 'Missed'), findsOneWidget);
    expect(countCard(1, 'Overdue'), findsOneWidget);
    expect(
      find.text(
        'Adherence describes recorded confirmations, '
        'not a medical diagnosis.',
      ),
      findsOneWidget,
    );
  });

  insightsTest('Monthly switches every statistic in place', (tester) async {
    sampleRecords().forEach(store.seed);
    await pumpInsights(tester);

    await tester.tap(find.text('Monthly'));
    await tester.pumpAndSettle();

    expect(find.text('Monthly adherence'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget); // 3 / (3 + 2)
    expect(find.text('3 of 5 evaluated doses confirmed'), findsOneWidget);
    expect(countCard(3, 'Confirmed'), findsOneWidget);
    expect(countCard(2, 'Missed'), findsOneWidget);
    expect(countCard(1, 'Overdue'), findsOneWidget);
    final chart = tester.widget<AdherenceTrendChart>(
      find.byType(AdherenceTrendChart),
    );
    expect(chart.period, AdherencePeriod.month);
    expect(chart.days, hasLength(30));
    // Same screen, no pushed route.
    expect(find.byType(InsightsScreen), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);

    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    expect(find.text('67%'), findsOneWidget);
  });

  insightsTest('confirmation trend uses real daily records', (tester) async {
    sampleRecords().forEach(store.seed);
    await pumpInsights(tester);

    final chart = tester.widget<AdherenceTrendChart>(
      find.byType(AdherenceTrendChart),
    );
    expect(chart.period, AdherencePeriod.week);
    expect(chart.days, hasLength(7));
    expect(chart.days.first.date, DateTime(2026, 11, 7));
    expect(chart.days.last.date, DateTime(2026, 11, 13));
    // Accessible bar labels describe each day.
    expect(find.byTooltip('12/11/2026: 1 of 2 confirmed'), findsOne);
    expect(find.byTooltip('13/11/2026: 1 of 1 confirmed'), findsOne);
    expect(find.byTooltip('10/11/2026: no evaluated doses'), findsOneWidget);
  });

  insightsTest('no records: empty state without a percentage', (tester) async {
    await pumpInsights(tester);

    expect(find.text('Insights are coming'), findsOneWidget);
    expect(
      find.text('Your weekly and monthly trends appear as doses are recorded.'),
      findsOneWidget,
    );
    expect(find.byType(AdherenceProgressCard), findsNothing);
    expect(find.textContaining('%'), findsNothing);

    await tester.tap(find.text('Back to Today'));
    expect(backTaps, 1);
  });

  insightsTest('records outside the week: weekly empty, monthly shows data', (
    tester,
  ) async {
    store.seed(
      saved('m1_20261101_0800', DateTime(2026, 11, 1, 8), DoseStatus.taken),
    );
    await pumpInsights(tester);
    expect(find.text('Insights are coming'), findsOneWidget);

    await tester.tap(find.text('Monthly'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('doctor card default keeps the check mark at 0%', (tester) async {
    const stats = AdherenceStats(
      periodLabel: 'Last 7 days',
      scheduledDoses: 2,
      takenDoses: 0,
      missedDoses: 2,
      evaluatedDoses: 2,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AdherenceProgressCard(title: 'Weekly', stats: stats),
        ),
      ),
    );
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('0 of 2 evaluated doses confirmed'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  insightsTest('only upcoming doses: zero denominator shows no percentage', (
    tester,
  ) async {
    // Only a 20:00 dose today: at 12:00 it is upcoming, so there is a
    // record but nothing confirmed or missed (zero denominator).
    const later = Medication(
      id: 'm2',
      patientId: 'patient-1',
      name: 'Evening tablet',
      doseAmount: 1,
      doseUnit: 'tablet',
      scheduledTimes: ['20:00'],
      stockAmount: 30,
      refillThreshold: 7,
    );
    await pumpInsights(tester, medications: [later]);

    expect(find.byType(AdherenceProgressCard), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('Waiting for confirmed or missed doses'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(countCard(0, 'Confirmed'), findsOneWidget);
  });

  insightsTest('loading shows feedback and no statistics', (tester) async {
    final slow = _SlowDoseStore();
    store = slow;
    sampleRecords().forEach(store.seed);
    await pumpInsights(tester, settle: false);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(AdherenceProgressCard), findsNothing);
    slow.release();
    await tester.pumpAndSettle();
    expect(find.byType(AdherenceProgressCard), findsOneWidget);
  });

  insightsTest('load error shows Retry, no statistics; Retry recovers', (
    tester,
  ) async {
    store.failReads = true;
    await pumpInsights(tester);

    expect(find.text('Insights could not load'), findsOneWidget);
    expect(find.byType(AdherenceProgressCard), findsNothing);
    expect(find.text('Insights are coming'), findsNothing);
    expect(find.textContaining('%'), findsNothing);

    store.failReads = false;
    sampleRecords().forEach(store.seed);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Insights could not load'), findsNothing);
    expect(find.text('67%'), findsOneWidget);
  });

  insightsTest('confirming a dose updates Insights without restarting', (
    tester,
  ) async {
    // At 12:00 the 08:00 dose is missed; the 20:00 dose is upcoming.
    await pumpInsights(tester, medications: [morning]);
    expect(find.text('0%'), findsOneWidget);
    expect(countCard(0, 'Confirmed'), findsOneWidget);
    // 0%: neutral progress icon, not a check mark.
    expect(cardIcon(Icons.schedule), findsOneWidget);
    expect(cardIcon(Icons.check), findsNothing);

    final saving = provider.confirm(provider.todayDoses.last);
    await tester.pumpAndSettle();
    expect(await saving, isNotNull);

    expect(find.text('50%'), findsOneWidget);
    expect(cardIcon(Icons.check), findsOneWidget);
    expect(cardIcon(Icons.schedule), findsNothing);
    expect(countCard(1, 'Confirmed'), findsOneWidget);
    expect(countCard(1, 'Missed'), findsOneWidget);
  });

  insightsTest('a duplicate saved copy of a dose is counted once', (
    tester,
  ) async {
    sampleRecords().forEach(store.seed);
    await pumpInsights(tester, medications: [morning]);
    // Today's 08:00 dose is both saved (taken) and generated from the
    // medication: still exactly 2 confirmed this week.
    expect(countCard(2, 'Confirmed'), findsOneWidget);
  });

  for (final size in const [Size(390, 844), Size(320, 568)]) {
    insightsTest('no overflow at ${size.width.toInt()}x${size.height.toInt()}'
        ' with large text', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      sampleRecords().forEach(store.seed);
      await pumpInsights(tester, tall: false);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Monthly'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.textContaining('not a medical diagnosis'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test(
    'patient Insights and doctor dashboard agree on the same records',
    () async {
      final records = sampleRecords();
      final store = MemoryDoseStore();
      records.forEach(store.seed);
      final patient = DoseProvider(
        StoredDoseRepository(store, currentPatientId: () => 'patient-1'),
        now: () => clock,
        tickInterval: null,
      );
      final doctorRecords = _DoctorRecords();
      final doctor = DoctorDashboardProvider(doctorRecords, now: () => clock);
      addTearDown(() {
        patient.dispose();
        doctor.dispose();
      });

      patient.updateSession(
        patientId: 'patient-1',
        medicationsLoaded: true,
        medications: [morning],
      );
      doctor.updateSession('doctor');
      await pumpEventQueue();
      doctorRecords.links.add(const [
        DoctorLink(
          id: 'patient-1_doctor',
          patientId: 'patient-1',
          doctorId: 'doctor',
          patientName: 'Fictional patient',
          linkCode: 'ABCDEFGH23',
          status: LinkStatus.active,
        ),
      ]);
      await pumpEventQueue();
      doctorRecords.doses.add(records);
      doctorRecords.medications.add([morning]);
      await pumpEventQueue();

      final data = doctor.patients.single;
      for (final period in AdherencePeriod.values) {
        final mine = AdherenceCalculator(policy: patient.policy).calculate(
          patientId: 'patient-1',
          records: patient.insightRecords,
          period: period,
          now: clock,
        );
        final theirs = period == AdherencePeriod.week
            ? data.weeklyStats
            : data.monthlyStats;
        expect(mine.takenDoses, theirs.takenDoses, reason: '$period taken');
        expect(mine.missedDoses, theirs.missedDoses, reason: '$period missed');
        expect(mine.overdueDoses, theirs.overdueDoses, reason: '$period');
        expect(mine.adherenceDenominator, theirs.adherenceDenominator);
        expect(mine.percentageRounded, theirs.percentageRounded);
      }
    },
  );
}
