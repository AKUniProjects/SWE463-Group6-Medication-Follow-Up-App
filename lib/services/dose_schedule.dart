import '../models/dose_record.dart';
import '../models/medication.dart';
import 'dose_policy.dart';
import 'dose_status_service.dart';

/// Stable ID for one scheduled dose: `{medicationId}_{yyyyMMdd}_{HHmm}`,
/// for example `abc123_20261113_0800`.
///
/// [day] is the local calendar day and [time] is the medication's "HH:mm"
/// schedule string. The same inputs always give the same ID. The ID is also
/// the stock receipt ID for `MedicationProvider.consumeStock`, so it must
/// match Person 2's pattern `[A-Za-z0-9_-][A-Za-z0-9_.:-]{0,299}`.
String doseIdFor(String medicationId, DateTime day, String time) {
  final date =
      '${day.year.toString().padLeft(4, '0')}'
      '${_twoDigits(day.month)}${_twoDigits(day.day)}';
  return '${medicationId}_${date}_${time.replaceAll(':', '')}';
}

/// The doses [patientId] should take on [day] (a local calendar day), built
/// from the schedules of their active medications.
///
/// Every dose returned is `scheduled`. Saved records (taken, overdue,
/// missed) are combined in afterwards by [mergeWithSaved]. Nothing here
/// reads Firestore or the clock, so the result depends only on the inputs.
List<DoseRecord> scheduledDosesForDay({
  required String patientId,
  required List<Medication> medications,
  required DateTime day,
}) {
  final doses = <DoseRecord>[];
  for (final medication in medications) {
    // Inactive (deleted) medications and other patients' data never
    // produce doses.
    if (!medication.isActive || medication.patientId != patientId) continue;

    for (final time in medication.scheduledTimes) {
      final parts = parseDoseTime(time);
      if (parts == null) continue; // Person 2 validates; skip bad data safely.
      final scheduled = DateTime(
        day.year,
        day.month,
        day.day,
        parts.hour,
        parts.minute,
      );
      // FIX-02 / FIX-08: a slot before the medication existed, or before
      // THIS time was added to the schedule, is never a dose.
      final from = slotEligibleFrom(medication, time);
      if (from != null && scheduled.isBefore(from)) continue;

      doses.add(
        DoseRecord(
          id: doseIdFor(medication.id, day, time),
          medicationId: medication.id,
          patientId: patientId,
          medicationName: medication.name,
          scheduledTime: scheduled,
          status: DoseStatus.scheduled,
          doseAmount: medication.doseAmount,
          doseUnit: medication.doseUnit,
        ),
      );
    }
  }
  return doses;
}

/// FIX-08: first moment the daily [time] of [medication] can be a dose: the
/// later of its creation minute ([eligibleFrom]) and the minute [time] was
/// added by an edit (`timeAddedAt`). Times from creation have no entry and
/// keep the creation rule, so editing other times never changes them.
DateTime? slotEligibleFrom(Medication medication, String time) {
  final created = eligibleFrom(medication);
  // Malformed stored entry: the real start is unknown but not later than
  // the last schedule change, so start there (never fall back to creation,
  // which could revive an earlier slot). No schedule change known at all:
  // never eligible (cannot happen with the Firestore rules).
  final added = medication.unknownAddedTimes.contains(time)
      ? (medication.scheduleChangedAt?.toLocal() ?? DateTime(9999))
      : medication.timeAddedAt[time]?.toLocal();
  if (added == null) return created;
  final addedMinute = DateTime(
    added.year,
    added.month,
    added.day,
    added.hour,
    added.minute,
  );
  return created != null && created.isAfter(addedMinute)
      ? created
      : addedMinute;
}

/// First moment a dose of [medication] can be scheduled (FIX-02): its
/// creation time rounded DOWN to the minute, in local time. Schedules are
/// "HH:mm", so a medication created at 08:00:40 still has its 08:00 dose.
/// Null for legacy medications without `createdAt` (every slot eligible).
DateTime? eligibleFrom(Medication medication) {
  final created = medication.createdAt?.toLocal();
  if (created == null) return null;
  return DateTime(
    created.year,
    created.month,
    created.day,
    created.hour,
    created.minute,
  );
}

/// Removes saved records that are not real doses (FIX-02): unconfirmed
/// (scheduled, overdue or missed) records scheduled before their
/// medication's [eligibleFrom]. Such records can come from older app
/// versions. Taken records are ALWAYS kept, because the patient confirmed
/// them (and their stock receipt exists). Records whose medication is not in
/// [medications], or has no `createdAt`, are kept unchanged. Nothing is
/// deleted from Firestore.
List<DoseRecord> withoutPreCreationRecords(
  List<DoseRecord> records,
  List<Medication> medications,
) {
  final from = <String, DateTime>{
    for (final medication in medications)
      if (eligibleFrom(medication) case final DateTime start)
        medication.id: start,
  };
  if (from.isEmpty) return records;
  bool isRealDose(DoseRecord record) {
    if (record.status == DoseStatus.taken) return true;
    final start = from[record.medicationId];
    return start == null || !record.scheduledTime.isBefore(start);
  }

  return records.where(isRealDose).toList();
}

