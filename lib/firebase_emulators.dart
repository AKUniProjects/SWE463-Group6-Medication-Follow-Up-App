import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Opt-in local emulator mode for development only.
///
/// Enable with:
///   flutter run --dart-define=USE_FIREBASE_EMULATORS=true
/// Optional host override (for example a physical device on the LAN):
///   --dart-define=FIREBASE_EMULATOR_HOST=192.168.1.20
const bool kUseFirebaseEmulators = bool.fromEnvironment(
  'USE_FIREBASE_EMULATORS',
);
const String _hostOverride = String.fromEnvironment('FIREBASE_EMULATOR_HOST');

/// FIX-07: the cloud project is used ONLY when explicitly selected with
///   --dart-define=FIREBASE_TARGET=cloud
/// A build with neither flag refuses to start (fail-closed), so a forgotten
/// flag can never connect a demo build to the cloud project by accident.
const String _firebaseTarget = String.fromEnvironment('FIREBASE_TARGET');

/// Which Firebase backend this build talks to.
enum FirebaseTarget { emulator, cloud }

/// Thrown when the build's Firebase environment is missing or invalid.
class FirebaseEnvironmentException implements Exception {
  const FirebaseEnvironmentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// FIX-07: picks the backend from the build flags, or throws.
/// - emulator flag: local emulators (never in release builds);
/// - `FIREBASE_TARGET=cloud`: the cloud project;
/// - both, neither, or an unknown target: refused.
FirebaseTarget resolveFirebaseTarget({
  bool useEmulators = kUseFirebaseEmulators,
  String target = _firebaseTarget,
  bool release = kReleaseMode,
}) {
  if (target.isNotEmpty && target != 'cloud' && target != 'emulator') {
    throw FirebaseEnvironmentException(
      'Unknown FIREBASE_TARGET "$target". Use "cloud" or '
      'USE_FIREBASE_EMULATORS=true.',
    );
  }
  if (useEmulators && target == 'cloud') {
    throw const FirebaseEnvironmentException(
      'Both the emulators and the cloud project were selected. Choose one.',
    );
  }
  if (useEmulators || target == 'emulator') {
    if (!useEmulators) {
      throw const FirebaseEnvironmentException(
        'Emulator mode needs --dart-define=USE_FIREBASE_EMULATORS=true.',
      );
    }
    if (release) {
      throw const FirebaseEnvironmentException(
        'Firebase emulators cannot be used in release builds.',
      );
    }
    return FirebaseTarget.emulator;
  }
  if (target == 'cloud') return FirebaseTarget.cloud;
  throw const FirebaseEnvironmentException(
    'No Firebase environment selected. Run with '
    '--dart-define=USE_FIREBASE_EMULATORS=true (local emulators) or '
    '--dart-define=FIREBASE_TARGET=cloud (cloud project).',
  );
}

const int authEmulatorPort = 9099;
const int firestoreEmulatorPort = 8080;

/// Host that reaches the developer machine from the running app.
///
/// The Android Emulator sees the host machine as 10.0.2.2; Chrome/Edge and
/// desktop use localhost.
String emulatorHost() {
  if (_hostOverride.isNotEmpty) return _hostOverride;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return '10.0.2.2';
  }
  return 'localhost';
}

/// Points Firebase Auth and Firestore at the local emulators.
///
/// Must run after `Firebase.initializeApp` and before any repository uses
/// Firebase. Any failure is rethrown so the app never silently falls back
/// to the live project. Release builds refuse emulator mode entirely.
Future<void> connectToFirebaseEmulators() async {
  if (kReleaseMode) {
    throw StateError('Firebase emulators cannot be used in release builds.');
  }

  final host = emulatorHost();
  FirebaseFirestore.instance.useFirestoreEmulator(host, firestoreEmulatorPort);
  await FirebaseAuth.instance.useAuthEmulator(host, authEmulatorPort);
  debugPrint(
    'Using Firebase emulators at $host '
    '(auth:$authEmulatorPort, firestore:$firestoreEmulatorPort).',
  );
}
