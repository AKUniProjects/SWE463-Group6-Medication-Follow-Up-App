# Verification results - 6 December 2026

| Check | Result | Evidence |
|---|---|---|
| Dependency resolution | Passed with the project lockfile | flutter pub get --offline |
| Dart formatting | Passed: 117 files checked, no additional formatting changes | [Formatting output](dart-format-check.txt) |
| Static analysis | Passed: no issues | [Analyzer output](flutter-analyze.txt) |
| Flutter tests | Passed: 468 | [Flutter test output](flutter-tests.txt) |
| Firestore rules | Passed: 62 | [Rule-test output](firestore-rules-tests.txt) |

Test environment: Windows, Flutter 3.47.1 / Dart 3.13.1, Node 24.22.1, Firebase CLI 15.35.0 and Java 21. The rule tests used an isolated Firestore emulator on port 8085 with disposable demo-medfollow records.

[Android runtime results](../../PHASE4_MANUAL_TESTS.md) summarize the team's recorded manual observations. [Original screenshots](../README.md) show the corresponding application states. The project owner also confirmed that the Android demonstration version starts successfully.
