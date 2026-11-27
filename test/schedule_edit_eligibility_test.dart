// FIX-08: per-time eligibility after editing a medication's schedule.
// Fixed clocks only. Medication created Tue 10 Nov 2026 07:00 with 08:00 and
// 20:00; edited Fri 13 Nov 2026 at 15:00. Fictional data only.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/adherence_stats.dart';
import 'package:medication_follow_up_app/models/doctor_link.dart';
import 'package:medication_follow_up_app/models/dose_record.dart';
import 'package:medication_follow_up_app/models/medication.dart';
import 'package:medication_follow_up_app/services/adherence_calculator.dart';
import 'package:medication_follow_up_app/services/doctor_records_repository.dart';
import 'package:medication_follow_up_app/services/firestore_medication_store.dart';
import 'package:medication_follow_up_app/services/dose_follow_ups.dart';
import 'package:medication_follow_up_app/services/dose_repository.dart';
import 'package:medication_follow_up_app/services/dose_schedule.dart';
import 'package:medication_follow_up_app/services/medication_repository.dart';
import 'package:medication_follow_up_app/state/doctor_dashboard_provider.dart';
import 'package:medication_follow_up_app/state/dose_provider.dart';

import 'support/memory_dose_store.dart';
import 'support/memory_medication_store.dart';

const patientId = 'patient-1';
final created = DateTime(2026, 11, 10, 7);
final editAt = DateTime(2026, 11, 13, 15);
final today = DateTime(2026, 11, 13);
final tomorrow = DateTime(2026, 11, 14);

List<String> slots(List<DoseRecord> doses) => [
  for (final d in doses)
    '${d.scheduledTime.hour.toString().padLeft(2, '0')}:'
        '${d.scheduledTime.minute.toString().padLeft(2, '0')}',
]..sort();

