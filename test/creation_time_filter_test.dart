// FIX-02: scheduled slots before a medication's creation time are never
// generated, evaluated, notified or counted. Fixed clock: 13 Nov 2026.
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
final day = DateTime(2026, 11, 13);

/// Fictional medication at 08:00, 14:30 and 20:00, created at [created].
Medication vitamin({DateTime? created, String id = 'm1'}) => Medication(
  id: id,
  patientId: patientId,
  name: 'Fictional vitamin',
  doseAmount: 1,
  doseUnit: 'tablet',
  scheduledTimes: const ['08:00', '14:30', '20:00'],
  stockAmount: 30,
  refillThreshold: 7,
  unitsPerDose: 1,
  revision: 1,
  createdAt: created,
);

List<String> slots(List<DoseRecord> doses) => [
  for (final dose in doses)
    '${dose.scheduledTime.hour.toString().padLeft(2, '0')}:'
        '${dose.scheduledTime.minute.toString().padLeft(2, '0')}',
];

DoseRecord saved(String time, DoseStatus status, {String medicationId = 'm1'}) {
  final parts = parseDoseTime(time)!;
  final scheduled = DateTime(2026, 11, 13, parts.hour, parts.minute);
  return DoseRecord(
    id: doseIdFor(medicationId, day, time),
    medicationId: medicationId,
    patientId: patientId,
    medicationName: 'Fictional vitamin',
    scheduledTime: scheduled,
    status: status,
    confirmedAt: status == DoseStatus.taken
        ? scheduled.add(const Duration(minutes: 5))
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
  group('scheduledDosesForDay with createdAt', () {
    List<String> generated(Medication medication, [DateTime? onDay]) => slots(
      scheduledDosesForDay(
        patientId: patientId,
        medications: [medication],
        day: onDay ?? day,
      ),
    );

    test('created before the first dose: every slot', () {
      expect(generated(vitamin(created: DateTime(2026, 11, 13, 7))), [
        '08:00',
        '14:30',
        '20:00',
      ]);
    });

    test('created between doses: only later slots', () {
      expect(generated(vitamin(created: DateTime(2026, 11, 13, 15, 10))), [
        '20:00',
      ]);
    });

    test('created after the last dose: none on the creation day', () {
      expect(generated(vitamin(created: DateTime(2026, 11, 13, 21))), isEmpty);
    });

    test('created exactly at a slot (same minute, seconds later)', () {
      final created = DateTime(2026, 11, 13, 14, 30, 40, 500);
      expect(generated(vitamin(created: created)), ['14:30', '20:00']);
    });

    test('the following day has every slot', () {
      final created = DateTime(2026, 11, 13, 21);
      expect(generated(vitamin(created: created), DateTime(2026, 11, 14)), [
        '08:00',
        '14:30',
        '20:00',
      ]);
    });

    test('legacy medication without createdAt: every slot (unchanged)', () {
      expect(generated(vitamin()), ['08:00', '14:30', '20:00']);
    });

    test('UTC createdAt is compared as the same instant', () {
      final local = DateTime(2026, 11, 13, 15, 10);
      expect(generated(vitamin(created: local.toUtc())), ['20:00']);
    });
  });

  group('withoutPreCreationRecords', () {
    final medication = vitamin(created: DateTime(2026, 11, 13, 15, 10));

    test('drops unconfirmed pre-creation records, keeps taken ones', () {
      final kept = withoutPreCreationRecords(
        [
          saved('08:00', DoseStatus.missed),
          saved('14:30', DoseStatus.overdue),
          saved('14:30', DoseStatus.taken),
          saved('20:00', DoseStatus.missed),
        ],
        [medication],
      );
      expect(
        [
          for (final r in kept) '${slots([r]).single} ${r.status.name}',
        ],
        ['14:30 taken', '20:00 missed'],
      );
    });

    test('other, unknown and legacy medications are untouched', () {
      final records = [
        saved('08:00', DoseStatus.missed, medicationId: 'legacy'),
        saved('08:00', DoseStatus.missed, medicationId: 'unknown'),
      ];
      expect(
        withoutPreCreationRecords(records, [medication, vitamin(id: 'legacy')]),
        records,
      );
    });
  });

  group('StoredMedicationRepository keeps createdAt', () {
    late MemoryMedicationStore store;
    late StoredMedicationRepository repository;
    final created = DateTime(2026, 11, 13, 15, 10);

    setUp(() {
      store = MemoryMedicationStore();
      repository = StoredMedicationRepository(
        store,
        currentPatientId: () => patientId,
        now: () => created,
      );
    });

    Medication draft() => vitamin().copyWith(id: '', revision: 0);

    test('create stamps the device clock', () async {
      final medication = await repository.create(draft());
      expect(medication.createdAt, created);
      expect(store.records(patientId).single.createdAt, created);
    });

    test('edit, supply update, stock use and delete never change it', () async {
      var medication = await repository.create(draft());
      // The editor builds a NEW Medication without createdAt.
      final edited = Medication(
        id: medication.id,
        patientId: patientId,
        name: 'Edited fictional vitamin',
        doseAmount: 2,
        doseUnit: 'tablet',
        scheduledTimes: const ['09:00'],
        stockAmount: 30,
        refillThreshold: 7,
        unitsPerDose: 1,
        revision: medication.revision,
      );
      medication = await repository.update(edited);
      expect(medication.createdAt, created);
      medication = await repository.updateSupply(medication, 12);
      expect(medication.createdAt, created);
      final consumed = await repository.consumeStock(
        patientId: patientId,
        medicationId: medication.id,
        doseRecordId: doseIdFor(medication.id, day, '20:00'),
      );
      expect(consumed.medication.createdAt, created);
      medication = await repository.deactivate(consumed.medication);
      expect(medication.createdAt, created);
      expect(store.records(patientId).single.createdAt, created);
    });

    test('a legacy medication stays without createdAt after edits', () async {
      store.documents['legacy'] = vitamin(id: 'legacy').toMap();
      final legacy = store.records(patientId).single;
      expect(legacy.createdAt, isNull);
      final edited = await repository.update(legacy.copyWith(name: 'Renamed'));
      expect(edited.createdAt, isNull);
      expect(store.documents['legacy']!.containsKey('createdAt'), isFalse);
    });

    test('createdAt survives an export/restore round trip', () async {
      await repository.create(draft());
      final restored = MemoryMedicationStore.restore(store.export());
      expect(restored.records(patientId).single.createdAt, created);
    });
  });

  group('DoseProvider (Today, History, Insights, follow-ups)', () {
    late MemoryDoseStore store;
    late _RecordingFollowUps followUps;
    late DoseProvider provider;
    final medication = vitamin(created: DateTime(2026, 11, 13, 15, 10));

    Future<void> start({List<Medication>? medications}) async {
      provider = DoseProvider(
        StoredDoseRepository(store, currentPatientId: () => patientId),
        now: () => DateTime(2026, 11, 13, 15, 20),
        tickInterval: null,
        followUps: followUps,
      );
      provider.updateSession(
        patientId: patientId,
        medicationsLoaded: true,
        medications: medications ?? [medication],
      );
      await pumpEventQueue();
      await provider.evaluateStatuses();
      await pumpEventQueue();
    }

    setUp(() {
      store = MemoryDoseStore();
      followUps = _RecordingFollowUps();
    });
    tearDown(() => provider.dispose());

    test('Today shows only post-creation doses; nothing is saved', () async {
      await start();
      expect(slots(provider.todayDoses), ['20:00']);
      expect(provider.todayDoses.single.status, DoseStatus.scheduled);
      expect(provider.needsFollowUp, isEmpty);
      expect(provider.progress.total, 1);
      // No missed/overdue record was written for 08:00 or 14:30.
      expect(store.documents, isEmpty);
    });

    test('follow-ups only for eligible slots', () async {
      await start();
      final ids = [for (final f in followUps.syncs.last) f.dose.id];
      expect(ids, [
        doseIdFor('m1', day, '20:00'),
        doseIdFor('m1', DateTime(2026, 11, 14), '08:00'),
        doseIdFor('m1', DateTime(2026, 11, 14), '14:30'),
        doseIdFor('m1', DateTime(2026, 11, 14), '20:00'),
      ]);
    });

    test(
      'a slot inside its grace period at creation gets no follow-up',
      () async {
        // Created 14:40, now 14:45: the 14:30 dose would still be "not
        // overdue yet" (until 15:00) and used to get a follow-up at 15:00.
        provider = DoseProvider(
          StoredDoseRepository(store, currentPatientId: () => patientId),
          now: () => DateTime(2026, 11, 13, 14, 45),
          tickInterval: null,
          followUps: followUps,
        );
        provider.updateSession(
          patientId: patientId,
          medicationsLoaded: true,
          medications: [vitamin(created: DateTime(2026, 11, 13, 14, 40))],
        );
        await pumpEventQueue();
        final ids = [for (final f in followUps.syncs.last) f.dose.id];
        expect(ids, isNot(contains(doseIdFor('m1', day, '14:30'))));
        expect(ids.first, doseIdFor('m1', day, '20:00'));
      },
    );

    test('stored pre-creation missed/overdue records are excluded '
        'everywhere; a confirmed one is kept', () async {
      store
        ..seed(saved('08:00', DoseStatus.missed)) // invalid (older app)
        ..seed(saved('14:30', DoseStatus.taken)); // patient confirmed it
      await start();

      expect(slots(provider.todayDoses), ['14:30', '20:00']);
      expect(provider.history(HistoryPeriod.week).map((r) => r.status), [
        DoseStatus.taken,
      ]);
      final stats = const AdherenceCalculator().calculate(
        patientId: patientId,
        records: provider.insightRecords,
        period: AdherencePeriod.week,
        now: provider.now,
      );
      expect(stats.missedDoses, 0);
      expect(stats.takenDoses, 1);
      expect(stats.percentageRounded, 100);
      // Nothing was deleted or rewritten in storage.
      expect(
        store.record(doseIdFor('m1', day, '08:00'))!.status,
        DoseStatus.missed,
      );
      expect(
        store.record(doseIdFor('m1', day, '14:30'))!.status,
        DoseStatus.taken,
      );
    });

    test('records of a deleted medication still use its createdAt', () async {
      store.seed(saved('08:00', DoseStatus.missed));
      await start(medications: [medication.copyWith(isActive: false)]);
      expect(provider.history(HistoryPeriod.month), isEmpty);
      expect(provider.todayDoses, isEmpty);
    });

    test(
      'legacy medication: behaviour unchanged (all slots evaluated)',
      () async {
        await start(medications: [vitamin()]);
        expect(slots(provider.todayDoses), ['08:00', '14:30', '20:00']);
        expect(provider.todayDoses.first.status, DoseStatus.missed);
      },
    );

    test(
      'confirming an eligible dose saves one record and consumes once',
      () async {
        // Real medication repository: its immutable receipt makes the
        // deduction happen exactly once, even if consumption is retried.
        final medications = MemoryMedicationStore();
        final repository = StoredMedicationRepository(
          medications,
          currentPatientId: () => patientId,
          now: () => DateTime(2026, 11, 13, 15, 10),
        );
        final created = await repository.create(
          vitamin().copyWith(id: '', revision: 0),
        );
        provider = DoseProvider(
          StoredDoseRepository(store, currentPatientId: () => patientId),
          now: () => DateTime(2026, 11, 13, 20, 5),
          tickInterval: null,
          consumeStock:
              ({required medicationId, required doseRecordId}) async =>
                  (await repository.consumeStock(
                    patientId: patientId,
                    medicationId: medicationId,
                    doseRecordId: doseRecordId,
                  )).status,
        );
        provider.updateSession(
          patientId: patientId,
          medicationsLoaded: true,
          medications: [created],
        );
        await pumpEventQueue();
        expect(slots(provider.todayDoses), ['20:00']);
        final dose = provider.todayDoses.single;
        expect(await provider.confirm(dose), isNotNull);
        await pumpEventQueue();
        expect(await provider.confirm(dose), isNotNull); // repeat tap
        await pumpEventQueue();
        expect(store.documents.keys, [doseIdFor(created.id, day, '20:00')]);
        expect(medications.records(patientId).single.stockAmount, 29);
        expect(medications.receipts[created.id], {
          doseIdFor(created.id, day, '20:00'),
        });
      },
    );
  });

  test('doctor dashboard excludes the same pre-creation records', () async {
    final records = _DoctorRecords();
    final now = DateTime(2026, 11, 13, 20, 5);
    final dashboard = DoctorDashboardProvider(records, now: () => now);
    addTearDown(dashboard.dispose);
    final medication = vitamin(created: DateTime(2026, 11, 13, 15, 10));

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
      saved('08:00', DoseStatus.missed), // invalid: before creation
      saved('20:00', DoseStatus.taken),
    ]);
    records.medications.add([medication]);
    await pumpEventQueue();

    final data = dashboard.patients.single;
    expect(
      slots(
        data.doseRecords.toList()
          ..sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime)),
      ),
      ['20:00'],
    );
    expect(data.weeklyStats.missedDoses, 0);
    expect(data.weeklyStats.takenDoses, 1);
    expect(data.weeklyStats.percentageRounded, 100);
  });
}
