// FIX-03: missed-dose history backfill. Fixed clock: Fri 13 Nov 2026 12:00.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/adherence_stats.dart';
import 'package:medication_follow_up_app/models/doctor_link.dart';
import 'package:medication_follow_up_app/models/dose_record.dart';
import 'package:medication_follow_up_app/models/medication.dart';
import 'package:medication_follow_up_app/services/adherence_calculator.dart';
import 'package:medication_follow_up_app/services/doctor_records_repository.dart';
import 'package:medication_follow_up_app/services/dose_follow_ups.dart';
import 'package:medication_follow_up_app/services/dose_repository.dart';
import 'package:medication_follow_up_app/services/dose_schedule.dart';
import 'package:medication_follow_up_app/services/medication_repository.dart';
import 'package:medication_follow_up_app/state/doctor_dashboard_provider.dart';
import 'package:medication_follow_up_app/state/dose_provider.dart';

import 'support/memory_dose_store.dart';
import 'support/memory_medication_store.dart';

const patientId = 'patient-1';
final noon = DateTime(2026, 11, 13, 12);

/// Fictional medication whose current schedule has been known since
/// [since] (created and last schedule change at that moment).
Medication vitamin({
  DateTime? since,
  DateTime? created,
  DateTime? changed,
  List<String> times = const ['08:00', '20:00'],
  bool active = true,
  String id = 'm1',
}) => Medication(
  id: id,
  patientId: patientId,
  name: 'Fictional vitamin',
  doseAmount: 1,
  doseUnit: 'tablet',
  scheduledTimes: times,
  stockAmount: 30,
  refillThreshold: 7,
  unitsPerDose: 1,
  revision: 1,
  isActive: active,
  createdAt: created ?? since,
  scheduleChangedAt: changed ?? since,
);

String label(DoseRecord dose) {
  final t = dose.scheduledTime;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
}

List<DoseRecord> backfill(
  List<Medication> medications, {
  DateTime? now,
  Set<String> savedIds = const {},
  List<DoseRecord> context = const [],
}) => missedBackfill(
  patientId: patientId,
  medications: medications,
  savedIds: savedIds,
  context: context,
  now: now ?? noon,
);