List<String> generated(Medication m, DateTime day) => slots(
  scheduledDosesForDay(patientId: patientId, medications: [m], day: day),
);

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
  late MemoryMedicationStore store;
  late DateTime clock;
  late StoredMedicationRepository repository;

  setUp(() {
    store = MemoryMedicationStore();
    clock = created;
    repository = StoredMedicationRepository(
      store,
      currentPatientId: () => patientId,
      now: () => clock,
    );
  });

  Future<Medication> createVitamin() => repository.create(
    const Medication(
      id: '',
      patientId: patientId,
      name: 'Fictional vitamin',
      doseAmount: 1,
      doseUnit: 'tablet',
      scheduledTimes: ['08:00', '20:00'],
      stockAmount: 30,
      refillThreshold: 7,
      unitsPerDose: 1,
    ),
  );

  /// Like the editor: a NEW Medication without timestamps, same revision.
  Future<Medication> edit(Medication m, List<String> times, {String? name}) =>
      repository.update(
        Medication(
          id: m.id,
          patientId: patientId,
          name: name ?? m.name,
          doseAmount: m.doseAmount,
          doseUnit: m.doseUnit,
          scheduledTimes: times,
          stockAmount: m.stockAmount,
          refillThreshold: m.refillThreshold,
          unitsPerDose: m.unitsPerDose,
          revision: m.revision,
        ),
      );

  group('repository: timeAddedAt', () {
    test('added times get the edit moment (= scheduleChangedAt); kept '
        'times get no entry', () async {
      var m = await createVitamin();
      expect(m.timeAddedAt, isEmpty);
      clock = editAt;
      m = await edit(m, ['08:00', '12:00', '18:00', '20:00']);
      expect(m.timeAddedAt, {'12:00': editAt, '18:00': editAt});
      expect(m.scheduleChangedAt, editAt);
      expect(m.createdAt, created);
      expect(store.records(patientId).single.timeAddedAt, m.timeAddedAt);
    });

    test(
      'reorder, name/dose edits, supply, stock and deactivation keep it',
      () async {
        var m = await createVitamin();
        clock = editAt;
        m = await edit(m, ['08:00', '12:00', '20:00']);
        final map = m.timeAddedAt;
        clock = DateTime(2026, 11, 13, 16);
        m = await edit(m, ['20:00', '12:00', '08:00']); // reordered
        expect(m.timeAddedAt, map);
        expect(m.scheduleChangedAt, editAt);
        m = await edit(m, ['08:00', '12:00', '20:00'], name: 'Renamed');
        expect(m.timeAddedAt, map);
        m = await repository.updateSupply(m, 12);
        expect(m.timeAddedAt, map);
        final consumed = await repository.consumeStock(
          patientId: patientId,
          medicationId: m.id,
          doseRecordId: doseIdFor(m.id, today, '20:00'),
        );
        expect(consumed.medication.timeAddedAt, map);
        m = await repository.deactivate(consumed.medication);
        expect(m.timeAddedAt, map);
      },
    );

    test('later edits keep earlier entries; removed times drop theirs; a '
        're-added time gets the new moment', () async {
      var m = await createVitamin();
      clock = editAt;
      m = await edit(m, ['08:00', '12:00', '20:00']);
      clock = DateTime(2026, 11, 13, 16);
      m = await edit(m, ['08:00', '12:00', '18:00', '20:00']);
      expect(m.timeAddedAt, {'12:00': editAt, '18:00': clock});
      clock = DateTime(2026, 11, 13, 17);
      m = await edit(m, ['08:00', '18:00', '20:00']); // 12:00 removed
      expect(m.timeAddedAt, {'18:00': DateTime(2026, 11, 13, 16)});
      clock = DateTime(2026, 11, 13, 18);
      m = await edit(m, ['08:00', '12:00', '18:00', '20:00']); // re-added
      expect(m.timeAddedAt['12:00'], clock);
      // Changing 08:00 -> 09:00 = remove 08:00 + add 09:00.
      clock = DateTime(2026, 11, 13, 19);
      m = await edit(m, ['09:00', '12:00', '18:00', '20:00']);
      expect(m.timeAddedAt['09:00'], clock);
      expect(m.timeAddedAt.containsKey('08:00'), isFalse);
    });

    test(
      'a stale editor draft cannot overwrite eligibility metadata',
      () async {
        var m = await createVitamin();
        clock = editAt;
        final fresh = await edit(m, ['08:00', '12:00', '20:00']);
        // Editor still holds revision 1 and tries to save a different set.
        await expectLater(
          edit(m, ['08:00', '20:00', '21:00']),
          throwsA(
            isA<MedicationException>().having(
              (e) => e.code,
              'code',
              MedicationError.conflict,
            ),
          ),
        );
        m = store.records(patientId).single;
        expect(m.timeAddedAt, fresh.timeAddedAt);
        expect(m.scheduledTimes, ['08:00', '12:00', '20:00']);
      },
    );

    test('older documents: entries only for times added later', () async {
      store.documents['old'] = const Medication(
        id: 'old',
        patientId: patientId,
        name: 'Older vitamin',
        doseAmount: 1,
        doseUnit: 'tablet',
        scheduledTimes: ['08:00'],
        stockAmount: 30,
        refillThreshold: 7,
        revision: 1,
      ).toMap();
      clock = editAt;
      final m = await edit(store.records(patientId).single, ['08:00', '12:00']);
      expect(m.timeAddedAt, {'12:00': editAt});
      expect(m.createdAt, isNull);
    });

    test('export/restore keeps the map', () async {
      var m = await createVitamin();
      clock = editAt;
      m = await edit(m, ['08:00', '12:00', '20:00']);
      final restored = MemoryMedicationStore.restore(store.export());
      expect(restored.records(patientId).single.timeAddedAt, m.timeAddedAt);
    });
  });

  group('generation (shared by Today, follow-ups, backfill, doctor)', () {
    Medication edited({Map<String, DateTime>? added}) => Medication(
      id: 'm1',
      patientId: patientId,
      name: 'Fictional vitamin',
      doseAmount: 1,
      doseUnit: 'tablet',
      scheduledTimes: const ['08:00', '12:00', '15:00', '18:00', '20:00'],
      stockAmount: 30,
      refillThreshold: 7,
      revision: 2,
      createdAt: created,
      scheduleChangedAt: editAt,
      timeAddedAt:
          added ??
          {
            '12:00': editAt,
            '15:00': editAt.add(const Duration(seconds: 40)),
            '18:00': editAt,
          },
    );

    test('edit day: earlier new slot excluded; same-minute and later new '
        'slots and unchanged slots eligible', () {
      expect(generated(edited(), today), ['08:00', '15:00', '18:00', '20:00']);
    });

    test('next day: every slot eligible', () {
      expect(generated(edited(), tomorrow), [
        '08:00',
        '12:00',
        '15:00',
        '18:00',
        '20:00',
      ]);
    });

    test('legacy medication (no timestamps): unchanged behaviour', () {
      const legacy = Medication(
        id: 'm1',
        patientId: patientId,
        name: 'Legacy',
        doseAmount: 1,
        doseUnit: 'tablet',
        scheduledTimes: ['08:00', '12:00'],
        stockAmount: 30,
        refillThreshold: 7,
      );
      expect(generated(legacy, today), ['08:00', '12:00']);
    });

    test('malformed metadata is ignored safely (never earlier, no crash)', () {
      final parsed = Medication.parseTimeAddedAt({
        '12:00': editAt,
        '25:00': editAt, // invalid time
        'noon': editAt, // invalid key
        '18:00': '2026-11-13T15:00:00Z', // not a DateTime
        7: editAt, // not a string
      });
      expect(parsed, {'12:00': editAt});
      expect(Medication.parseTimeAddedAt('not a map'), isEmpty);
      expect(Medication.parseTimeAddedAt(null), isEmpty);
      final m = Medication.fromMap('m1', {
        ...edited().toMap(),
        'timeAddedAt': {'12:00': 'garbage', 'oops': 1},
      });
      expect(m.timeAddedAt, isEmpty);
      expect(m.unknownAddedTimes, {'12:00'});
      // NOT a fallback to createdAt: the unknown 12:00 starts at the last
      // schedule change (15:00), so today's 12:00 stays excluded.
      expect(generated(m, today), isNot(contains('12:00')));
      expect(generated(m, today), containsAll(['08:00', '20:00']));
      expect(generated(m, tomorrow), contains('12:00'));
    });

    test('malformed field (not a map): every time starts at the last '
        'schedule change, never earlier', () {
      final m = Medication.fromMap('m1', {
        ...edited().toMap(),
        'timeAddedAt': 'corrupted',
      });
      expect(m.unknownAddedTimes, edited().scheduledTimes.toSet());
      // Edit at 15:00: only slots from 15:00 on today (conservative).
      expect(generated(m, today), ['15:00', '18:00', '20:00']);
      expect(generated(m, tomorrow), hasLength(5));
    });

    test('Firestore conversion keeps malformed entries visible as unknown', () {
      final m = medicationFromFirestore('m1', {
        ...edited().toMap()..remove('timeAddedAt'),
        'createdAt': Timestamp.fromDate(created),
        'scheduleChangedAt': Timestamp.fromDate(editAt),
        'timeAddedAt': {
          '12:00': Timestamp.fromDate(editAt),
          '18:00': 'not a timestamp',
        },
      });
      expect(m.timeAddedAt, {'12:00': editAt});
      expect(m.unknownAddedTimes, {'18:00'});
      expect(generated(m, today), ['08:00', '15:00', '18:00', '20:00']);
    });

    test('malformed entry without any schedule change: never eligible', () {
      final m = Medication.fromMap('m1', {
        ...edited().toMap()..remove('scheduleChangedAt'),
        'timeAddedAt': {'12:00': 42},
      });
      expect(generated(m, tomorrow), isNot(contains('12:00')));
      expect(generated(m, tomorrow), contains('08:00')); // valid times kept
    });

    test('malformed entry is never backfilled before the last change', () {
      final m = Medication.fromMap('m1', {
        ...edited().toMap(),
        'scheduleChangedAt': DateTime(2026, 11, 12, 15),
        'timeAddedAt': {'12:00': 'garbage'},
      });
      final missed = missedBackfill(
        patientId: patientId,
        medications: [m],
        savedIds: const {},
        context: const [],
        now: DateTime(2026, 11, 13, 12),
      );
      expect(
        missed.map((d) => d.id),
        isNot(contains(doseIdFor('m1', DateTime(2026, 11, 12), '12:00'))),
      );
    });

    test('backfill never creates records for slots before their addition', () {
      final m = edited().copyWith(
        scheduleChangedAt: DateTime(2026, 11, 12, 15),
        timeAddedAt: {
          '12:00': DateTime(2026, 11, 12, 15),
          '15:00': DateTime(2026, 11, 12, 15),
          '18:00': DateTime(2026, 11, 12, 15),
        },
      );
      final missed = missedBackfill(
        patientId: patientId,
        medications: [m],
        savedIds: const {},
        context: const [],
        now: DateTime(2026, 11, 13, 12),
      );
      // 12 Nov from 15:00: 15:00 (same minute), 18:00, 20:00. No 08:00 or
      // 12:00 (before the schedule change / before 12:00 was added).
      expect(missed.map((d) => d.id), [
        doseIdFor('m1', DateTime(2026, 11, 12), '15:00'),
        doseIdFor('m1', DateTime(2026, 11, 12), '18:00'),
        doseIdFor('m1', DateTime(2026, 11, 12), '20:00'),
      ]);
      final early = missed.first.copyWith();
      expect(isBackfillEligible(early, m), isTrue);
      expect(
        isBackfillEligible(
          early.copyWith(),
          m.copyWith(timeAddedAt: {'15:00': DateTime(2026, 11, 13, 9)}),
        ),
        isFalse,
      ); // added again later: re-checked
    });
  });

  group('DoseProvider after an edit', () {
    late MemoryDoseStore doses;
    late _RecordingFollowUps followUps;
    late DoseProvider provider;
    var stockCalls = 0;

    Medication vitamin(List<String> times, Map<String, DateTime> added) =>
        Medication(
          id: 'm1',
          patientId: patientId,
          name: 'Fictional vitamin',
          doseAmount: 1,
          doseUnit: 'tablet',
          scheduledTimes: times,
          stockAmount: 30,
          refillThreshold: 7,
          unitsPerDose: 1,
          revision: 2,
          createdAt: created,
          scheduleChangedAt: editAt,
          timeAddedAt: added,
        );

    DoseRecord saved(String time, DoseStatus status) {
      final parts = parseDoseTime(time)!;
      final at = DateTime(2026, 11, 13, parts.hour, parts.minute);
      return DoseRecord(
        id: doseIdFor('m1', today, time),
        medicationId: 'm1',
        patientId: patientId,
        medicationName: 'Fictional vitamin',
        scheduledTime: at,
        status: status,
        confirmedAt: status == DoseStatus.taken
            ? at.add(const Duration(minutes: 3))
            : null,
      );
    }

    Future<void> start(Medication m, {DateTime? now}) async {
      store.documents['m1'] = m.toMap();
      provider = DoseProvider(
        StoredDoseRepository(doses, currentPatientId: () => patientId),
        now: () => now ?? DateTime(2026, 11, 13, 15, 5),
        tickInterval: null,
        followUps: followUps,
        consumeStock: ({required medicationId, required doseRecordId}) async {
          stockCalls++;
          return (await repository.consumeStock(
            patientId: patientId,
            medicationId: medicationId,
            doseRecordId: doseRecordId,
          )).status;
        },
      );
      provider.updateSession(
        patientId: patientId,
        medications: [m],
        medicationsLoaded: true,
      );
      await pumpEventQueue();
      await provider.evaluateStatuses();
      await pumpEventQueue();
    }

    setUp(() {
      doses = MemoryDoseStore();
      followUps = _RecordingFollowUps();
      stockCalls = 0;
    });
    tearDown(() => provider.dispose());

    test(
      'the added earlier slot is never shown, saved or followed up',
      () async {
        await start(
          vitamin(
            ['08:00', '12:00', '18:00', '20:00'],
            {'12:00': editAt, '18:00': editAt},
          ),
        );
        expect(slots(provider.todayDoses), ['08:00', '18:00', '20:00']);
        expect(doses.record(doseIdFor('m1', today, '12:00')), isNull);
        // The unchanged 08:00 keeps its eligibility (missed at 15:05).
        expect(
          doses.record(doseIdFor('m1', today, '08:00'))!.status,
          DoseStatus.missed,
        );
        final followed = {
          for (final s in followUps.syncs) ...[for (final f in s) f.dose.id],
        };
        expect(followed, isNot(contains(doseIdFor('m1', today, '12:00'))));
        expect(followed, contains(doseIdFor('m1', tomorrow, '12:00')));
      },
    );

    test('removed future slot is not actionable and not followed up; saved '
        'history of a removed slot is kept', () async {
      doses
        ..seed(saved('08:00', DoseStatus.taken))
        ..seed(saved('12:00', DoseStatus.missed)); // legit before removal
      // 20:00 removed at 15:00 (and 12:00 removed too).
      await start(vitamin(['08:00'], const {}));
      expect(slots(provider.todayDoses), ['08:00', '12:00']); // history kept
      expect(
        provider.todayDoses.any((d) => d.scheduledTime.hour == 20),
        isFalse,
      );
      final followed = {
        for (final s in followUps.syncs) ...[for (final f in s) f.dose.id],
      };
      expect(followed, isNot(contains(doseIdFor('m1', today, '20:00'))));
      expect(
        doses.record(doseIdFor('m1', today, '08:00'))!.status,
        DoseStatus.taken,
      );
      expect(
        doses.record(doseIdFor('m1', today, '12:00'))!.status,
        DoseStatus.missed,
      );
    });

    test(
      'removed and re-added the same day: the saved record stays, once',
      () async {
        doses.seed(saved('08:00', DoseStatus.taken)); // confirmed before
        // 08:00 removed then re-added at 15:00: not regenerated today, but
        // the saved confirmation is still shown, exactly once.
        await start(vitamin(['08:00', '20:00'], {'08:00': editAt}));
        final today08 = provider.todayDoses.where(
          (d) => d.id == doseIdFor('m1', today, '08:00'),
        );
        expect(today08, hasLength(1));
        expect(today08.single.status, DoseStatus.taken);
        expect(doses.documents, hasLength(1));
        // Confirming 20:00 deducts stock once, even if tapped twice.
        final dose20 = provider.todayDoses.firstWhere(
          (d) => d.scheduledTime.hour == 20,
        );
        await provider.confirm(dose20);
        await pumpEventQueue();
        await provider.confirm(dose20);
        await pumpEventQueue();
        // The provider may ask again; the medication repository's
        // immutable receipt (same deterministic dose ID) deducts once.
        expect(stockCalls, greaterThanOrEqualTo(1));
        expect(store.receipts['m1'], {doseIdFor('m1', today, '20:00')});
        expect(store.records(patientId).single.stockAmount, 29);
      },
    );

    test(
      'patient and doctor see the same eligible doses and statistics',
      () async {
        final m = vitamin(
          ['08:00', '12:00', '18:00', '20:00'],
          {'12:00': editAt, '18:00': editAt},
        );
        final now = DateTime(2026, 11, 13, 15, 5);
        await start(m, now: now);
        final records = _DoctorRecords();
        final doctor = DoctorDashboardProvider(records, now: () => now);
        addTearDown(doctor.dispose);
        doctor.updateSession('doctor');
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
          for (final id in doses.documents.keys) doses.record(id)!,
        ]);
        records.medications.add([m]);
        await pumpEventQueue();
        final data = doctor.patients.single;
        final doctorToday = data.doseRecords
            .where((d) => d.scheduledTime.day == 13)
            .toList();
        expect(slots(doctorToday), slots(provider.todayDoses));
        final mine = const AdherenceCalculator().calculate(
          patientId: patientId,
          records: provider.insightRecords,
          period: AdherencePeriod.week,
          now: now,
        );
        expect(mine.missedDoses, data.weeklyStats.missedDoses);
        expect(mine.percentageRounded, data.weeklyStats.percentageRounded);
      },
    );
  });
}
