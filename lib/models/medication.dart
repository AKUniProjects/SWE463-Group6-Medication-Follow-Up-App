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
      );
}
