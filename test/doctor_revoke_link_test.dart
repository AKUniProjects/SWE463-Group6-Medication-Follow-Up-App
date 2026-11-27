// FIX-06: doctor-side Revoke Link from Patient Details, with controlled
// streams and a controllable link repository. Fictional data only.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/doctor_link.dart';
import 'package:medication_follow_up_app/screens/doctor_dashboard_screen.dart';
import 'package:medication_follow_up_app/screens/patient_details_screen.dart';
import 'package:medication_follow_up_app/services/doctor_link_repository.dart';
import 'package:medication_follow_up_app/state/doctor_dashboard_provider.dart';
import 'package:medication_follow_up_app/state/doctor_link_provider.dart';
import 'package:medication_follow_up_app/theme/app_theme.dart';
import 'package:provider/provider.dart';

import 'doctor_patient_records_test.dart'
    show
        ControlledDoctorRecords,
        alex,
        jordan,
        alexRecords,
        alexVitamin,
        alexB,
        jordanRecords,
        jordanVitamin,
        clock;

final consent = DateTime(2026, 11, 10, 9);

DoctorLink linkFor(
  String patientId,
  String name, {
  DateTime? consentedAt,
  LinkStatus status = LinkStatus.active,
}) => DoctorLink(
  id: '${patientId}_doctor',
  patientId: patientId,
  doctorId: 'doctor',
  patientName: name,
  doctorName: 'Dr Fictional Rivera',
  linkCode: 'ABCDEFGH23',
  status: status,
  consentedAt: consentedAt ?? consent,
);

/// Link repository whose revoke can be held, failed, or reported.
class ControlledLinkRepo implements DoctorLinkRepository {
  int revokeCalls = 0;
  Completer<void>? hold;
  Object? failWith;
  List<DoctorLink> doctorLinks = [];
  bool failRead = false;
  final patientLinks = StreamController<List<DoctorLink>>.broadcast();

  @override
  Future<void> revokeLink(DoctorLink link) async {
    revokeCalls++;
    final h = hold;
    if (h != null) await h.future;
    final error = failWith;
    if (error != null) throw error;
  }

  @override
  Future<List<DoctorLink>> linksForDoctor({bool activeOnly = true}) async {
    if (failRead) throw const DoctorLinkException(DoctorLinkErrorCode.network);
    return doctorLinks;
  }

  @override
  Future<List<LinkedPatient>> linkedPatientsForDoctor() async => const [];

  @override
  Future<List<DoctorLink>> linksForPatient({bool activeOnly = false}) async =>
      const [];

  @override
  Stream<List<DoctorLink>> watchLinksForPatient() => patientLinks.stream;

  @override
  noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late ControlledDoctorRecords records;
  late DoctorDashboardProvider dashboard;
  late DoctorLinkProvider links;
  late ControlledLinkRepo repo;

