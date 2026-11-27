import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/dose_record.dart';
import '../services/adherence_calculator.dart';
import '../models/adherence_stats.dart';
import '../state/doctor_dashboard_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/dose_history_widgets.dart';
import '../widgets/medication_widgets.dart';
import 'patient_details_screen.dart';

/// Opens [patientId]'s read-only history (from Patient Details, a schedule
/// card, or the dashboard's missed/overdue chip).
Future<void> openDoctorPatientHistory(
  BuildContext context, {
  required String patientId,
  required String patientName,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => DoctorPatientHistoryScreen(
      patientId: patientId,
      patientName: patientName,
    ),
  ),
);

/// Prototype "Doctor Patient History" (FIX-05): one linked patient's dose
/// records, READ-ONLY, grouped by day with the patient History's widgets.
///
/// Week = last 7 days, Month = last 30 days (same periods as Insights and
/// the dashboard); switching filters the SAME patient in place (local
/// state). Upcoming doses are not history and are left out. Live, and
/// cleared as soon as the link is revoked ([DoctorPatientGate]).
class DoctorPatientHistoryScreen extends StatefulWidget {
  const DoctorPatientHistoryScreen({
    required this.patientId,
    required this.patientName,
    super.key,
  });

  final String patientId;
  final String patientName;

  @override
  State<DoctorPatientHistoryScreen> createState() =>
      _DoctorPatientHistoryScreenState();
}

class _DoctorPatientHistoryScreenState
    extends State<DoctorPatientHistoryScreen> {
  AdherencePeriod _period = AdherencePeriod.week; // UI-only state

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Dose history')),
      body: DoctorPatientGate(
        patientId: widget.patientId,
        builder: (context, data) => _history(context, data),
      ),
    );
  }

  Widget _history(BuildContext context, DoctorPatientData data) {
    final now = context.read<DoctorDashboardProvider>().now;
    final start = AdherenceCalculator.periodStart(now, _period);
    final end = AdherenceCalculator.periodEnd(now);
    final records = [
      for (final dose in data.doseRecords)
        if (dose.status != DoseStatus.scheduled &&
            !dose.scheduledTime.toLocal().isBefore(start) &&
            dose.scheduledTime.toLocal().isBefore(end))
          dose,
    ]..sort((a, b) => b.scheduledTime.compareTo(a.scheduledTime));
    final isWeek = _period == AdherencePeriod.week;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.medium),
      children: [
        Text(
          data.patientName,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(color: AppColors.navy, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'Doctor view · read-only',
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: AppSpacing.medium),
        SegmentedButton<AdherencePeriod>(
          segments: const [
            ButtonSegment(value: AdherencePeriod.week, label: Text('Week')),
            ButtonSegment(value: AdherencePeriod.month, label: Text('Month')),
          ],
          selected: {_period},
          onSelectionChanged: (selection) =>
              setState(() => _period = selection.first),
        ),
        const SizedBox(height: AppSpacing.medium),
        if (records.isEmpty)
          MessageCard(
            title: 'No dose records in this period',
            message: isWeek
                ? 'Taken, overdue and missed doses of the last 7 days '
                      'appear here.'
                : 'Taken, overdue and missed doses of the last 30 days '
                      'appear here.',
          )
        else if (isWeek)
          for (final day in groupDosesByDay(records))
            HistoryCard(
              title: historyDayTitle(context, day.first.scheduledTime, now),
              records: day,
              showDate: false,
              showScheduledTime: true,
            )
        else
          HistoryCard(
            title: records.length == 1
                ? '1 scheduled dose recorded'
                : '${records.length} scheduled doses recorded',
            records: records,
            showDate: true,
            showScheduledTime: true,
          ),
      ],
    );
  }
}
