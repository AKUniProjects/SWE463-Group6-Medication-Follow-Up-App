// FIX-04: Today, History and Insights never show half-loaded data. The
// medication list and the saved dose records are released on command by
// controlled streams (no timers or delays). Fixed clock: 13 Nov 2026 15:00.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/dose_record.dart';
import 'package:medication_follow_up_app/models/medication.dart';
import 'package:medication_follow_up_app/state/medication_provider.dart';
import 'package:medication_follow_up_app/screens/auth_screen.dart';
import 'package:medication_follow_up_app/screens/dose_confirmed_screen.dart';
import 'package:medication_follow_up_app/services/dose_follow_ups.dart';
import 'package:medication_follow_up_app/services/dose_repository.dart';
import 'package:medication_follow_up_app/services/dose_schedule.dart';
import 'package:medication_follow_up_app/services/medication_repository.dart';
import 'package:medication_follow_up_app/state/auth_provider.dart';
import 'package:medication_follow_up_app/state/dose_provider.dart';
import 'package:provider/provider.dart';

import 'support/app_providers.dart';
import 'support/controllable_auth_repository.dart';
import 'support/memory_dose_store.dart';

final clock = DateTime(2026, 11, 13, 15);
final day = DateTime(2026, 11, 13);

Medication vitamin({String patientId = 'patient-1'}) => Medication(
  id: 'm1',
  patientId: patientId,
  name: 'Fictional vitamin',
  doseAmount: 1,
  doseUnit: 'tablet',
  scheduledTimes: const ['08:00', '14:30', '20:00'],
  stockAmount: 30,
  refillThreshold: 7,
  unitsPerDose: 1,
  revision: 1,
  createdAt: day,
  scheduleChangedAt: day,
);

DoseRecord saved(
  String time,
  DoseStatus status, {
  String patientId = 'patient-1',
}) {
  final dose = scheduledDosesForDay(
    patientId: patientId,
    medications: [vitamin(patientId: patientId)],
    day: day,
  ).firstWhere((d) => d.id == doseIdFor('m1', day, time));
  return dose.copyWith(
    status: status,
    confirmedAt: status == DoseStatus.taken
        ? dose.scheduledTime.add(const Duration(minutes: 1))
        : null,
  );
}

/// The 14:30 dose was confirmed earlier; 08:00 was missed.
List<DoseRecord> savedToday() => [
  saved('08:00', DoseStatus.missed),
  saved('14:30', DoseStatus.taken),
];

/// Saved dose records released on command (first load), and re-listenable
/// after an error (Retry). Writes still go through MemoryDoseStore.
class ControlledDoseStore extends MemoryDoseStore {
  var _controller = StreamController<List<DoseRecord>>.broadcast();
  int listens = 0;

  void emit(List<DoseRecord> records) {
    for (final r in records) {
      seed(r);
    }
    _controller.add(records);
  }

  void fail() =>
      _controller.addError(const DoseException(DoseError.unavailable));

  @override
  Stream<List<DoseRecord>> watchPatient(String patientId) {
    listens++;
    _controller = StreamController<List<DoseRecord>>.broadcast();
    return _controller.stream;
  }
}

/// Medication list released on command; other operations are not needed.
class ControlledMedications implements MedicationRepository {
  var _controller = StreamController<List<Medication>>.broadcast();
  int listens = 0;

  void emit(List<Medication> medications) => _controller.add(medications);
  void fail() => _controller.addError(StateError('controlled read failure'));

  @override
  Stream<List<Medication>> watchPatient(String patientId) {
    listens++;
    _controller = StreamController<List<Medication>>.broadcast();
    return _controller.stream;
  }

  int consumed = 0;

  /// Stock is not the subject here: count calls, deduct nothing.
  @override
  Future<ConsumptionResult> consumeStock({
    required String patientId,
    required String medicationId,
    required String doseRecordId,
  }) async {
    consumed++;
    return ConsumptionResult(ConsumptionStatus.unknownConsumption, vitamin());
  }

