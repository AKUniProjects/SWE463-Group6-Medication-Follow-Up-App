// FIX-05: shared history rows. Doctor history shows a Taken dose's scheduled
// AND confirmation time; the patient's History keeps its original line.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/models/dose_record.dart';
import 'package:medication_follow_up_app/widgets/dose_history_widgets.dart';

DoseRecord dose(DoseStatus status) => DoseRecord(
  id: 'm1_20261127_2000',
  medicationId: 'm1',
  patientId: 'p1',
  medicationName: 'Fictional Backfill Test',
  scheduledTime: DateTime(2026, 11, 27, 20),
  status: status,
  confirmedAt: status == DoseStatus.taken
      ? DateTime(2026, 11, 27, 16, 47)
      : null,
);

Future<void> pumpRow(
  WidgetTester tester,
  DoseRecord record, {
  required bool showDate,
  bool showScheduledTime = false,
  Size size = const Size(390, 844),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: HistoryCard(
          title: 'Card',
          records: [record],
          showDate: showDate,
          showScheduledTime: showScheduledTime,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('doctor Week: scheduled and confirmation time', (tester) async {
    await pumpRow(
      tester,
      dose(DoseStatus.taken),
      showDate: false,
      showScheduledTime: true,
    );
    expect(find.text('Scheduled: 8:00 PM'), findsOneWidget);
    expect(find.text('Confirmed: 4:47 PM · Taken'), findsOneWidget);
  });

  testWidgets('doctor Month: both lines keep the date', (tester) async {
    await pumpRow(
      tester,
      dose(DoseStatus.taken),
      showDate: true,
      showScheduledTime: true,
    );
    expect(find.text('Scheduled: Nov 27, 8:00 PM'), findsOneWidget);
    expect(find.text('Confirmed: Nov 27, 4:47 PM · Taken'), findsOneWidget);
  });

  testWidgets('doctor: missed doses keep the single scheduled line', (
    tester,
  ) async {
    await pumpRow(
      tester,
      dose(DoseStatus.missed),
      showDate: false,
      showScheduledTime: true,
    );
    expect(find.text('8:00 PM · Not confirmed • Missed'), findsOneWidget);
    expect(find.textContaining('Scheduled:'), findsNothing);
  });

  testWidgets('patient History (default) is unchanged', (tester) async {
    await pumpRow(tester, dose(DoseStatus.taken), showDate: false);
    expect(find.text('4:47 PM · Confirmed • Taken'), findsOneWidget);
    expect(find.textContaining('Scheduled:'), findsNothing);
    await pumpRow(tester, dose(DoseStatus.taken), showDate: true);
    expect(find.text('Nov 27, 4:47 PM • Taken'), findsOneWidget);
  });

  testWidgets('two-line rows fit 320 px with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpRow(
      tester,
      dose(DoseStatus.taken),
      showDate: true,
      showScheduledTime: true,
      size: const Size(320, 568),
    );
    expect(tester.takeException(), isNull);
  });
}