  Future<void> pumpApp(WidgetTester tester, {Size? size}) async {
    tester.view
      ..physicalSize = size ?? const Size(420, 1800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    records = ControlledDoctorRecords();
    dashboard = DoctorDashboardProvider(records, now: () => clock);
    repo = ControlledLinkRepo();
    links = DoctorLinkProvider(repo)
      ..updateSession(uid: 'doctor', isDoctor: true);
    dashboard.updateSession('doctor');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DoctorDashboardProvider>.value(
            value: dashboard,
          ),
          ChangeNotifierProvider<DoctorLinkProvider>.value(value: links),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Consumer<DoctorDashboardProvider>(
              builder: (context, d, _) => DoctorDashboardScreen(
                patients: [
                  for (final p in d.patients)
                    if (p.isReady) p.summary,
                ],
                linkedPatientCount: d.linkedPatientCount,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    records.links.add([
      linkFor(alex, 'Alex Fictional'),
      linkFor(jordan, 'Jordan Fictional'),
    ]);
    await tester.pump();
    records.doses[alex]!.add(alexRecords());
    records.medications[alex]!.add([alexVitamin, alexB]);
    records.doses[jordan]!.add(jordanRecords());
    records.medications[jordan]!.add([jordanVitamin]);
    await tester.pumpAndSettle();
  }

  /// Ends both sessions inside the test (cancels the dashboard's timer).
  void revokeTest(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      await body(tester);
      dashboard.updateSession(null);
      links.updateSession(uid: null, isDoctor: false);
      await tester.pump();
      dashboard.dispose();
      links.dispose();
    });
  }

  Future<void> openAlex(WidgetTester tester) async {
    final card = find.ancestor(
      of: find.text('Alex Fictional'),
      matching: find.byType(Card),
    );
    final button = find.descendant(
      of: card.first,
      matching: find.text('View patient'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.text('Revoke link'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Revoke link'));
    await tester.tap(find.text('Revoke link'));
    await tester.pumpAndSettle();
  }

  Finder dialogRevoke() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('Revoke link'),
  );

  void expectAlexOnDashboard(bool present) {
    expect(find.byType(DoctorDashboardScreen), findsOneWidget);
    expect(
      find.text('Alex Fictional'),
      present ? findsOneWidget : findsNothing,
    );
  }

  revokeTest('dialog names the patient and explains; Cancel changes nothing', (
    tester,
  ) async {
    await pumpApp(tester);
    await openAlex(tester);
    await openDialog(tester);

    expect(find.text('Revoke link with Alex Fictional?'), findsOneWidget);
    expect(
      find.textContaining(
        'Their medications and dose records are not '
        'deleted',
      ),
      findsOneWidget,
    );
    expect(find.textContaining("lose access to Alex Fictional's"), findsOne);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(repo.revokeCalls, 0);
    expect(find.text('Alex Fictional • this week'), findsOneWidget);
    expect(dashboard.patientById(alex), isNotNull);
  });

  revokeTest('success: pending, no duplicate, back to dashboard, counts and '
      'cache updated, other patient kept', (tester) async {
    await pumpApp(tester);
    await openAlex(tester);
    repo.hold = Completer<void>();
    await openDialog(tester);
    await tester.tap(dialogRevoke());
    await tester.pump();

    expect(find.text('Revoking…'), findsOneWidget);
    await tester.tap(find.text('Revoking…'), warnIfMissed: false);
    await tester.pump();
    expect(repo.revokeCalls, 1); // disabled while pending

    repo.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Link with Alex Fictional revoked.'), findsOneWidget);
    expectAlexOnDashboard(false);
    expect(find.text('Jordan Fictional'), findsOneWidget);
    expect(dashboard.patientById(alex), isNull); // cache dropped
    expect(dashboard.linkedPatientCount, 1);
    expect(find.text('01'), findsWidgets); // linked count card
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isFalse,
    ); // no route back to the revoked records
    expect(dashboard.patientById(jordan), isNotNull);
  });

  revokeTest('late snapshot of the revoked consent cannot restore access; a '
      'fresh consent can', (tester) async {
    await pumpApp(tester);
    await openAlex(tester);
    await openDialog(tester);
    await tester.tap(dialogRevoke());
    await tester.pumpAndSettle();
    expectAlexOnDashboard(false);

    // A late snapshot that still shows the OLD active link.
    records.links.add([
      linkFor(alex, 'Alex Fictional'),
      linkFor(jordan, 'Jordan Fictional'),
    ]);
    await tester.pumpAndSettle();
    expect(dashboard.patientById(alex), isNull);
    expectAlexOnDashboard(false);

    // The server catches up (revoked), then the patient re-links with a
    // new code and fresh consent.
    records.links.add([linkFor(jordan, 'Jordan Fictional')]);
    await tester.pump();
    records.links.add([
      linkFor(alex, 'Alex Fictional', consentedAt: DateTime(2026, 11, 13, 11)),
      linkFor(jordan, 'Jordan Fictional'),
    ]);
    await tester.pump();
    records.doses[alex]!.add(alexRecords());
    records.medications[alex]!.add([alexVitamin, alexB]);
    await tester.pumpAndSettle();
    expectAlexOnDashboard(true);
  });

  revokeTest('network failure keeps the patient; Retry succeeds', (
    tester,
  ) async {
    await pumpApp(tester);
    await openAlex(tester);
    repo
      ..failWith = const DoctorLinkException(DoctorLinkErrorCode.network)
      ..doctorLinks = [linkFor(alex, 'Alex Fictional')]; // still active
    await openDialog(tester);
    await tester.tap(dialogRevoke());
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('This link was already revoked.'), findsNothing);
    expect(find.text('Alex Fictional • this week'), findsOneWidget);
    expect(dashboard.patientById(alex), isNotNull);

    repo.failWith = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(dialogRevoke());
    await tester.pumpAndSettle();
    expect(repo.revokeCalls, 2);
    expectAlexOnDashboard(false);
  });

  revokeTest('"already revoked" only after the status is confirmed', (
    tester,
  ) async {
    await pumpApp(tester);
    await openAlex(tester);
    // The patient revoked first: the write is refused...
    repo.failWith = const DoctorLinkException(
      DoctorLinkErrorCode.permissionDenied,
    );
    // ...and the status cannot be verified (read fails): not "already".
    repo.failRead = true;
    await openDialog(tester);
    await tester.tap(dialogRevoke());
    await tester.pumpAndSettle();
    expect(find.text('This link was already revoked.'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(dashboard.patientById(alex), isNotNull);

    // Now the read confirms it is revoked.
    repo
      ..failRead = false
      ..doctorLinks = [
        linkFor(alex, 'Alex Fictional', status: LinkStatus.revoked),
      ];
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(dialogRevoke());
    await tester.pumpAndSettle();
    expect(find.text('This link was already revoked.'), findsOneWidget);
    expectAlexOnDashboard(false);
  });

  revokeTest('sign-out while pending: nothing applied to the new session', (
    tester,
  ) async {
    await pumpApp(tester);
    await openAlex(tester);
    repo.hold = Completer<void>();
    await openDialog(tester);
    await tester.tap(dialogRevoke());
    await tester.pump();

    // Another account signs in on this device before the write returns.
    links.updateSession(uid: 'doctor-2', isDoctor: true);
    dashboard.updateSession('doctor-2');
    await tester.pump();
    repo.hold!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Link with Alex Fictional revoked.'), findsNothing);
    expect(links.isBusy, isFalse);
    expect(links.linkedPatientsError, isNull);
    expect(tester.takeException(), isNull);
  });

  revokeTest('dialog fits 320x568 with large text', (tester) async {
    await pumpApp(tester);
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const PatientDetailsScreen(
                patientId: alex,
                patientName: 'Alex Fictional',
              ),
            ),
          ),
    );
    await tester.pumpAndSettle();
    await openDialog(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  test('patient Doctor Linking list is live while watched', () async {
    final repo = ControlledLinkRepo();
    final provider = DoctorLinkProvider(repo)
      ..updateSession(uid: alex, isDoctor: false, isPatient: true);
    addTearDown(provider.dispose);

    provider.watchPatientLinks();
    repo.patientLinks.add([linkFor(alex, 'Alex Fictional')]);
    await pumpEventQueue();
    expect(provider.activeDoctorLinks, hasLength(1));

    // The doctor revokes: the open screen updates without reopening.
    repo.patientLinks.add([
      linkFor(alex, 'Alex Fictional', status: LinkStatus.revoked),
    ]);
    await pumpEventQueue();
    expect(provider.activeDoctorLinks, isEmpty);
    expect(provider.revokedDoctorLinks, hasLength(1));

    // A new session stops the watch: old events are ignored.
    provider.updateSession(uid: jordan, isDoctor: false, isPatient: true);
    repo.patientLinks.add([linkFor(alex, 'Alex Fictional')]);
    await pumpEventQueue();
    expect(provider.activeDoctorLinks, isEmpty);
  });
}
