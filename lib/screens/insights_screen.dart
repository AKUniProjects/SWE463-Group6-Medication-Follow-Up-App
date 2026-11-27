import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/adherence_stats.dart';
import '../services/adherence_calculator.dart';
import '../state/dose_provider.dart';
import '../state/medication_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/adherence_widgets.dart';
import '../widgets/medication_widgets.dart';

/// 08 Adherence Statistics ("Your insights"), FIX-01.
///
/// Uses the SAME [AdherenceCalculator] and policy as the doctor dashboard on
/// the patient's own records from [DoseProvider], so both views agree.
/// Weekly/Monthly is local UI state: switching rebuilds in place and never
/// pushes a route. Nothing here reads or writes Firestore directly.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({this.onBackToToday, super.key});

  /// Switches the shell back to the Today tab (empty state button).
  final VoidCallback? onBackToToday;

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  AdherencePeriod _period = AdherencePeriod.week; // UI-only state

  @override
  Widget build(BuildContext context) {
    final doses = context.watch<DoseProvider>();
    final text = Theme.of(context).textTheme;
    final isWeek = _period == AdherencePeriod.week;

    // FIX-04: statistics need the medication list too (today's doses and
    // the FIX-02 filter come from it).
    final medications = context.watch<MedicationProvider?>();
    final error = doses.errorMessage ?? medications?.errorMessage;

    final List<Widget> content;
    if (error != null) {
      // Never show stale or invented statistics after a failed load.
      content = [
        MessageCard(
          warning: true,
          title: 'Insights could not load',
          message: error,
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                if (doses.errorMessage != null) doses.retry();
                if (medications?.errorMessage != null) medications?.retry();
              },
              child: const Text('Retry'),
            ),
          ),
        ),
      ];
    } else if (!doses.isReady) {
      content = const [
        Padding(
          padding: EdgeInsets.all(AppSpacing.large),
          child: Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Loading insights',
            ),
          ),
        ),
      ];
    } else {
      final patientId = doses.patientId;
      final stats = patientId == null
          ? null
          : AdherenceCalculator(policy: doses.policy).calculate(
              patientId: patientId,
              records: doses.insightRecords,
              period: _period,
              now: doses.now,
            );
      content = stats == null || !stats.hasRecords
          ? [_EmptyInsights(onBackToToday: widget.onBackToToday)]
          : [
              AdherenceProgressCard(
                title: isWeek ? 'Weekly adherence' : 'Monthly adherence',
                stats: stats,
                neutralIconAtZero: true,
              ),
              const SizedBox(height: AppSpacing.large),
              Text(
                'Confirmation trend',
                style: text.titleMedium?.copyWith(
                  color: AppColors.navy,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.small + 4),
              AdherenceTrendChart(
                days: stats.days,
                period: _period,
                barColor: AppColors.primary,
              ),
              const SizedBox(height: AppSpacing.medium),
              Row(
                children: [
                  Expanded(
                    child: _CountCard(
                      count: stats.takenDoses,
                      label: 'Confirmed',
                      background: AppColors.mint,
                      foreground: AppColors.teal,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.small),
                  Expanded(
                    child: _CountCard(
                      count: stats.missedDoses,
                      label: 'Missed',
                      background: AppColors.rose,
                      foreground: AppColors.red,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.small),
                  Expanded(
                    child: _CountCard(
                      count: stats.overdueDoses,
                      label: 'Overdue',
                      background: AppColors.cream,
                      foreground: AppColors.amber,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.medium),
              Text(
                'Adherence describes recorded confirmations, '
                'not a medical diagnosis.',
                style: text.bodySmall?.copyWith(color: AppColors.muted),
              ),
            ];
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Your insights')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          // Phone layout stays readable on tablets and wide browser windows.
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.medium),
            children: [
              Text('Every confirmed dose counts', style: text.bodyMedium),
              const SizedBox(height: AppSpacing.medium),
              SegmentedButton<AdherencePeriod>(
                segments: const [
                  ButtonSegment(
                    value: AdherencePeriod.week,
                    label: Text('Weekly'),
                  ),
                  ButtonSegment(
                    value: AdherencePeriod.month,
                    label: Text('Monthly'),
                  ),
                ],
                selected: {_period},
                onSelectionChanged: (selection) =>
                    setState(() => _period = selection.first),
              ),
              const SizedBox(height: AppSpacing.medium),
              ...content,
            ],
          ),
        ),
      ),
    );
  }
}

class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.count,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final int count;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: '$count $label',
    child: ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.medium),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              child: Text(
                '$count',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: AppColors.navy,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: foreground),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Approved "Insights are coming" state; no percentage is shown.
class _EmptyInsights extends StatelessWidget {
  const _EmptyInsights({this.onBackToToday});

  final VoidCallback? onBackToToday;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          color: AppColors.tint,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.medication_outlined,
                  color: AppColors.primary,
                  size: 32,
                ),
                const SizedBox(height: AppSpacing.small),
                Text(
                  'Insights are coming',
                  style: text.titleLarge?.copyWith(
                    color: AppColors.navy,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Your weekly and monthly trends appear as doses are '
                  'recorded.',
                  style: text.bodyMedium?.copyWith(color: AppColors.muted),
                ),
              ],
            ),
          ),
        ),
        if (onBackToToday != null) ...[
          const SizedBox(height: AppSpacing.medium),
          FilledButton(
            onPressed: onBackToToday,
            child: const Text('Back to Today'),
          ),
        ],
      ],
    );
  }
}