/// Combines [generated] doses with [saved] records from the same period.
///
/// - A saved record replaces the generated dose with the same ID, for
///   example because it is already taken.
/// - A saved record with no generated match is kept, because it is history
///   (the medication was deleted or its time changed afterwards).
/// - Records that belong to another patient are dropped.
///
/// The result is sorted by scheduled time, then by medication name.
List<DoseRecord> mergeWithSaved({
  required String patientId,
  required List<DoseRecord> generated,
  required List<DoseRecord> saved,
}) {
  final byId = <String, DoseRecord>{
    for (final dose in generated)
      if (dose.patientId == patientId) dose.id: dose,
  };
  for (final record in saved) {
    if (record.patientId == patientId) byId[record.id] = record;
  }

  return byId.values.toList()..sort((a, b) {
    final byTime = a.scheduledTime.compareTo(b.scheduledTime);
    return byTime != 0 ? byTime : a.medicationName.compareTo(b.medicationName);
  });
}

/// Parses "HH:mm" into hour and minute, or returns null if malformed.
/// Also used by the notification service (same times, same rule).
({int hour, int minute})? parseDoseTime(String time) {
  final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(time);
  if (match == null) return null;
  return (hour: int.parse(match.group(1)!), minute: int.parse(match.group(2)!));
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');

/// How many days (today included) the missed-dose backfill looks back
/// (FIX-03). Matches the 30-day window DoseProvider loads and the Monthly
/// statistics, so no extra Firestore reads are needed.
const backfillDays = 30;

/// First moment from which [medication]'s CURRENT schedule is known to be
/// valid (FIX-03): the later of its creation minute (FIX-02) and the minute
/// its daily times last changed. Null when unknown (no `scheduleChangedAt`,
/// i.e. saved before FIX-03): such medications are never backfilled, so no
/// history is invented from a schedule that may not have applied.
DateTime? knownScheduleFrom(Medication medication) {
  final changed = medication.scheduleChangedAt?.toLocal();
  if (changed == null) return null;
  final changedMinute = DateTime(
    changed.year,
    changed.month,
    changed.day,
    changed.hour,
    changed.minute,
  );
  final created = eligibleFrom(medication);
  return created != null && created.isAfter(changedMinute)
      ? created
      : changedMinute;
}

/// True if [dose] is still a slot that the backfill may record as missed for
/// [medication] as it is NOW: same patient, still active, the time is still
/// in its schedule, and the slot is not before [knownScheduleFrom]. Checked
/// again right before each write, so a medication edited, deleted or
/// reassigned meanwhile is never backfilled with stale data.
bool isBackfillEligible(DoseRecord dose, Medication? medication) {
  if (medication == null ||
      !medication.isActive ||
      medication.patientId != dose.patientId) {
    return false;
  }
  final from = knownScheduleFrom(medication);
  if (from == null || dose.scheduledTime.isBefore(from)) return false;
  final t = dose.scheduledTime;
  final time =
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
  final slotFrom = slotEligibleFrom(medication, time); // FIX-08
  return dose.id == doseIdFor(medication.id, t, time) &&
      medication.scheduledTimes.contains(time) &&
      (slotFrom == null || !dose.scheduledTime.isBefore(slotFrom));
}

/// FIX-03: past doses (before today) that were never saved and are already
/// `missed` under [policy] at [now]. Pure: no Firestore, no clock.
///
/// - Only active medications with a known schedule ([knownScheduleFrom]),
///   only the last [backfillDays] days, only slots at or after that moment.
/// - [savedIds]: every saved dose ID (any status, including filtered-out
///   ones). Saved doses are never re-created or overwritten.
/// - [context]: saved records plus today's doses. They are evaluated
///   together with the candidates, so "missed when the next dose is due"
///   also works across midnight (yesterday 23:00 vs today 01:00).
/// - Doses not missed yet (under 4 hours late, next dose not due) are left
///   out; a later run picks them up once the threshold passes.
///
/// Returns candidates oldest first, already marked `missed`.
List<DoseRecord> missedBackfill({
  required String patientId,
  required List<Medication> medications,
  required Set<String> savedIds,
  required List<DoseRecord> context,
  required DateTime now,
  DosePolicy policy = const DosePolicy(),
}) {
  final local = now.toLocal();
  final today = DateTime(local.year, local.month, local.day);
  final windowStart = DateTime(
    today.year,
    today.month,
    today.day - (backfillDays - 1),
  );
  final candidates = <DoseRecord>[];
  for (final medication in medications) {
    if (!medication.isActive || medication.patientId != patientId) continue;
    final from = knownScheduleFrom(medication);
    if (from == null || !from.isBefore(today)) continue;
    var day = DateTime(from.year, from.month, from.day);
    if (day.isBefore(windowStart)) day = windowStart;
    for (
      ;
      day.isBefore(today);
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      for (final dose in scheduledDosesForDay(
        patientId: patientId,
        medications: [medication],
        day: day,
      )) {
        if (dose.scheduledTime.isBefore(from) || savedIds.contains(dose.id)) {
          continue;
        }
        candidates.add(dose);
      }
    }
  }
  if (candidates.isEmpty) return const [];

  final ids = {for (final dose in candidates) dose.id};
  final missed = [
    for (final change in DoseStatusService(
      policy,
    ).changes([...candidates, ...context], now))
      if (ids.contains(change.id) && change.status == DoseStatus.missed) change,
  ]..sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
  return missed;
}
