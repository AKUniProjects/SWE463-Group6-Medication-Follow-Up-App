class Medication {
  const Medication({
    required this.id,
    required this.patientId,
    required this.name,
    required this.doseAmount,
    required this.doseUnit,
    required this.scheduledTimes,
    required this.stockAmount,
    required this.refillThreshold,
    this.isActive = true,
    this.stockUnit = 'unit',
    this.unitsPerDose,
    this.revision = 0,
    this.createdAt,
    this.scheduleChangedAt,
    this.timeAddedAt = const {},
    this.unknownAddedTimes = const {},
  });

  final String id;
  final String patientId;
  final String name;
  final double doseAmount;
  final String doseUnit;
  final List<String> scheduledTimes;
  final int stockAmount;
  final int refillThreshold;
  final bool isActive;

  /// Counted supply units, independent of the prescribed dosage unit.
  final String stockUnit;

  /// Whole stock units consumed per scheduled dose; null means unknown.
  final int? unitsPerDose;
  final int revision;

  /// When the medication was created, from the device clock (FIX-02).
  /// Scheduled slots before this minute are never generated or evaluated.
  /// Null for legacy medications created before FIX-02: every slot stays
  /// eligible. Set once by the repository; edits never change it.
  final DateTime? createdAt;

  /// When the CURRENT [scheduledTimes] took effect, from the device clock
  /// (FIX-03): set on create and whenever the daily times actually change.
  /// History before it is unknown (the old times were overwritten), so the
  /// missed-dose backfill never reconstructs slots before this moment.
  /// Null for medications saved before FIX-03: no backfill at all.
  final DateTime? scheduleChangedAt;

  /// FIX-08: when each daily time ADDED BY AN EDIT took effect ("HH:mm" ->
  /// moment). Times from creation are not listed (they follow [createdAt]).
  /// A slot earlier than its entry is never a dose on that day. Kept times
  /// keep their entry; removed times lose it. Empty for medications that
  /// were never given a new time (and for all pre-FIX-08 documents).
  final Map<String, DateTime> timeAddedAt;

  /// FIX-08: scheduled times whose stored `timeAddedAt` entry exists but is
  /// MALFORMED (or the whole field is not a map). Their start is unknown, so
  /// they must never fall back to [createdAt] (that could make an earlier
  /// slot eligible): they start at [scheduleChangedAt] instead, see
  /// `slotEligibleFrom`. Read-only: never written back.
  final Set<String> unknownAddedTimes;

  bool get isLowStock => stockAmount <= refillThreshold;
  double? get estimatedDays =>
      unitsPerDose == null || unitsPerDose! <= 0 || scheduledTimes.isEmpty
      ? null
      : stockAmount / (unitsPerDose! * scheduledTimes.length);

  Medication copyWith({
    String? id,
    String? patientId,
    String? name,
    double? doseAmount,
    String? doseUnit,
    List<String>? scheduledTimes,
    int? stockAmount,
    int? refillThreshold,
    bool? isActive,
    String? stockUnit,
    int? unitsPerDose,
    bool clearUnitsPerDose = false,
    int? revision,
    DateTime? createdAt,
    bool clearCreatedAt = false,
    DateTime? scheduleChangedAt,
    bool clearScheduleChangedAt = false,
    Map<String, DateTime>? timeAddedAt,
  }) => Medication(
    id: id ?? this.id,
    patientId: patientId ?? this.patientId,
    name: name ?? this.name,
    doseAmount: doseAmount ?? this.doseAmount,
    doseUnit: doseUnit ?? this.doseUnit,
    scheduledTimes: List.unmodifiable(scheduledTimes ?? this.scheduledTimes),
    stockAmount: stockAmount ?? this.stockAmount,
    refillThreshold: refillThreshold ?? this.refillThreshold,
    isActive: isActive ?? this.isActive,
    stockUnit: stockUnit ?? this.stockUnit,
    unitsPerDose: clearUnitsPerDose ? null : unitsPerDose ?? this.unitsPerDose,
    revision: revision ?? this.revision,
    createdAt: clearCreatedAt ? null : createdAt ?? this.createdAt,
    scheduleChangedAt: clearScheduleChangedAt
        ? null
        : scheduleChangedAt ?? this.scheduleChangedAt,
    timeAddedAt: Map.unmodifiable(timeAddedAt ?? this.timeAddedAt),
    unknownAddedTimes: unknownAddedTimes,
  );

  Map<String, dynamic> toMap() => {
    'patientId': patientId,
    'name': name,
    'doseAmount': doseAmount,
    'doseUnit': doseUnit,
    'scheduledTimes': scheduledTimes,
    'stockAmount': stockAmount,
    'refillThreshold': refillThreshold,
    'isActive': isActive,
    'stockUnit': stockUnit,
    'unitsPerDose': unitsPerDose,
    'revision': revision,
    // Omitted when unknown, so legacy documents keep their exact fields.
    if (createdAt != null) 'createdAt': createdAt,
    if (scheduleChangedAt != null) 'scheduleChangedAt': scheduleChangedAt,
    // FIX-08: only when non-empty, so unchanged documents keep their fields.
    if (timeAddedAt.isNotEmpty) 'timeAddedAt': timeAddedAt,
  };

  factory Medication.fromMap(String id, Map<String, dynamic> data) =>
      Medication(
        id: id,
        patientId: data['patientId'] as String,
        name: data['name'] as String,
        doseAmount: (data['doseAmount'] as num).toDouble(),
        doseUnit: data['doseUnit'] as String,
        scheduledTimes: List<String>.unmodifiable(
          data['scheduledTimes'] as List,
        ),
        stockAmount: data['stockAmount'] as int,
        refillThreshold: data['refillThreshold'] as int,
        isActive: data['isActive'] as bool,
        stockUnit: data['stockUnit'] as String? ?? 'unit',
        unitsPerDose: data['unitsPerDose'] as int?,
        revision: data['revision'] as int? ?? 0,
        // Firestore stores convert Timestamps to DateTime before this.
        createdAt: data['createdAt'] as DateTime?,
        scheduleChangedAt: data['scheduleChangedAt'] as DateTime?,
        timeAddedAt: parseTimeAddedAt(data['timeAddedAt']),
        unknownAddedTimes: malformedAddedTimes(
          data['timeAddedAt'],
          List<String>.from(data['scheduledTimes'] as List),
        ),
      );

  /// FIX-08: scheduled times whose `timeAddedAt` entry is present but not a
  /// valid DateTime; every scheduled time if the field exists but is not a
  /// map. Absent field or valid entries: none.
  static Set<String> malformedAddedTimes(Object? raw, List<String> times) {
    if (raw == null) return const {};
    if (raw is! Map) return Set.unmodifiable(times);
    return Set.unmodifiable({
      for (final time in times)
        if (raw.containsKey(time) && raw[time] is! DateTime) time,
    });
  }

  /// FIX-08: reads `timeAddedAt` defensively. Only "HH:mm" keys with
  /// DateTime values are kept (stores convert Timestamps first); anything
  /// malformed is ignored, so a bad entry can never crash the app or make
  /// a slot eligible EARLIER (an ignored entry falls back to [createdAt],
  /// the behaviour before FIX-08).
  static Map<String, DateTime> parseTimeAddedAt(Object? raw) {
    if (raw is! Map) return const {};
    final valid = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
    return Map.unmodifiable({
      for (final entry in raw.entries)
        if (entry.key is String &&
            valid.hasMatch(entry.key as String) &&
            entry.value is DateTime)
          entry.key as String: entry.value as DateTime,
    });
  }
}
