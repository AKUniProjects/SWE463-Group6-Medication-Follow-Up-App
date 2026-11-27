import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/dose_record.dart';
import '../models/medication.dart';
import '../services/dose_follow_ups.dart';
import '../services/dose_policy.dart';
import '../services/dose_repository.dart';
import '../services/dose_schedule.dart';
import '../services/dose_status_service.dart';
import '../services/medication_repository.dart'
    show ConsumptionStatus, MedicationException, MedicationError;

/// Person 2's stock deduction (`MedicationProvider.consumeStock`), passed in
/// so this provider does not depend on the whole MedicationProvider.
typedef ConsumeStock = Future<ConsumptionStatus> Function({
  required String medicationId,
  required String doseRecordId,
});

/// Week = last 7 days including today; Month = last 30 days.
enum HistoryPeriod { week, month }

/// "2 of 4 doses taken" for Today and 04b.
class DoseProgress {
  const DoseProgress({required this.taken, required this.total});

  final int taken;
  final int total;

  /// 0.0 to 1.0. No doses means 0 (no division by zero).
  double get fraction => total == 0 ? 0 : taken / total;
  int get percent => (fraction * 100).round();
}

/// Everything the Dose Confirmed screen (04b) shows. Built only AFTER the
/// save succeeded, so opening 04b never writes.
class DoseConfirmation {
  const DoseConfirmation({
    required this.record,
    required this.progress,
    this.wasAlreadyTaken = false,
    this.stockWarning,
  });

  final DoseRecord record;
  final DoseProgress progress;
  final bool wasAlreadyTaken;

  /// Completes with a warning when stock could not be deducted (the dose
  /// stays taken), or null. 04b opens BEFORE this finishes, so the patient
  /// does not wait for the second save.
  final Future<String?>? stockWarning;
}

/// Shared dose state for Today, History, 04b and notifications.
///
/// Session-scoped like the team's other providers: [updateSession] is
/// called by a ChangeNotifierProxyProvider whenever auth or medications
/// change. All reads and writes go through [DoseRepository].
class DoseProvider extends ChangeNotifier {
  DoseProvider(
    this.repository, {
    this.consumeStock,
    this.followUps,
    DateTime Function()? now,
    this.policy = const DosePolicy(),
    this.tickInterval = const Duration(minutes: 1),
  }) : _now = now ?? DateTime.now,
       _statusService = DoseStatusService(policy);

  final DoseRepository repository;
  final DosePolicy policy;

  /// Null in tests that do not check stock.
  final ConsumeStock? consumeStock;

  /// Feature #6 follow-up reminders (NotificationService). Null in tests
  /// that do not check them, and on platforms without notifications.
  final DoseFollowUpGateway? followUps;
  final DateTime Function() _now;

  /// How often statuses are re-checked while the app is open (null = never).
  final Duration? tickInterval;
  final DoseStatusService _statusService;

  String? _patientId;
  int _session = 0;
  bool _disposed = false;
  bool _evaluating = false;
  String _medicationsKey = '';
  List<Medication> _medications = const [];
  List<DoseRecord> _savedRaw = const []; // last 30 days, from Firestore
  // _savedRaw without pre-creation records (FIX-02). Every screen (Today,
  // History, Insights, follow-ups) and status saving read only this list.
  List<DoseRecord> _saved = const [];
  List<DoseRecord> _todayRaw = const []; // generated + saved statuses
  List<DoseRecord> _today = const []; // _todayRaw with current statuses
  StreamSubscription<List<DoseRecord>>? _subscription;
  DateTime? _subscribedDay;
  Timer? _ticker;
  final _pending = <String>{}; // dose IDs being confirmed
  final _stockRetry = <String, String>{}; // dose ID -> medication ID
  String _followUpKey = ''; // dose IDs last sent to the follow-up gateway

  /// True while the saved-record subscription is (re)loading: on first load,
  /// Retry and a new day. Does NOT by itself mean the data is unusable: see
  /// [isReady] (FIX-04).
  bool isLoading = false;

  // FIX-04: the first saved-record snapshot of this session has arrived
  // (an empty snapshot counts). Reset only when the session changes, so a
  // later Retry or new-day reload keeps the reliable data visible.
  bool _dosesLoaded = false;
  // FIX-04: the medication list for THIS patient has loaded (from
  // MedicationProvider, passed in by the ProxyProvider).
  bool _medicationsLoaded = false;