DoseRecord savedDose(
  Medication medication,
  DateTime day,
  String time,
  DoseStatus status,
) {
  final dose = scheduledDosesForDay(
    patientId: patientId,
    medications: [medication],
    day: day,
  ).firstWhere((d) => d.id == doseIdFor(medication.id, day, time));
  return dose.copyWith(
    status: status,
    confirmedAt: status == DoseStatus.taken
        ? dose.scheduledTime.add(const Duration(minutes: 3))
        : null,
  );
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

void main() {
  group('missedBackfill (pure)', () {
    test('one missed historical dose', () {
      final m = vitamin(since: DateTime(2026, 11, 12, 7), times: ['08:00']);
      expect(backfill([m]).map(label), ['12/11 08:00']);
    });

    test('several days away: every eligible slot, oldest first', () {
      final m = vitamin(since: DateTime(2026, 11, 10, 7));
      expect(backfill([m]).map(label), [
        '10/11 08:00',
        '10/11 20:00',
        '11/11 08:00',
        '11/11 20:00',
        '12/11 08:00',
        '12/11 20:00',
      ]);
      expect(backfill([m]).every((d) => d.status == DoseStatus.missed), isTrue);
      // Today's doses are NOT backfilled (existing evaluation owns today).
      expect(backfill([m]).any((d) => d.scheduledTime.day == 13), isFalse);
    });

    test('saved doses (taken, missed, overdue) are never re-created', () {
      final m = vitamin(since: DateTime(2026, 11, 11, 7));
      final saved = {
        doseIdFor('m1', DateTime(2026, 11, 11), '08:00'), // taken
        doseIdFor('m1', DateTime(2026, 11, 11), '20:00'), // missed
        doseIdFor('m1', DateTime(2026, 11, 12), '08:00'), // overdue
      };
      expect(backfill([m], savedIds: saved).map(label), ['12/11 20:00']);
    });

    test('respects createdAt within the first day (FIX-02)', () {
      final m = vitamin(since: DateTime(2026, 11, 12, 9, 30));
      expect(backfill([m]).map(label), ['12/11 20:00']);
    });

    test('only slots after the last schedule change', () {
      final m = vitamin(
        created: DateTime(2026, 11, 1, 7),
        changed: DateTime(2026, 11, 11, 12),
      );
      expect(backfill([m]).map(label), [
        '11/11 20:00',
        '12/11 08:00',
        '12/11 20:00',
      ]);
    });

    test('unknown schedule history: no backfill (no invented records)', () {
      // Saved before FIX-03 (no scheduleChangedAt), legacy (nothing), or
      // deleted (deactivation time unknown).
      expect(backfill([vitamin(created: DateTime(2026, 11, 1))]), isEmpty);
      expect(backfill([vitamin()]), isEmpty);
      expect(
        backfill([vitamin(since: DateTime(2026, 11, 1), active: false)]),
        isEmpty,
      );
    });

    test('bounded to the last 30 days (today included)', () {
      final m = vitamin(since: DateTime(2026, 9, 1), times: ['08:00']);
      final doses = backfill([m]);
      expect(doses, hasLength(29)); // 15 Oct .. 12 Nov
      expect(label(doses.first), '15/10 08:00');
      expect(label(doses.last), '12/11 08:00');
    });

    test('4-hour threshold: a late-evening dose waits until it passes', () {
      final m = vitamin(since: DateTime(2026, 11, 12, 7), times: ['23:00']);
      expect(backfill([m], now: DateTime(2026, 11, 13, 1)), isEmpty);
      expect(backfill([m], now: DateTime(2026, 11, 13, 2, 59)), isEmpty);
      expect(backfill([m], now: DateTime(2026, 11, 13, 3)).map(label), [
        '12/11 23:00',
      ]);
    });

    test('next-dose rule across midnight uses today\'s doses', () {
      final m = vitamin(
        since: DateTime(2026, 11, 12),
        times: ['00:30', '22:00'],
      );
      final at = DateTime(2026, 11, 13, 1); // 3 h after 22:00
      final today = scheduledDosesForDay(
        patientId: patientId,
        medications: [m],
        day: at,
      );
      // Without today's 00:30 dose, 22:00 is only 3 h late: not missed.
      expect(backfill([m], now: at).map(label), ['12/11 00:30']);
      // With it: the next dose was due, so 22:00 is missed (policy).
      expect(backfill([m], now: at, context: today).map(label), [
        '12/11 00:30',
        '12/11 22:00',
      ]);
    });

    test('eligibility is re-checked against the current medication', () {
      final m = vitamin(since: DateTime(2026, 11, 10, 7));
      final dose = backfill([m]).first; // 10/11 08:00
      expect(isBackfillEligible(dose, m), isTrue);
      expect(isBackfillEligible(dose, null), isFalse); // gone
      expect(
        isBackfillEligible(dose, vitamin(since: m.createdAt, active: false)),
        isFalse,
      ); // deleted meanwhile
      expect(
        isBackfillEligible(dose, vitamin(since: m.createdAt, times: ['09:00'])),
        isFalse,
      ); // time removed
      expect(
        isBackfillEligible(
          dose,
          vitamin(created: m.createdAt, changed: DateTime(2026, 11, 13, 9)),
        ),
        isFalse,
      ); // schedule changed after the slot
    });
  });

  group('scheduleChangedAt (repository)', () {
    late MemoryMedicationStore store;
    late DateTime clock;
    late StoredMedicationRepository repository;

    setUp(() {
      store = MemoryMedicationStore();
      clock = DateTime(2026, 11, 10, 7);
      repository = StoredMedicationRepository(
        store,
        currentPatientId: () => patientId,
        now: () => clock,
      );
    });

    test('set on create; moves only when the daily times change', () async {
      var m = await repository.create(vitamin().copyWith(id: '', revision: 0));
      expect(m.scheduleChangedAt, DateTime(2026, 11, 10, 7));
      expect(m.createdAt, m.scheduleChangedAt);

      clock = DateTime(2026, 11, 11, 9);
      m = await repository.update(m.copyWith(name: 'Renamed', doseAmount: 2));
      expect(m.scheduleChangedAt, DateTime(2026, 11, 10, 7)); // same times
      m = await repository.update(
        m.copyWith(scheduledTimes: ['20:00', '08:00']), // same, reordered
      );
      expect(m.scheduleChangedAt, DateTime(2026, 11, 10, 7));
      m = await repository.updateSupply(m, 5);
      expect(m.scheduleChangedAt, DateTime(2026, 11, 10, 7));

      clock = DateTime(2026, 11, 12, 10);
      m = await repository.update(m.copyWith(scheduledTimes: ['09:00']));
      expect(m.scheduleChangedAt, DateTime(2026, 11, 12, 10));
      expect(m.createdAt, DateTime(2026, 11, 10, 7));
      m = await repository.deactivate(m);
      expect(m.scheduleChangedAt, DateTime(2026, 11, 12, 10));
    });

    test('older documents: none until the times change', () async {
      store.documents['old'] = vitamin(id: 'old').toMap();
      var m = store.records(patientId).single;
      m = await repository.update(m.copyWith(name: 'Renamed'));
      expect(m.scheduleChangedAt, isNull);
      m = await repository.update(m.copyWith(scheduledTimes: ['10:00']));
      expect(m.scheduleChangedAt, clock);
      expect(m.createdAt, isNull);
    });
  });

  group('DoseProvider backfill', () {
    late MemoryDoseStore store;
    late _RecordingFollowUps followUps;
    DoseProvider? current;
    late String? sessionPatient;
    late int stockCalls;
    final medication = vitamin(since: DateTime(2026, 11, 10, 7));

    Future<void> start({
      List<Medication>? medications,
      DateTime? now,
      bool evaluate = true,
    }) async {
      current = DoseProvider(
        StoredDoseRepository(store, currentPatientId: () => sessionPatient),
        now: () => now ?? noon,
        tickInterval: null,
        followUps: followUps,
        consumeStock: ({required medicationId, required doseRecordId}) async {
          stockCalls++;
          return ConsumptionStatus.consumed;
        },
      );
      current!.updateSession(
        patientId: patientId,
        medicationsLoaded: true,
        medications: medications ?? [medication],
      );
      await pumpEventQueue();
      if (evaluate) {
        await current!.evaluateStatuses();
        await pumpEventQueue();
      }
    }

    /// Evening-only medication: today's 20:00 is still upcoming at noon, so
    /// the FIRST write of a run is a backfill write (10/11 20:00).
    final evening = vitamin(since: DateTime(2026, 11, 10, 7), times: ['20:00']);

    /// Starts the provider with writes on hold: the automatic run after
    /// loading pauses inside its first backfill transaction.
    Future<void> pausedBackfill() async {
      store.holdWrites = Completer<void>();
      await start(medications: [evening], evaluate: false);
    }

    Future<void> resume() async {
      store.holdWrites!.complete();
      store.holdWrites = null;
      await pumpEventQueue();
      await pumpEventQueue();
    }

    List<String> missedIds() => [
      for (final entry in store.documents.entries)
        if (entry.value['status'] == 'missed') entry.key,
    ]..sort();

    setUp(() {
      store = MemoryDoseStore();
      followUps = _RecordingFollowUps();
      sessionPatient = patientId;
      stockCalls = 0;
    });
    tearDown(() {
      current?.dispose();
      current = null;
    });

    test('writes the past missed doses; History and Insights update', () async {
      await start();
      // 6 past doses (10..12 Nov) + today's 08:00 (existing evaluation).
      expect(missedIds(), hasLength(7));
      expect(current!.history(HistoryPeriod.week), hasLength(7));
      final week = const AdherenceCalculator().calculate(
        patientId: patientId,
        records: current!.insightRecords,
        period: AdherencePeriod.week,
        now: noon,
      );
      expect(week.missedDoses, 7);
      expect(week.takenDoses, 0);
      expect(week.adherenceDenominator, 7);
      final month = const AdherenceCalculator().calculate(
        patientId: patientId,
        records: current!.insightRecords,
        period: AdherencePeriod.month,
        now: noon,
      );
      expect(month.missedDoses, 7);
    });

    test(
      'repeated runs, refreshes and new sessions write nothing new',
      () async {
        await start();
        final writes = store.writes;
        await current!.evaluateStatuses();
        current!.retry();
        await pumpEventQueue();
        await current!.evaluateStatuses();
        await pumpEventQueue();
        current!.dispose();
        await start(); // app relaunch
        expect(store.writes, writes);
        expect(missedIds(), hasLength(7));
      },
    );

    test('existing taken and missed records are preserved', () async {
      final taken = savedDose(
        medication,
        DateTime(2026, 11, 11),
        '08:00',
        DoseStatus.taken,
      );
      final missed = savedDose(
        medication,
        DateTime(2026, 11, 11),
        '20:00',
        DoseStatus.missed,
      );
      store
        ..seed(taken)
        ..seed(missed);
      await start();
      expect(store.record(taken.id)!.status, DoseStatus.taken);
      expect(store.record(taken.id)!.confirmedAt, taken.confirmedAt);
      expect(store.record(missed.id)!.status, DoseStatus.missed);
      expect(missedIds(), hasLength(6)); // 4 new past + seeded + today
    });

    test('no stock deduction and no historical notifications', () async {
      await start();
      expect(stockCalls, 0);
      final followUpDays = {
        for (final sync in followUps.syncs)
          for (final f in sync) f.dose.scheduledTime.day,
      };
      expect(followUpDays.difference({13, 14}), isEmpty);
      expect(current!.needsFollowUp.map(label), ['13/11 08:00']);
    });

    test('network failure: nothing invented, retry completes once', () async {
      store.failWrites = true;
      await start();
      expect(store.documents, isEmpty);
      store.failWrites = false;
      await current!.evaluateStatuses();
      await pumpEventQueue();
      expect(missedIds(), hasLength(7));
      final writes = store.writes;
      await current!.evaluateStatuses();
      expect(store.writes, writes);
    });

    test('confirmed on another device DURING backfill: stays taken', () async {
      await pausedBackfill();
      // Another device commits a confirmation of 12/11 20:00 while the
      // backfill (which planned to mark it missed) is paused.
      final taken = savedDose(
        evening,
        DateTime(2026, 11, 12),
        '20:00',
        DoseStatus.taken,
      );
      store.seed(taken);
      await resume();
      expect(store.record(taken.id)!.status, DoseStatus.taken);
      expect(store.record(taken.id)!.confirmedAt, taken.confirmedAt);
      expect(missedIds(), [
        doseIdFor('m1', DateTime(2026, 11, 10), '20:00'),
        doseIdFor('m1', DateTime(2026, 11, 11), '20:00'),
      ]);
    });

    test('backfilled first, then confirmed: missed stays final', () async {
      await start();
      final id = doseIdFor('m1', DateTime(2026, 11, 12), '20:00');
      expect(store.record(id)!.status, DoseStatus.missed);
      final repository = StoredDoseRepository(
        store,
        currentPatientId: () => patientId,
      );
      await expectLater(
        repository.confirm(store.record(id)!, noon),
        throwsA(
          isA<DoseException>().having(
            (e) => e.code,
            'code',
            DoseError.alreadyMissed,
          ),
        ),
      );
      expect(store.record(id)!.status, DoseStatus.missed);
    });

    test(
      'taken first, then backfill: the repository never overwrites it',
      () async {
        final repository = StoredDoseRepository(
          store,
          currentPatientId: () => patientId,
        );
        final dose = backfill([medication]).first;
        await repository.confirm(
          dose.copyWith(status: DoseStatus.scheduled),
          noon,
        );
        expect(await repository.markStatus(dose, DoseStatus.missed), isNull);
        expect(store.record(dose.id)!.status, DoseStatus.taken);
      },
    );

    test('medication deactivated during backfill: no further writes', () async {
      await pausedBackfill();
      current!.updateSession(
        patientId: patientId,
        medicationsLoaded: true,
        medications: [evening.copyWith(isActive: false, revision: 2)],
      );
      await resume();
      // Only the write already in flight (10/11); 11/11 and 12/11 are
      // re-checked against the deactivated medication and skipped.
      expect(missedIds(), [doseIdFor('m1', DateTime(2026, 11, 10), '20:00')]);
    });

    test('schedule changed during backfill: stale slots are skipped', () async {
      await pausedBackfill();
      current!.updateSession(
        patientId: patientId,
        medicationsLoaded: true,
        medications: [
          vitamin(
            created: evening.createdAt,
            changed: DateTime(2026, 11, 13, 11),
            times: ['21:00'],
          ).copyWith(revision: 2),
        ],
      );
      await resume();
      expect(missedIds(), [doseIdFor('m1', DateTime(2026, 11, 10), '20:00')]);
    });

    test('sign-out during backfill: stops, nothing written for the old '
        'session afterwards', () async {
      await pausedBackfill();
      sessionPatient = null; // signed out
      current!.updateSession(
        patientId: null,
        medicationsLoaded: true,
        medications: const [],
      );
      await resume();
      expect(store.writes, 1); // the in-flight one only
    });

    test('unknown schedules are never backfilled', () async {
      await start(
        medications: [
          vitamin(created: DateTime(2026, 11, 1)), // pre-FIX-03
          vitamin(id: 'legacy'), // pre-FIX-02
        ],
      );
      expect(missedIds().where((id) => !id.contains('20261113')), isEmpty);
    });

    test(
      'doctor dashboard statistics match the patient after backfill',
      () async {
        await start();
        final records = _DoctorRecords();
        final dashboard = DoctorDashboardProvider(records, now: () => noon);
        addTearDown(dashboard.dispose);
        dashboard.updateSession('doctor');
        await pumpEventQueue();
        records.links.add(const [
          DoctorLink(
            id: 'patient-1_doctor',
            patientId: patientId,
            doctorId: 'doctor',
            patientName: 'Fictional patient',
            linkCode: 'ABCDEFGH23',
            status: LinkStatus.active,
          ),
        ]);
        await pumpEventQueue();
        records.doses.add([
          for (final id in store.documents.keys) store.record(id)!,
        ]);
        records.medications.add([medication]);
        await pumpEventQueue();
        final doctor = dashboard.patients.single;
        for (final period in AdherencePeriod.values) {
          final mine = const AdherenceCalculator().calculate(
            patientId: patientId,
            records: current!.insightRecords,
            period: period,
            now: noon,
          );
          final theirs = period == AdherencePeriod.week
              ? doctor.weeklyStats
              : doctor.monthlyStats;
          expect(mine.missedDoses, theirs.missedDoses);
          expect(mine.takenDoses, theirs.takenDoses);
          expect(mine.percentageRounded, theirs.percentageRounded);
        }
      },
    );
  });
}
