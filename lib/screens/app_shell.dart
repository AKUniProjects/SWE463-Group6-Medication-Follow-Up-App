import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/dose_record.dart';
import '../models/medication.dart';
import '../models/user_profile.dart';
import '../services/notification_service.dart';
import '../widgets/notifications_overlay.dart';
import '../state/auth_provider.dart';
import '../state/dose_provider.dart';
import 'dose_confirmed_screen.dart';
import 'dose_history_screen.dart';
import 'insights_screen.dart';
import 'missed_dose_screen.dart';
import '../state/medication_provider.dart';
import '../widgets/auth_form_widgets.dart';
import 'doctor_code_dialog.dart';
import 'linked_patients_dashboard.dart';
import 'medications_screen.dart';
import 'patient_home_screen.dart';
import 'medication_editor_screen.dart';
import 'refill_tracking_screen.dart';

/// Role-specific navigation. Patients never get the doctor dashboard tab.
class AppShell extends StatefulWidget {
  const AppShell({required this.role, super.key});

  final UserRole role;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  StreamSubscription<ReminderPayload?>? _reminderTaps;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.role == UserRole.patient) {
      // Optional: null in tests that do not provide notifications.
      final notifications = context.read<NotificationService?>();
      // Ask "Allow notifications?" when the patient's app opens (Android
      // shows the prompt only while the choice is still open).
      unawaited(notifications?.requestPermission());
      // A tapped reminder opens Today (decision 10); a tapped follow-up
      // opens the Missed Follow-up page (#6).
      _reminderTaps = notifications?.taps.listen(_openFromNotification);
      // A tap while the app was closed starts the app instead, and Android
      // keeps it as "launch details": handle that tap the same way.
      unawaited(
        notifications?.takeLaunchTap().then((payload) {
          if (payload != null) _openFromNotification(payload);
        }),
      );
    }
  }

  void _openFromNotification(ReminderPayload? payload) {
    if (!mounted ||
        payload == null ||
        payload.patientId != context.read<AuthProvider>().userId) {
      return;
    }
    _openToday();
    if (payload.kind == ReminderKind.refill) {
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const RefillTrackingScreen()),
      );
    } else if (payload.kind == ReminderKind.followUp) {
      _openMissedFollowUp();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_reminderTaps?.cancel());
    super.dispose();
  }

  /// Closes any page on top and shows the Today tab.
  void _openToday() {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() => _selectedIndex = 0);
  }

  /// Missed Follow-up page (#6) on top of the current tab.
  void _openMissedFollowUp() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MissedDoseScreen(
          onOpenToday: () => setState(() => _selectedIndex = 0),
          onOpenHistory: () => setState(() => _selectedIndex = 2),
        ),
      ),
    );
  }

  /// Re-check overdue/missed when the patient returns to the app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.role == UserRole.patient) {
      context.read<DoseProvider>().evaluateStatuses();
    }
  }

  /// Mark as Taken: save first, then show 04b only if the save worked.
  Future<void> _confirmDose(DoseRecord dose) async {
    final doses = context.read<DoseProvider>();
    final confirmation = await doses.confirm(dose);
    if (!mounted) return;
    if (confirmation == null) {
      // Null without an error means a second tap while saving: ignore.
      final error = doses.confirmError;
      if (error == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () => _confirmDose(dose),
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DoseConfirmedScreen(confirmation: confirmation),
      ),
    );
  }

  Future<void> _editMedication(String id) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _selectedIndex = 1);
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => MedicationEditorScreen(medicationId: id),
      ),
    );
    if (mounted && message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  late final List<NavigationDestination> _destinations =
      widget.role == UserRole.doctor
      ? const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
        ]
      : const [
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today),
            label: 'Today',
          ),
          NavigationDestination(
            icon: Icon(Icons.medication_outlined),
            selectedIcon: Icon(Icons.medication),
            label: 'Meds',
          ),
          // Person 1: patient Dose History (Phase 2 frame 07).
          NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history),
            label: 'History',
          ),
          // FIX-01: Adherence Statistics (Phase 2 frame 08).
          NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights),
            label: 'Insights',
          ),
        ];

  @override
  Widget build(BuildContext context) {
    final doses = widget.role == UserRole.patient
        ? context.watch<DoseProvider>()
        : null;
    final medicationState = widget.role == UserRole.patient
        ? context.watch<MedicationProvider>()
        : null;
    final medications =
        medicationState?.activeMedications ?? const <Medication>[];
    // FIX-04: Today needs BOTH sources; show whichever failed, and Retry
    // reloads whichever source failed.
    final todayError = doses?.errorMessage ?? medicationState?.errorMessage;
    void retryToday() {
      if (doses?.errorMessage != null) doses?.retry();
      if (medicationState?.errorMessage != null) medicationState?.retry();
    }

    void openRefills() => Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const RefillTrackingScreen()),
    );
    final pages = doses == null
        ? [const LinkedPatientsDashboard()]
        : [
            PatientHomeScreen(
              medications: medications,
              doseRecords: doses.todayDoses,
              displayName:
                  context.watch<AuthProvider>().userProfile?.displayName ??
                  'Patient',
              progress: doses.progress,
              isLoadingDoses: doses.isLoading,
              isReady: doses.isReady,
              doseError: todayError,
              onRetryDoses: retryToday,
              onTaken: _confirmDose,
              isPending: doses.isPending,
              isConfirming: doses.isConfirming,
              reviewCount: doses.needsReview.length,
              onReview: _openMissedFollowUp,
              onMedicationTap: _editMedication,
              onRefills: openRefills,
              // Feature #3: the bell and its badge use live state only.
              onNotifications: () => showNotificationsOverlay(
                context,
                onOpenToday: () => setState(() => _selectedIndex = 0),
                onOpenHistory: () => setState(() => _selectedIndex = 2),
                onRefills: openRefills,
              ),
              notificationCount:
                  doses.dueNow.length +
                  doses.needsFollowUp.length +
                  lowStockMedications(medications).length,
              onSignOut: () => context.read<AuthProvider>().signOut(),
            ),
            const MedicationsScreen(),
            DoseHistoryScreen(
              onBackToToday: () => setState(() => _selectedIndex = 0),
            ),
            InsightsScreen(
              onBackToToday: () => setState(() => _selectedIndex = 0),
            ),
          ];
    final error = context.watch<AuthProvider>().actionErrorMessage;
    return Scaffold(
      body: Column(
        children: [
          if (error != null)
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: AuthErrorBanner(message: error),
              ),
            ),
          Expanded(
            child: IndexedStack(index: _selectedIndex, children: pages),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          // Doctor destinations after the pages are actions, not pages.
          // Patients sign out from the Today Account menu (FIX-01).
          if (widget.role == UserRole.doctor) {
            if (index == pages.length) {
              showDoctorCodeDialog(context);
              return;
            }
            if (index == pages.length + 1) {
              context.read<AuthProvider>().signOut();
              return;
            }
          }
          setState(() {
            _selectedIndex = index;
          });
        },
        destinations: [
          ..._destinations,
          if (widget.role == UserRole.doctor) ...const [
            NavigationDestination(
              icon: Icon(Icons.qr_code_2_outlined),
              label: 'Linking code',
            ),
            NavigationDestination(icon: Icon(Icons.logout), label: 'Sign out'),
          ],
        ],
      ),
    );
  }
}