  /// FIX-04: both sources Today is built from (the medication list and the
  /// saved dose records) have loaded for the signed-in patient. Until then
  /// every derived getter is empty, nothing is written (statuses, backfill)
  /// and follow-ups are not touched, so a half-loaded state can never show
  /// a confirmed dose as overdue or "0 of N" progress.
  bool get isReady => _patientId != null && _dosesLoaded && _medicationsLoaded;

  /// Loading History/Today failed (shown with a Retry button).
  String? errorMessage;

  /// The last Taken attempt failed (the dose stays unconfirmed).
  String? confirmError;

  String? get patientId => _patientId;

  /// The provider's clock (fixed in tests), for "Today"/"Yesterday" labels.
  DateTime get now => _now();
  List<DoseRecord> get todayDoses => isReady ? _today : const [];

  /// Today's overdue doses ("1 unconfirmed dose needs your review").
  /// Only doses the patient can still fix with Mark as Taken: missed doses
  /// are final, so counting them would show a banner nobody can clear.
  List<DoseRecord> get needsReview => [
    for (final dose in todayDoses)
      if (dose.status == DoseStatus.overdue) dose,
  ];

  /// Today's overdue and missed doses: the Missed Follow-up page (#6) and
  /// its row in the notifications overlay.
  List<DoseRecord> get needsFollowUp => [
    for (final dose in todayDoses)
      if (dose.status == DoseStatus.overdue || dose.status == DoseStatus.missed)
        dose,
  ];

  /// Doses whose time has come but are not overdue yet ("Medication due"
  /// in the notifications overlay and the Due Reminder page).
  List<DoseRecord> get dueNow {
    final now = _now();
    return [
      for (final dose in todayDoses)
        if (dose.status == DoseStatus.scheduled &&
            !dose.scheduledTime.isAfter(now))
          dose,
    ];
  }

  bool isPending(String doseId) => _pending.contains(doseId);

  /// True while any dose is being saved: every Taken button is disabled,
  /// so a second 04b cannot open on top of the first.
  bool get isConfirming => _pending.isNotEmpty;

  DoseProgress get progress {
    final now = _now();
    final today = todayDoses;
    final counted = policy.countFutureDosesInToday
        ? today
        : today.where((d) => !d.scheduledTime.isAfter(now)).toList();
    return DoseProgress(
      taken: counted.where((d) => d.status == DoseStatus.taken).length,
      total: counted.length,
    );
  }

  /// Saved records (taken, overdue, missed) in [period], newest first.
  List<DoseRecord> history(HistoryPeriod period) {
    if (!isReady) return const [];
    final start = _dayOffset(_now(), period == HistoryPeriod.week ? -6 : -29);
    return _saved.where((r) => !r.scheduledTime.isBefore(start)).toList()
      ..sort((a, b) => b.scheduledTime.compareTo(a.scheduledTime));
  }

  /// Records for patient Insights (FIX-01): saved records of the last 30
  /// days, then today's doses with their current statuses. Passed to
  /// `AdherenceCalculator`, where the last copy of a dose ID wins, so today
  /// is counted once and with its live status. Same inputs as the doctor
  /// dashboard: saved history plus generated doses for TODAY only.
  List<DoseRecord> get insightRecords =>
      isReady ? [..._saved, ..._today] : const [];

  /// Called by the ProxyProvider during build: never notifies directly.
  ///
  /// [medicationsLoaded] (FIX-04): true only once [medications] is the
  /// loaded list of THIS patient (not a previous account's, not a loading
  /// or failed one). Required, so no caller can forget it.
  void updateSession({
    required String? patientId,
    required List<Medication> medications,
    required bool medicationsLoaded,
  }) {
    if (patientId != _patientId) {
      _startSession(patientId, medications);
      _medicationsLoaded = patientId != null && medicationsLoaded;
      return;
    }
    final becameReady =
        medicationsLoaded && !_medicationsLoaded && patientId != null;
    _medicationsLoaded = patientId != null && medicationsLoaded;
    final key = [
      for (final m in medications) '${m.id}:${m.revision}:${m.isActive}',
    ].join('|');
    if (key == _medicationsKey && !becameReady) return;
    _medicationsKey = key;
    _medications = medications;
    _saved = withoutPreCreationRecords(_savedRaw, medications);
    _rebuildToday();
    final session = _session;
    scheduleMicrotask(() {
      if (!_current(session)) return;
      _notify();
      _syncFollowUps(); // a new or edited medication changes the doses
      // A new or edited medication may have doses that are already late:
      // save their status now instead of waiting for the next minute.
      unawaited(evaluateStatuses());
    });
  }

