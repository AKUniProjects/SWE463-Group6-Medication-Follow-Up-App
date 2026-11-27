import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/firebase_emulators.dart';
import 'package:medication_follow_up_app/widgets/environment_banner.dart';

void main() {
  group('FIX-07 resolveFirebaseTarget (fail-closed)', () {
    FirebaseTarget resolve({
      bool emulators = false,
      String target = '',
      bool release = false,
    }) => resolveFirebaseTarget(
      useEmulators: emulators,
      target: target,
      release: release,
    );

    test('emulator flag selects the emulators in debug/profile', () {
      expect(resolve(emulators: true), FirebaseTarget.emulator);
      expect(
        resolve(emulators: true, target: 'emulator'),
        FirebaseTarget.emulator,
      );
    });

    test('cloud only when explicitly selected', () {
      expect(resolve(target: 'cloud'), FirebaseTarget.cloud);
      expect(resolve(target: 'cloud', release: true), FirebaseTarget.cloud);
    });

    test('no selection is refused (never a silent cloud connection)', () {
      expect(resolve, throwsA(isA<FirebaseEnvironmentException>()));
      expect(
        () => resolve(release: true),
        throwsA(isA<FirebaseEnvironmentException>()),
      );
    });

    test('conflicting, unknown or incomplete selections are refused', () {
      for (final call in [
        () => resolve(emulators: true, target: 'cloud'),
        () => resolve(target: 'prod'),
        () => resolve(target: 'emulator'),
        () => resolve(emulators: true, release: true),
      ]) {
        expect(call, throwsA(isA<FirebaseEnvironmentException>()));
      }
    });
  });

  group('FIX-07 EnvironmentBanner', () {
    Future<void> pump(
      WidgetTester tester,
      FirebaseTarget target, {
      bool release = false,
    }) => tester.pumpWidget(
      MaterialApp(
        home: EnvironmentBanner(
          target: target,
          release: release,
          child: const Scaffold(body: Text('app')),
        ),
      ),
    );

    testWidgets('emulator builds always show the emulator strip', (
      tester,
    ) async {
      await pump(tester, FirebaseTarget.emulator);
      expect(find.textContaining('LOCAL EMULATOR'), findsOneWidget);
      expect(find.text('app'), findsOneWidget);
    });

    testWidgets('cloud debug builds are labelled; cloud release is not', (
      tester,
    ) async {
      await pump(tester, FirebaseTarget.cloud);
      expect(find.textContaining('CLOUD FIREBASE'), findsOneWidget);
      await pump(tester, FirebaseTarget.cloud, release: true);
      expect(find.textContaining('CLOUD FIREBASE'), findsNothing);
      expect(find.text('app'), findsOneWidget);
    });

    testWidgets('configuration error screen explains how to select', (
      tester,
    ) async {
      await tester.pumpWidget(
        const EnvironmentErrorApp(message: 'No Firebase environment selected.'),
      );
      expect(find.text('No Firebase environment selected.'), findsOneWidget);
    });
  });
}
