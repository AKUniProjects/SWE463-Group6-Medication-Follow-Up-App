import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/adherence_stats.dart';
import '../models/doctor_link.dart';
import '../state/doctor_link_provider.dart';
import '../models/dose_record.dart';
import '../state/doctor_dashboard_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/adherence_widgets.dart';
import '../widgets/dose_widgets.dart';
import '../widgets/medication_widgets.dart';
import 'doctor_patient_history_screen.dart';

/// 11 / 11b Patient Details: a linked patient's records, READ-ONLY (FIX-05).
///
/// Live: looks the patient up in [DoctorDashboardProvider] by [patientId]
/// on every rebuild (no extra Firestore subscriptions), so dose
/// confirmations, medication changes and backfilled records appear at once,
/// and a revoked link removes the records immediately. There are no
/// editing, confirmation, stock or refill controls.
class PatientDetailsScreen extends StatelessWidget {
  const PatientDetailsScreen({
    required this.patientId,
    required this.patientName,
    super.key,
  });

  final String patientId;

  /// Shown while loading and when access is removed (never any records).
  final String patientName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Patient Details')),
      body: DoctorPatientGate(
        patientId: patientId,
        builder: (context, data) => _Details(data: data),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.data});

  final DoctorPatientData data;

  void _openHistory(BuildContext context) => openDoctorPatientHistory(
    context,
    patientId: data.patientId,
    patientName: data.patientName,
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final week = data.weeklyStats;
    final now = context.read<DoctorDashboardProvider>().now;
    final today =
        [
          for (final dose in data.doseRecords)
            if (DateUtils.isSameDay(dose.scheduledTime.toLocal(), now)) dose,
        ]..sort((a, b) {
          final byTime = a.scheduledTime.compareTo(b.scheduledTime);
          return byTime != 0
              ? byTime
              : a.medicationName.compareTo(b.medicationName);
        });
    final hasActiveMedications = data.activeMedications.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.medium),
      children: [
        Text(
          '${data.patientName} • Read-only doctor view',
          style: text.bodyMedium?.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: AppSpacing.medium),
        AdherenceProgressCard(
          title: '${data.patientName} • this week',
          stats: week,
        ),
        const SizedBox(height: AppSpacing.large),
        Text(
          'Medication schedule',
          style: text.titleMedium?.copyWith(
            color: AppColors.navy,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpacing.small),
        if (!hasActiveMedications)
          const MessageCard(message: 'No active medications.')
        else if (today.isEmpty)
          const MessageCard(message: 'No doses scheduled today.')
        else
          for (final dose in today)
            _ScheduledDoseCard(dose: dose, onTap: () => _openHistory(context)),
        const SizedBox(height: AppSpacing.small),
        _FollowUpCard(stats: week),
        const SizedBox(height: AppSpacing.medium),
        FilledButton.tonal(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.tint,
            foregroundColor: AppColors.primary,
          ),
          onPressed: () => _openHistory(context),
          child: const Text('View dose history'),
        ),
        const SizedBox(height: AppSpacing.small),
        FilledButton.tonal(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.tint,
            foregroundColor: AppColors.primary,
          ),
          onPressed: () => backToDoctorDashboard(context),
          child: const Text('Back to dashboard'),
        ),
        if (data.link case final DoctorLink link) ...[
          const SizedBox(height: AppSpacing.large),
          _RevokeLinkButton(link: link, patientName: data.patientName),
        ],
      ],
    );
  }
}

/// FIX-06: doctor-side "Revoke link" with confirmation. Revokes only this
/// doctor's active link to this patient (Firestore rules enforce it); no
/// medication, dose or stock record is touched.
class _RevokeLinkButton extends StatefulWidget {
  const _RevokeLinkButton({required this.link, required this.patientName});

  final DoctorLink link;
  final String patientName;

  @override
  State<_RevokeLinkButton> createState() => _RevokeLinkButtonState();
}

class _RevokeLinkButtonState extends State<_RevokeLinkButton> {
  bool _pending = false;

  Future<bool> _confirm() async {
    final name = widget.patientName;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        // Whole dialog scrolls on small screens with large text.
        scrollable: true,
        title: Text('Revoke link with $name?'),
        content: Text(
          'You will lose access to $name\'s medication schedule, dose '
          'history and adherence.\n\n'
          'Their medications and dose records are not deleted. $name can '
          'link with you again later using a new code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.red),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Revoke link'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _revoke() async {
    if (_pending || !await _confirm() || !mounted) return;
    final links = context.read<DoctorLinkProvider>();
    final dashboard = context.read<DoctorDashboardProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _pending = true);
    final outcome = await links.revokeLinkAsDoctor(widget.link);
    if (!mounted) return;
    setState(() => _pending = false);
    switch (outcome) {
      case DoctorRevokeOutcome.revoked:
      case DoctorRevokeOutcome.alreadyRevoked:
        // Drop cached records/subscriptions now; late snapshots of this
        // consent cannot bring them back.
        dashboard.forgetPatient(widget.link);
        navigator.popUntil((route) => route.isFirst);
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              outcome == DoctorRevokeOutcome.revoked
                  ? 'Link with ${widget.patientName} revoked.'
                  : 'This link was already revoked.',
            ),
          ),
        );
      case DoctorRevokeOutcome.ignored:
        break; // busy or session changed: nothing to report here
      case DoctorRevokeOutcome.network:
      case DoctorRevokeOutcome.permissionDenied:
      case DoctorRevokeOutcome.failed:
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              links.linkedPatientsError ??
                  'Could not revoke the link. Try again.',
            ),
            action: SnackBarAction(label: 'Retry', onPressed: _revoke),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.red,
        side: const BorderSide(color: AppColors.red),
      ),
      onPressed: _pending ? null : _revoke,
      icon: _pending
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: 'Revoking link',
              ),
            )
          : const Icon(Icons.link_off),
      label: Text(_pending ? 'Revoking…' : 'Revoke link'),
    );
  }
}