  void _startSession(String? patientId, List<Medication> medications) {
    _patientId = patientId;
    final session = ++_session; // ignore results from the old account
    unawaited(_subscription?.cancel());
    _subscription = null;
    _ticker?.cancel();
    _ticker = null;
    _medications = medications;
    _medicationsKey = '';
    _savedRaw = const [];
    _saved = const [];
    _todayRaw = const [];
    _today = const [];
    _pending.clear();
    _stockRetry.clear();
    _followUpKey = '';
    errorMessage = null;
    confirmError = null;
    isLoading = patientId != null;
    _dosesLoaded = false; // FIX-04: new session, nothing reliable yet
    scheduleMicrotask(() {
      if (!_current(session)) return;
      if (patientId == null) {
        _notify();
        return;
      }
      retry();
      _startTicker();
    });
  }

  /// (Re)loads the last 30 days of saved records and keeps listening.
  void retry() {
    final uid = _patientId;
    if (uid == null || _disposed) return;
    final session = _session;
    unawaited(_subscription?.cancel());
    final today = _dayOffset(_now(), 0);
    _subscribedDay = today;
    isLoading = true;
    errorMessage = null;
    _rebuildToday();
    _notify();
    _subscription = repository
        .watchRange(uid, _dayOffset(today, -29), _dayOffset(today, 1))
        .listen(
          (records) {
            if (!_current(session)) return;
            _dosesLoaded = true; // an empty snapshot is a valid answer too
            _savedRaw = records;
            _saved = withoutPreCreationRecords(records, _medications);
            isLoading = false;
            errorMessage = null;
            _rebuildToday();
            _notify();
            _syncFollowUps();
            unawaited(evaluateStatuses());
          },
          onError: (Object error) {
            if (!_current(session)) return;
            isLoading = false;
            errorMessage = error is DoseException
                ? error.message
                : 'Could not load your doses. Check your connection and retry.';
            _notify();
          },
        );
  }

  /// Marks [dose] as taken. Returns what 04b shows, or null if it failed
  /// (then [confirmError] explains why and the dose stays unconfirmed).
  /// A second call while the first is still saving is ignored.
  Future<DoseConfirmation?> confirm(DoseRecord dose) async {
    if (!isReady || dose.patientId != _patientId || _pending.isNotEmpty) {
      return null; // FIX-04: not before today's data is reliable
    }
    // Missed can no longer be confirmed, even if the screen was not
    // refreshed yet when the button was tapped.
    _rebuildToday();
    final shown = _today.where((d) => d.id == dose.id).firstOrNull;
    if (shown?.status == DoseStatus.missed) {
      confirmError = const DoseException(DoseError.alreadyMissed).message;
      _notify();
      return null;
    }
    final session = _session;
    _pending.add(dose.id);
    confirmError = null;
    _notify();
    try {
      final result = await repository.confirm(dose, _now());
      if (!_current(session)) return null;
      // Show it immediately; the live stream delivers the same record.
      _savedRaw = [
        for (final r in _savedRaw)
          if (r.id != result.record.id) r,
        result.record,
      ];
      _saved = [
        for (final r in _saved)
          if (r.id != result.record.id) r,
        result.record,
      ];
      _rebuildToday();
      // Taken: no follow-up for this dose any more (also removes one that
      // Android already shows). Not awaited, and a failure is ignored.
      unawaited(
        followUps?.cancelFollowUp(result.record).catchError((Object _) {}),
      );
      _syncFollowUps();
      // Not awaited: 04b shows the stock result when it arrives.
      final warning = _deductStock(result.record, session);
      return DoseConfirmation(
        record: result.record,
        progress: progress,
        wasAlreadyTaken: result.status == ConfirmStatus.alreadyTaken,
        stockWarning: warning,
      );
    } on DoseException catch (error) {
      if (_current(session)) confirmError = error.message;
      return null;
    } catch (_) {
      if (_current(session)) {
        confirmError = const DoseException(DoseError.unavailable).message;
      }
      return null;
    } finally {
      if (_current(session)) {
        _pending.remove(dose.id);
        _notify();
      }
    }
  }

