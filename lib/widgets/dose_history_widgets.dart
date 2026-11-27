import 'package:flutter/material.dart';

import '../models/dose_record.dart';
import '../theme/app_theme.dart';
import 'dose_widgets.dart';

// Shared, read-only dose-history presentation (moved unchanged from the
// patient's 07 Dose History in FIX-05 so the doctor's read-only history
// looks the same). These widgets have no actions.

/// Splits newest-first records into one list per calendar day.
List<List<DoseRecord>> groupDosesByDay(List<DoseRecord> records) {
  final days = <List<DoseRecord>>[];
  for (final record in records) {
    final last = days.isEmpty ? null : days.last.first.scheduledTime;
    if (last != null && DateUtils.isSameDay(last, record.scheduledTime)) {
      days.last.add(record);
    } else {
      days.add([record]);
    }
  }
  return days;
}

/// "Today's doses", "Yesterday", or a date like "Sun, Nov 9".
String historyDayTitle(BuildContext context, DateTime day, DateTime now) {
  if (DateUtils.isSameDay(day, now)) return "Today's doses";
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  if (DateUtils.isSameDay(day, yesterday)) return 'Yesterday';
  return MaterialLocalizations.of(context).formatMediumDate(day);
}

/// One card: a title and its dose rows.
class HistoryCard extends StatelessWidget {
  const HistoryCard({
    required this.title,
    required this.records,
    required this.showDate,
    this.showScheduledTime = false,
    super.key,
  });

  final String title;
  final List<DoseRecord> records;
  final bool showDate;

  /// See [HistoryRow.showScheduledTime]. Off for the patient's History.
  final bool showScheduledTime;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.medium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            for (final record in records)
              HistoryRow(
                record: record,
                showDate: showDate,
                showScheduledTime: showScheduledTime,
              ),
          ],
        ),
      ),
    );
  }
}

/// "Vitamin D / 8:04 AM · Confirmed • Taken" (Week) or
/// "Vitamin D / Nov 9, 8:00 AM • Missed" (Month).
class HistoryRow extends StatelessWidget {
  const HistoryRow({
    required this.record,
    required this.showDate,
    this.showScheduledTime = false,
    super.key,
  });

  final DoseRecord record;
  final bool showDate;

  /// Doctor history (FIX-05): a Taken dose shows BOTH times on two lines,
  /// "Scheduled: 8:00 PM" and "Confirmed: 4:47 PM · Taken" (with the date
  /// in Month view). Other statuses and the patient's History (false) are
  /// unchanged.
  final bool showScheduledTime;

  @override
  Widget build(BuildContext context) {
    final taken = record.status == DoseStatus.taken;
    final confirmedAt = record.confirmedAt;
    if (showScheduledTime && taken && confirmedAt != null) {
      String when(DateTime time) {
        final clock = doseTimeLabel(context, time);
        return showDate
            ? '${MaterialLocalizations.of(context).formatShortMonthDay(time)}, '
                  '$clock'
            : clock;
      }

      return _row(context, taken, [
        Text('Scheduled: ${when(record.scheduledTime)}'),
        Text('Confirmed: ${when(confirmedAt)} · Taken'),
      ]);
    }
    // Taken shows WHEN it was confirmed; others show when it was due.
    final time = taken
        ? record.confirmedAt ?? record.scheduledTime
        : record.scheduledTime;
    final clock = doseTimeLabel(context, time);
    final label = DoseStatusChip.labelFor(record.status);
    final detail = showDate
        ? '${MaterialLocalizations.of(context).formatShortMonthDay(time)}, '
              '$clock • $label'
        : '$clock · ${taken ? 'Confirmed' : 'Not confirmed'} • $label';

    return _row(context, taken, [Text(detail)]);
  }

  Widget _row(BuildContext context, bool taken, List<Widget> details) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.small),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            taken ? Icons.check_circle_outline : Icons.warning_amber_rounded,
            color: DoseStatusChip.colorFor(record.status),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.medicationName,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                ...details,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