/// One scheduled dose today: name, "1 tablet • 8:00 AM" and its status.
/// Read-only; tapping opens this patient's history.
class _ScheduledDoseCard extends StatelessWidget {
  const _ScheduledDoseCard({required this.dose, required this.onTap});

  final DoseRecord dose;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final amount = doseAmountLabel(dose);
    final time = doseTimeLabel(context, dose.scheduledTime);
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.small),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.medium),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const CircleAvatar(
                    backgroundColor: AppColors.tint,
                    foregroundColor: AppColors.primary,
                    child: Icon(Icons.medication_outlined),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dose.medicationName,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(amount.isEmpty ? time : '$amount • $time'),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.small),
              DoseStatusChip(status: dose.status),
            ],
          ),
        ),
      ),
    );
  }
}

/// Weekly follow-up summary in the warning-card style. Never claims "no
/// missed confirmations" when nothing could be evaluated yet.
class _FollowUpCard extends StatelessWidget {
  const _FollowUpCard({required this.stats});

  final AdherenceStats stats;

  @override
  Widget build(BuildContext context) {
    final missed = stats.missedDoses;
    final overdue = stats.overdueDoses;
    final String message;
    if (missed > 0 || overdue > 0) {
      message =
          '$missed missed confirmation${missed == 1 ? '' : 's'} · '
          '$overdue overdue';
    } else if (stats.hasAdherenceData) {
      message = 'No missed confirmations this week';
    } else {
      message = 'No evaluated doses this week yet';
    }
    return MessageCard(warning: true, message: message);
  }
}

/// Pops back to the doctor's dashboard (the first route).
void backToDoctorDashboard(BuildContext context) =>
    Navigator.of(context).popUntil((route) => route.isFirst);

/// Resolves a linked patient's state for the doctor's read-only screens and
/// calls [builder] only with loaded, authorised data (FIX-05):
/// dashboard loading -> dashboard error -> access removed (only once links
/// have loaded) -> patient loading -> patient error -> data. Records are
/// never shown from a cache after the link is gone.
class DoctorPatientGate extends StatelessWidget {
  const DoctorPatientGate({
    required this.patientId,
    required this.builder,
    super.key,
  });

  final String patientId;
  final Widget Function(BuildContext context, DoctorPatientData data) builder;

  @override
  Widget build(BuildContext context) {
    final dashboard = context.watch<DoctorDashboardProvider>();
    if (dashboard.errorMessage != null) {
      return _StateMessage(
        title: 'Unable to load patients',
        message: dashboard.errorMessage!,
        retry: dashboard.retry,
      );
    }
    if (dashboard.isLoading) return const _Loading();
    final data = dashboard.patientById(patientId);
    if (data == null) {
      return const _StateMessage(
        title: 'Patient records are no longer shared with you.',
        message:
            'The patient removed your access, or the link is no longer '
            'active. Their records are not shown.',
        backToDashboard: true,
      );
    }
    if (data.errorMessage != null) {
      return _StateMessage(
        title: data.patientName,
        message: data.errorMessage!,
        retry: dashboard.retry,
      );
    }
    if (data.isLoading) return const _Loading();
    return builder(context, data);
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(AppSpacing.large),
      child: CircularProgressIndicator(
        semanticsLabel: 'Loading patient records',
      ),
    ),
  );
}

class _StateMessage extends StatelessWidget {
  const _StateMessage({
    required this.title,
    required this.message,
    this.retry,
    this.backToDashboard = false,
  });

  final String title;
  final String message;
  final VoidCallback? retry;
  final bool backToDashboard;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(AppSpacing.medium),
    children: [
      MessageCard(
        warning: true,
        title: title,
        message: message,
        child: retry == null
            ? null
            : Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: retry, child: const Text('Retry')),
              ),
      ),
      if (backToDashboard) ...[
        const SizedBox(height: AppSpacing.small),
        FilledButton(
          onPressed: () => backToDoctorDashboard(context),
          child: const Text('Back to dashboard'),
        ),
      ],
    ],
  );
}
