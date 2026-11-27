import 'package:flutter/widgets.dart';
import 'package:medication_follow_up_app/main.dart';
import 'package:medication_follow_up_app/services/doctor_link_repository.dart';
import 'package:medication_follow_up_app/state/auth_provider.dart';
import 'package:medication_follow_up_app/state/doctor_link_provider.dart';
import 'package:provider/provider.dart';
import 'package:medication_follow_up_app/services/medication_repository.dart';
import 'package:medication_follow_up_app/state/medication_provider.dart';

import 'package:medication_follow_up_app/services/dose_repository.dart';
import 'package:medication_follow_up_app/services/notification_service.dart';
import 'package:medication_follow_up_app/state/dose_provider.dart';

import 'memory_dose_store.dart';
import 'memory_medication_store.dart';
import 'fake_doctor_records_repository.dart';

import 'package:medication_follow_up_app/state/doctor_dashboard_provider.dart';

/// Doctor-link repository with no linked patients (app-level tests).
class NoPatientsRepo implements DoctorLinkRepository {
  @override
  Future<List<LinkedPatient>> linkedPatientsForDoctor() async => const [];

  @override
  noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The real app with the same provider wiring as main.dart, using fakes.
Widget appWithProviders(
  AuthProvider auth, {
  DoctorLinkRepository? links,
  MedicationRepository? medications,
  MemoryDoseStore? doseStore,
  DateTime Function()? doseClock,
  NotificationService? notifications,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProxyProvider<AuthProvider, DoctorDashboardProvider>(
        create: (_) => DoctorDashboardProvider(
          FakeDoctorRecordsRepository(links ?? NoPatientsRepo()),
        ),
        update: (_, a, dashboard) =>
            dashboard!..updateSession(a.isDoctor ? a.userId : null),
      ),
      // Feature #3: only in tests that check reminders (others run without).
      if (notifications != null)
        ChangeNotifierProvider<NotificationService>.value(value: notifications),
      ChangeNotifierProxyProvider<AuthProvider, MedicationProvider>(
        create: (_) => MedicationProvider(
          medications ??
              StoredMedicationRepository(
                MemoryMedicationStore(),
                currentPatientId: () => auth.isPatient ? auth.userId : null,
                // FIX-02: medications exist from the start of the test day.
                now: doseClock == null
                    ? null
                    : () {
                        final t = doseClock();
                        return DateTime(t.year, t.month, t.day);
                      },
              ),
          reminders: notifications,
        ),
        update: (_, a, medications) =>
            medications!..updateSession(a.isPatient ? a.userId : null),
      ),
      // Same as main.dart, with an in-memory dose store and no ticker
      // (widget tests fail if a periodic timer is still running).
      ChangeNotifierProxyProvider2<
        AuthProvider,
        MedicationProvider,
        DoseProvider
      >(
        create: (context) => DoseProvider(
          StoredDoseRepository(
            doseStore ?? MemoryDoseStore(),
            currentPatientId: () => auth.isPatient ? auth.userId : null,
          ),
          now: doseClock,
          tickInterval: null,
          consumeStock:
              ({required medicationId, required doseRecordId}) async =>
                  (await context.read<MedicationProvider>().consumeStock(
                    medicationId: medicationId,
                    doseRecordId: doseRecordId,
                  )).status,
          followUps: notifications,
        ),
        update: (_, a, medications, doses) {
          final uid = a.isPatient ? a.userId : null;
          return doses!..updateSession(
            patientId: uid,
            medications: medications.allMedications, // same as main.dart
            medicationsLoaded: medications.isLoadedFor(uid),
          );
        },
      ),
      ChangeNotifierProxyProvider<AuthProvider, DoctorLinkProvider>(
        create: (_) => DoctorLinkProvider(links ?? NoPatientsRepo()),
        update: (_, a, provider) => provider!
          ..updateSession(
            uid: a.isAuthenticated ? a.userId : null,
            isDoctor: a.isDoctor,
            isPatient: a.isPatient,
          ),
      ),
    ],
    child: const MedicationFollowUpApp(),
  );
}