  /// Moves late doses to overdue/missed and retries stock deductions.
  /// Safe to call often: on start, on resume, every minute, after loads.
  Future<void> evaluateStatuses() async {
    // FIX-04: never save statuses or backfill from half-loaded data.
    if (!isReady || _evaluating || isLoading) return;
    if (_subscribedDay != _dayOffset(_now(), 0)) {
      retry(); // a new day started: reload the 30-day window
      return;
    }
    final session = _session;
    _evaluating = true;
    try {
      final todayStart = _dayOffset(_now(), 0);
      // Raw statuses: _today already SHOWS the new status, so comparing
      // against it would find nothing to save.
      final candidates = [
        ..._todayRaw,
        // Earlier days: saved overdue doses can still become missed.
        ..._saved.where((r) => r.scheduledTime.isBefore(todayStart)),
      ];
      for (final change in _statusService.changes(candidates, _now())) {
        if (!_current(session)) return;
        try {
          // The repository re-reads the saved status, so a dose taken
          // meanwhile is never overwritten.
          await repository.markStatus(change, change.status);
        } on DoseException {
          // Not saved now; the next check tries again.
        }
      }
      if (!_current(session)) return;
      await _backfillMissed(session);
      if (!_current(session)) return;
      await _retryStock(session);
    } finally {
      _evaluating = false;
    }
  }

  /// FIX-03: records past doses (last 30 days) that were never saved and
  /// are already missed under the policy, e.g. days the app was not opened.
  ///
  /// Runs on every [evaluateStatuses] (load, resume, minute ticker, new
  /// day, medication change): computing the list is cheap and saved doses
  /// are skipped, so repeated runs write nothing, and a dose whose 4-hour
  /// threshold passes later today is picked up by the next run.
  ///
  /// Safeguards: only the signed-in patient's session ([session] and the
  /// repository's own check); eligibility re-checked against the CURRENT
  /// medication right before each write; each write is the existing
  /// [DoseRepository.markStatus] transaction, which never overwrites a
  /// taken or missed dose. Missed doses never deduct stock and never
  /// schedule notifications. Stops at the first connection error; the next
  /// run continues where it left off.
  Future<void> _backfillMissed(int session) async {
    final uid = _patientId;
    if (uid == null) return;
    final missed = missedBackfill(
      patientId: uid,
      medications: _medications,
      savedIds: {for (final r in _savedRaw) r.id},
      context: [..._saved, ..._todayRaw],
      now: _now(),
      policy: policy,
    );
    for (final dose in missed) {
      if (!_current(session) || _patientId != uid) return;
      final medication = _medications
          .where((m) => m.id == dose.medicationId)
          .firstOrNull;
      if (!isBackfillEligible(dose, medication)) continue; // edited/deleted
      if (_savedRaw.any((r) => r.id == dose.id)) continue; // saved meanwhile
      try {
        await repository.markStatus(dose, DoseStatus.missed);
      } on DoseException catch (error) {
        if (error.code == DoseError.unavailable ||
            error.code == DoseError.signedOut ||
            error.code == DoseError.forbidden) {
          return; // offline or session ended: retry on a later run
        }
      }
    }
  }

  /// Returns a warning for 04b, or null if stock was deducted (or unknown
  /// to this provider in tests).
  Future<String?> _deductStock(DoseRecord record, int session) async {
    final consume = consumeStock;
    if (consume == null) return null;
    try {
      final status = await consume(
        medicationId: record.medicationId,
        doseRecordId: record.id,
      );
      if (!_current(session)) return null;
      _stockRetry.remove(record.id);
      return switch (status) {
        ConsumptionStatus.insufficientStock =>
          'Your supply looks empty. Update it in Refills.',
        ConsumptionStatus.unknownConsumption =>
          'Stock not updated: set units per dose for this medication.',
        ConsumptionStatus.consumed || ConsumptionStatus.alreadyConsumed => null,
      };
    } on MedicationException catch (error) {
      if (!_current(session)) return null;
      if (error.code == MedicationError.unavailable ||
          error.code == MedicationError.conflict) {
        _stockRetry[record.id] = record.medicationId;
        return 'Dose saved. Stock will be updated when the connection returns.';
      }
      return error.message; // for example the medication was deleted
    } catch (_) {
      if (!_current(session)) return null; // signed out meanwhile
      _stockRetry[record.id] = record.medicationId; // e.g. offline
      return 'Dose saved. Stock will be updated when the connection returns.';
    }
  }

