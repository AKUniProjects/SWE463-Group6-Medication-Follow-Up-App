import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/dose_provider.dart';
import '../state/medication_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/dose_history_widgets.dart';
import '../widgets/medication_widgets.dart';

/// 07 Dose History: the patient's saved doses (taken, overdue, missed).
///
/// Week/Month switch the SAME screen in place (local `setState`), so no
/// duplicate History routes are pushed. Data comes from DoseProvider, so a
/// dose confirmed on Today appears here without restarting.
class DoseHistoryScreen extends StatefulWidget {
  const DoseHistoryScreen({this.onBackToToday, super.key});

  /// Switches the shell back to the Today tab.
  final VoidCallback? onBackToToday;

  @override
  State<DoseHistoryScreen> createState() => _DoseHistoryScreenState();
}

class _DoseHistoryScreenState extends State<DoseHistoryScreen> {
  HistoryPeriod _period = HistoryPeriod.week; // UI-only state

  void _show(HistoryPeriod period) => setState(() => _period = period);

  @override
  Widget build(BuildContext context) {
    final doses = context.watch<DoseProvider>();
    final records = doses.history(_period);
    final isWeek = _period == HistoryPeriod.week;
    // FIX-04: a failed medication list also blocks reliable history.
    final medications = context.watch<MedicationProvider?>();
    final error = doses.errorMessage ?? medications?.errorMessage;
    void retry() {
      if (doses.errorMessage != null) doses.retry();
      if (medications?.errorMessage != null) medications?.retry();
    }

    return Scaffold(
      appBar: AppBar(
        leading: widget.onBackToToday == null
            ? null
            : IconButton(
                tooltip: 'Back to Today',
                onPressed: widget.onBackToToday,
                icon: const Icon(Icons.arrow_back),
              ),
        title: const Text('Dose history'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.medium),
        children: [
          Text(
            'Your medication timeline',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.medium),
          SegmentedButton<HistoryPeriod>(
            segments: const [
              ButtonSegment(value: HistoryPeriod.week, label: Text('Week')),
              ButtonSegment(value: HistoryPeriod.month, label: Text('Month')),
            ],
            selected: {_period},
            onSelectionChanged: (selection) => _show(selection.first),
          ),
          const SizedBox(height: AppSpacing.medium),
          if (error != null)
            MessageCard(
              warning: true,
              message: error,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: retry, child: const Text('Retry')),
              ),
            ),
          // FIX-04: wait until medications AND saved records have loaded
          // (records before then are not yet filtered, FIX-02).
          if (!doses.isReady && error == null)
            const Padding(
              padding: EdgeInsets.all(AppSpacing.large),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (records.isEmpty && error == null)
            _EmptyHistory(onBackToToday: widget.onBackToToday)
          else if (records.isNotEmpty) ...[
            if (isWeek)
              for (final day in groupDosesByDay(records))
                HistoryCard(
                  title: historyDayTitle(
                    context,
                    day.first.scheduledTime,
                    doses.now,
                  ),
                  records: day,
                  showDate: false,
                )
            else
              HistoryCard(
                title: records.length == 1
                    ? '1 scheduled dose recorded'
                    : '${records.length} scheduled doses recorded',
                records: records,
                showDate: true,
              ),
            const SizedBox(height: AppSpacing.small),
            FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () =>
                  _show(isWeek ? HistoryPeriod.month : HistoryPeriod.week),
              child: Text(
                isWeek ? 'View monthly records' : 'View weekly records',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Phase 2 "Empty History" state.
class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory({this.onBackToToday});

  final VoidCallback? onBackToToday;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MessageCard(
          title: 'No history yet',
          message: 'Taken and missed dose records will appear here.',
        ),
        const SizedBox(height: AppSpacing.small),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: onBackToToday,
          child: const Text('Back to Today'),
        ),
      ],
    );
  }
}