  @override
  noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _RecordingFollowUps implements DoseFollowUpGateway {
  final syncs = <List<FollowUp>>[];
  @override
  Future<void> syncFollowUps(
    String patientId,
    List<FollowUp> followUps,
  ) async => syncs.add(followUps);
  @override
  Future<void> cancelFollowUp(DoseRecord dose) async {}
}

final markAsTaken = find.ancestor(
  of: find.text('Mark as Taken'),
  matching: find.byWidgetPredicate((widget) => widget is FilledButton),
);
final loadingToday = find.text("Loading today's doses…");

Finder tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void main() {
  late ControllableAuthRepository authRepo;
  late AuthProvider auth;
  late ControlledMedications medications;
  late ControlledDoseStore doses;

  Future<void> signIn(WidgetTester tester) async {
    authRepo = ControllableAuthRepository()..profiles[patient.id] = patient;
    auth = AuthProvider(authRepo)..start();
    medications = ControlledMedications();
    doses = ControlledDoseStore();
    addTearDown(() async {
      auth.dispose();
      await authRepo.close();
    });
    await tester.pumpWidget(
      appWithProviders(
        auth,
        medications: medications,
        doseStore: doses,
        doseClock: () => clock,
      ),
    );
    authRepo.emit(patient.id);
    await tester.pump();
    await tester.pump();
  }

  DoseProvider doseProvider(WidgetTester tester) => Provider.of<DoseProvider>(
    tester.element(find.byType(Scaffold).first),
    listen: false,
  );

  /// Nothing half-loaded is visible on Today.
  void expectNothingMisleading() {
    expect(loadingToday, findsOneWidget);
    expect(find.textContaining('doses taken'), findsNothing);
    expect(find.text('Overdue'), findsNothing);
    expect(find.text('Upcoming'), findsNothing);
    expect(find.text('Taken'), findsNothing);
    expect(markAsTaken, findsNothing);
    expect(find.text('No doses scheduled today.'), findsNothing);
    expect(find.textContaining('No active medications'), findsNothing);
    expect(find.textContaining('needs your review'), findsNothing);
  }

  void expectReady() {
    expect(loadingToday, findsNothing);
    expect(find.text('1 of 3 doses taken'), findsOneWidget);
    expect(find.text('Overdue'), findsNothing); // 14:30 was confirmed
  }

  testWidgets('medications first, then doses: no false Overdue or 0 of N', (
    tester,
  ) async {
    await signIn(tester);
    expectNothingMisleading();
    medications.emit([vitamin()]);
    await tester.pump();
    expectNothingMisleading(); // the reported bug state
    expect(doseProvider(tester).isReady, isFalse);
    doses.emit(savedToday());
    await tester.pumpAndSettle();
    expectReady();
    expect(find.text('Taken'), findsOneWidget);
    await tester.scrollUntilVisible(markAsTaken, 200);
    expect(markAsTaken, findsOneWidget); // only 20:00
  });

  testWidgets('doses first, then medications: no false empty state', (
    tester,
  ) async {
    await signIn(tester);
    doses.emit(savedToday());
    await tester.pump();
    expectNothingMisleading();
    medications.emit([vitamin()]);
    await tester.pumpAndSettle();
    expectReady();
  });

  testWidgets('empty account: empty states only after both sources load', (
    tester,
  ) async {
    await signIn(tester);
    doses.emit(const []);
    await tester.pump();
    expectNothingMisleading();
    medications.emit(const []);
    await tester.pumpAndSettle();
    expect(find.text('No doses scheduled today.'), findsOneWidget);
    expect(find.textContaining('No active medications'), findsOneWidget);
  });

  testWidgets('dose-record load failure shows Retry; Retry recovers', (
    tester,
  ) async {
    await signIn(tester);
    medications.emit([vitamin()]);
    doses.fail();
    await tester.pumpAndSettle();
    expect(loadingToday, findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('doses taken'), findsNothing);
    final listens = doses.listens;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(doses.listens, listens + 1);
    expect(medications.listens, 1); // the healthy source is not reloaded
    doses.emit(savedToday());
    await tester.pumpAndSettle();
    expectReady();
  });

  testWidgets('medication load failure shows Retry; Retry recovers', (
    tester,
  ) async {
    await signIn(tester);
    doses.emit(savedToday());
    medications.fail();
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not access medication data. Check your connection and retry.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('doses taken'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(medications.listens, 2);
    medications.emit([vitamin()]);
    await tester.pumpAndSettle();
    expectReady();
  });

  testWidgets('background reload keeps valid data visible', (tester) async {
    await signIn(tester);
    medications.emit([vitamin()]);
    doses.emit(savedToday());
    await tester.pumpAndSettle();
    doseProvider(tester).retry(); // e.g. Retry or a new-day reload
    await tester.pump();
    expect(doseProvider(tester).isLoading, isTrue);
    expectReady(); // no full-screen loading block again
  });

  testWidgets('confirming a dose updates Today, History and Insights', (
    tester,
  ) async {
    await signIn(tester);
    medications.emit([vitamin()]);
    doses.emit(savedToday());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(markAsTaken, 200);
    await tester.ensureVisible(markAsTaken);
    await tester.pumpAndSettle();
    await tester.tap(markAsTaken);
    await tester.pumpAndSettle();
    expect(find.byType(DoseConfirmedScreen), findsOneWidget);
    await tester.tap(find.text('Continue to Today'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('2 of 3 doses taken'), -200);
    expect(find.text('2 of 3 doses taken'), findsOneWidget);
    await tester.tap(tab('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('67%'), findsOneWidget); // 2 of 3 evaluated
    await tester.tap(tab('History'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirmed • Taken'), findsNWidgets(2));
  });

  testWidgets('navigation and Account menu work while loading', (tester) async {
    await signIn(tester);
    await tester.tap(tab('Insights'));
    await tester.pump();
    expect(find.bySemanticsLabel('Loading insights'), findsOneWidget);
    expect(find.text('Insights are coming'), findsNothing);
    await tester.tap(tab('History'));
    await tester.pump();
    expect(find.text('No history yet'), findsNothing);
    await tester.tap(tab('Today'));
    await tester.pump();
    await tester.tap(find.byTooltip('Account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sign out'), findsOneWidget);
  });

  testWidgets('sign-out during loading: auth screen, late data ignored', (
    tester,
  ) async {
    await signIn(tester);
    medications.emit([vitamin()]);
    await tester.pump();
    authRepo.emit(null); // signed out before doses arrived
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    doses.emit(savedToday()); // late snapshot of the old session
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(390, 844), Size(320, 568)]) {
    testWidgets(
      'loading and error layouts fit ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await signIn(tester);
        expect(loadingToday, findsOneWidget);
        expect(tester.takeException(), isNull);
        doses.fail();
        medications.emit([vitamin()]);
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('DoseProvider readiness (no writes from half-loaded data)', () {
    late MemoryDoseStore store;
    late _RecordingFollowUps followUps;
    late DoseProvider provider;

    setUp(() {
      store = MemoryDoseStore();
      followUps = _RecordingFollowUps();
      provider = DoseProvider(
        StoredDoseRepository(store, currentPatientId: () => 'patient-1'),
        now: () => clock,
        tickInterval: null,
        followUps: followUps,
      );
    });
    tearDown(() => provider.dispose());

    test('doses loaded but medications not: no writes, no follow-up sync, '
        'nothing visible; all of it starts once ready', () async {
      provider.updateSession(
        patientId: 'patient-1',
        medications: const [],
        medicationsLoaded: false,
      );
      await pumpEventQueue();
      await provider.evaluateStatuses();
      expect(provider.isReady, isFalse);
      expect(provider.todayDoses, isEmpty);
      expect(provider.progress.total, 0);
      expect(provider.history(HistoryPeriod.month), isEmpty);
      expect(provider.insightRecords, isEmpty);
      expect(store.writes, 0);
      expect(followUps.syncs, isEmpty); // no "cancel everything" sync

      provider.updateSession(
        patientId: 'patient-1',
        medications: [vitamin()],
        medicationsLoaded: true,
      );
      await pumpEventQueue();
      expect(provider.isReady, isTrue);
      expect(
        store.record(doseIdFor('m1', day, '08:00'))!.status,
        DoseStatus.missed,
      ); // the real 08:00 status is now saved
      expect(
        followUps.syncs.last.map((f) => f.dose.id),
        contains(doseIdFor('m1', day, '20:00')),
      );
    });

    test('medications loaded but doses not: no writes, no confirm', () async {
      final slow = Completer<void>();
      store.holdWrites = slow; // irrelevant: nothing should be written
      provider.updateSession(
        patientId: 'patient-1',
        medications: [vitamin()],
        medicationsLoaded: true,
      );
      // Do not let the first dose snapshot arrive: check synchronously.
      expect(provider.isReady, isFalse);
      expect(provider.todayDoses, isEmpty);
      expect(
        await provider.confirm(
          scheduledDosesForDay(
            patientId: 'patient-1',
            medications: [vitamin()],
            day: day,
          ).last,
        ),
        isNull,
      );
      expect(store.transactions, 0);
      slow.complete();
    });

    test('backfill in the background does not block Today', () async {
      final older = vitamin().copyWith(
        createdAt: DateTime(2026, 11, 10),
        scheduleChangedAt: DateTime(2026, 11, 10),
      );
      store.holdWrites = Completer<void>(); // status/backfill writes paused
      provider.updateSession(
        patientId: 'patient-1',
        medications: [older],
        medicationsLoaded: true,
      );
      await pumpEventQueue();
      expect(provider.isReady, isTrue);
      expect(provider.todayDoses, hasLength(3)); // usable right away
      store.holdWrites!.complete();
      store.holdWrites = null;
      await pumpEventQueue();
    });

    test('account switch never exposes the previous patient', () async {
      provider.updateSession(
        patientId: 'patient-1',
        medications: [vitamin()],
        medicationsLoaded: true,
      );
      store.seed(saved('14:30', DoseStatus.taken));
      await pumpEventQueue();
      expect(provider.history(HistoryPeriod.week), isNotEmpty);
      // The shell passes the OLD list while MedicationProvider reloads; it
      // is reported as not loaded for the new patient.
      provider.updateSession(
        patientId: 'patient-2',
        medications: [vitamin()],
        medicationsLoaded: false,
      );
      expect(provider.isReady, isFalse);
      expect(provider.todayDoses, isEmpty);
      expect(provider.history(HistoryPeriod.week), isEmpty);
      expect(provider.insightRecords, isEmpty);
    });
  });

  test('MedicationProvider.isLoadedFor is tied to the patient', () async {
    final repository = ControlledMedications();
    final provider = MedicationProvider(repository);
    addTearDown(provider.dispose);
    expect(provider.isLoadedFor('patient-1'), isFalse);
    provider.updateSession('patient-1');
    await pumpEventQueue();
    expect(provider.isLoadedFor('patient-1'), isFalse); // still loading
    repository.emit([vitamin()]);
    await pumpEventQueue();
    expect(provider.isLoadedFor('patient-1'), isTrue);
    expect(provider.isLoadedFor('patient-2'), isFalse); // other account
    expect(provider.isLoadedFor(null), isFalse);
    repository.fail();
    await pumpEventQueue();
    expect(provider.isLoadedFor('patient-1'), isFalse); // failed
  });
}
