// FIX-01: patient navigation (Today · Meds · History · Insights), Sign out
// in the Today Account menu, doctor navigation unchanged, and Insights
// following a dose confirmed on Today. Real app wiring, Firebase fakes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/screens/auth_screen.dart';
import 'package:medication_follow_up_app/screens/dose_confirmed_screen.dart';
import 'package:medication_follow_up_app/screens/dose_history_screen.dart';
import 'package:medication_follow_up_app/screens/insights_screen.dart';
import 'package:medication_follow_up_app/screens/medications_screen.dart';
import 'package:medication_follow_up_app/screens/patient_home_screen.dart';
import 'package:medication_follow_up_app/services/medication_repository.dart';
import 'package:medication_follow_up_app/state/auth_provider.dart';

import 'support/app_providers.dart';
import 'support/controllable_auth_repository.dart';
import 'support/memory_dose_store.dart';
import 'support/memory_medication_store.dart';

void main() {
  late ControllableAuthRepository authRepo;
  late AuthProvider auth;
  late MemoryMedicationStore medicationStore;
  late StoredMedicationRepository medications;

  Future<void> signIn(WidgetTester tester, {bool asDoctor = false}) async {
    authRepo = ControllableAuthRepository()
      ..profiles[patient.id] = patient
      ..profiles[doctor.id] = doctor;
    auth = AuthProvider(authRepo)..start();
    medicationStore = MemoryMedicationStore();
    medications = StoredMedicationRepository(
      medicationStore,
      currentPatientId: () => auth.isPatient ? auth.userId : null,
      // FIX-02: created at the start of the test day, before its doses.
      now: () => DateTime(2026, 11, 13),
    );
    addTearDown(() async {
      auth.dispose();
      await authRepo.close();
      await medicationStore.close();
    });
    await tester.pumpWidget(
      appWithProviders(
        auth,
        medications: medications,
        doseStore: MemoryDoseStore(),
        doseClock: () => DateTime(2026, 11, 13, 7),
      ),
    );
    authRepo.emit(asDoctor ? doctor.id : patient.id);
    await tester.pumpAndSettle();
  }

  List<String> destinationLabels(WidgetTester tester) => [
    for (final destination
        in tester
            .widget<NavigationBar>(find.byType(NavigationBar))
            .destinations)
      ((destination as NavigationDestination).label),
  ];

  Finder tab(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );

  testWidgets('patient bar is Today, Meds, History, Insights (no Sign out)', (
    tester,
  ) async {
    await signIn(tester);

    expect(destinationLabels(tester), ['Today', 'Meds', 'History', 'Insights']);
    expect(tab('Sign out'), findsNothing);
    expect(tab('Refill tracking'), findsNothing);
  });

  testWidgets('tabs switch in place without pushing duplicate routes', (
    tester,
  ) async {
    await signIn(tester);
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );

    for (final (label, screen) in [
      ('Insights', InsightsScreen),
      ('History', DoseHistoryScreen),
      ('Meds', MedicationsScreen),
      ('Insights', InsightsScreen),
      ('Today', PatientHomeScreen),
    ]) {
      await tester.tap(tab(label));
      await tester.pumpAndSettle();
      expect(
        find.byType(screen),
        findsOneWidget,
        reason: '$label shows its screen',
      );
      expect(navigator.canPop(), isFalse, reason: '$label pushed no route');
    }
  });

  testWidgets('Insights is reachable directly and Back to Today works', (
    tester,
  ) async {
    await signIn(tester);

    await tester.tap(tab('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('Your insights'), findsOneWidget);
    expect(find.text('Insights are coming'), findsOneWidget);

    await tester.tap(find.text('Back to Today'));
    await tester.pumpAndSettle();
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.selectedIndex, 0);
  });

  testWidgets('Sign out is in the Today Account menu and still signs out', (
    tester,
  ) async {
    await signIn(tester);

    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(auth.isAuthenticated, isFalse);
  });

  testWidgets('Account menu button meets the 48dp touch target', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await signIn(tester);

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('doctor navigation is unchanged', (tester) async {
    await signIn(tester, asDoctor: true);

    expect(destinationLabels(tester), [
      'Dashboard',
      'Linking code',
      'Sign out',
    ]);
    expect(tab('Insights'), findsNothing);
    expect(find.byTooltip('Account'), findsNothing);

    await tester.tap(tab('Sign out'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
  });

  testWidgets('a dose confirmed on Today updates Insights (shared state)', (
    tester,
  ) async {
    await signIn(tester);
    // 08:00 dose at 07:00: one record, nothing confirmed or missed yet.
    await medications.create(medicationDraft(times: ['08:00']));
    await tester.pumpAndSettle();

    await tester.tap(tab('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('—'), findsOneWidget);
    expect(find.text('Waiting for confirmed or missed doses'), findsOneWidget);

    await tester.tap(tab('Today'));
    await tester.pumpAndSettle();
    final markAsTaken = find.ancestor(
      of: find.text('Mark as Taken'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    await tester.ensureVisible(markAsTaken);
    await tester.tap(markAsTaken);
    await tester.pumpAndSettle();
    expect(find.byType(DoseConfirmedScreen), findsOneWidget);
    await tester.tap(find.text('Continue to Today'));
    await tester.pumpAndSettle();

    await tester.tap(tab('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('1 of 1 evaluated doses confirmed'), findsOneWidget);
  });
}