  Future<void> _retryStock(int session) async {
    final consume = consumeStock;
    if (consume == null) return;
    for (final entry in Map.of(_stockRetry).entries) {
      if (!_current(session)) return;
      try {
        // Same dose ID, so Person 2's receipt prevents a double deduction.
        await consume(medicationId: entry.value, doseRecordId: entry.key);
        _stockRetry.remove(entry.key);
      } on MedicationException catch (error) {
        if (!_current(session)) return;
        if (error.code != MedicationError.unavailable &&
            error.code != MedicationError.conflict) {
          _stockRetry.remove(entry.key); // permanent ownership/missing error
        }
      } catch (_) {
        // Still offline: keep it for the next check.
      }
    }
  }

  void _rebuildToday() {
    final uid = _patientId;
    if (uid == null) {
      _todayRaw = const [];
      _today = const [];
      return;
    }
    final now = _now();
    final start = _dayOffset(now, 0);
    final end = _dayOffset(now, 1);
    final merged = mergeWithSaved(
      patientId: uid,
      generated: scheduledDosesForDay(
        patientId: uid,
        medications: _medications,
        day: now,
      ),
      saved: _saved
          .where(
            (r) =>
                !r.scheduledTime.isBefore(start) &&
                r.scheduledTime.isBefore(end),
          )
          .toList(),
    );
    // Show the status the rules give RIGHT NOW, even before it is saved,
    // so a late dose never shows "Upcoming" with a Taken button.
    _todayRaw = merged;
    final current = {
      for (final dose in _statusService.changes(merged, now)) dose.id: dose,
    };
    _today = [for (final dose in merged) current[dose.id] ?? dose];
  }

  /// Feature #6: one follow-up reminder for every dose of today and
  /// tomorrow that is still unconfirmed, due at the
  /// moment it becomes overdue (`policy.overdueAfter`). Android shows it
  /// even if the app is closed. Tomorrow is included so a day without
  /// opening the app still gets follow-ups.
  ///
  /// The gateway is called only when the list of doses changed, so the
  /// minute ticker and repeated evaluations never reschedule anything.
  void _syncFollowUps() {
    final gateway = followUps;
    final uid = _patientId;
    // FIX-04: with the medication list still loading, the wanted list would
    // be empty and every pending follow-up would be cancelled.
    if (gateway == null || uid == null || isLoading || !isReady) return;
    final now = _now();
    final todayStatuses = {for (final dose in _today) dose.id: dose.status};
    final wanted = [
      for (final day in [now, _dayOffset(now, 1)])
        for (final dose in scheduledDosesForDay(
          patientId: uid,
          medications: _medications,
          day: day,
        ))
          if (todayStatuses[dose.id] != DoseStatus.taken &&
              todayStatuses[dose.id] != DoseStatus.missed)
            FollowUp(
              dose,
              dose.scheduledTime.add(policy.overdueAfter),
              retainOnly: !dose.scheduledTime
                  .add(policy.overdueAfter)
                  .isAfter(now),
            ),
    ];
    final key = [
      for (final f in wanted) '${f.dose.id}@${f.at.millisecondsSinceEpoch}',
    ].join('|');
    if (key == _followUpKey) return;
    _followUpKey = key;
    unawaited(
      gateway.syncFollowUps(uid, wanted).catchError((Object _) {
        // Never blocks dose tracking; the next change tries again.
        _followUpKey = '';
      }),
    );
  }

  void _startTicker() {
    final interval = tickInterval;
    if (interval == null) return; // tests call evaluateStatuses() directly
    _ticker = Timer.periodic(interval, (_) {
      _rebuildToday();
      _notify();
      unawaited(evaluateStatuses());
    });
  }

  /// Midnight of [day] plus [days] (DST-safe: built from the date parts).
  static DateTime _dayOffset(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);

  bool _current(int session) => !_disposed && session == _session;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session++;
    _ticker?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
