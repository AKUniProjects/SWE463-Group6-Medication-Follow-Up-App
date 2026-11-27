import 'package:flutter/material.dart';

import '../firebase_emulators.dart';

/// FIX-07: a thin strip under the app that always says which backend this
/// build uses. Shown for the emulators (every build that can use them) and
/// for cloud in non-release builds; a cloud release build shows nothing.
class EnvironmentBanner extends StatelessWidget {
  const EnvironmentBanner({
    super.key,
    required this.target,
    required this.release,
    required this.child,
  });

  final FirebaseTarget target;
  final bool release;
  final Widget child;

  static String? labelFor(FirebaseTarget target, {required bool release}) =>
      switch (target) {
        FirebaseTarget.emulator => 'LOCAL EMULATOR · fictional test data only',
        FirebaseTarget.cloud when !release =>
          'CLOUD FIREBASE · development build',
        FirebaseTarget.cloud => null,
      };

  @override
  Widget build(BuildContext context) {
    final label = labelFor(target, release: release);
    if (label == null) return child;
    final media = MediaQuery.of(context);
    final isEmulator = target == FirebaseTarget.emulator;
    return Column(
      children: [
        Expanded(
          child: MediaQuery(
            data: media.removePadding(removeBottom: true),
            child: child,
          ),
        ),
        Semantics(
          label: 'Environment: $label',
          container: true,
          child: Material(
            color: isEmulator
                ? const Color(0xFF5D4037)
                : const Color(0xFF0D47A1),
            child: Padding(
              padding: EdgeInsets.only(bottom: media.padding.bottom),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: ExcludeSemantics(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// FIX-07: shown instead of the app when no valid environment was selected.
/// Firebase is never initialized in this case.
class EnvironmentErrorApp extends StatelessWidget {
  const EnvironmentErrorApp({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.cloud_off, size: 48),
              const SizedBox(height: 16),
              const Text(
                'This build has no Firebase environment',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    ),
  );
}
