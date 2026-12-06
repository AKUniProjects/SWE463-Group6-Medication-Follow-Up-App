# Verification record - 6 December 2026

Reviewed application source: main at `c3f7d6f13e7983c0a430426dc7ad849e4dcdf093`. This documentation update changes README/docs only. Application code, test sources, dependencies and Firestore rules are unchanged.

| Check | Current result | Evidence |
|---|---|---|
| Dependency resolution | Passed, using the existing lockfile and offline package cache | flutter pub get --offline completed successfully. |
| Static analysis | Passed: no issues | [Analyzer output](flutter-analyze.txt) |
| Flutter tests | Passed: 468 | [Flutter test output](flutter-tests.txt) |
| Firestore rules | Passed: 62 | [Rule-test output](firestore-rules-tests.txt) |
| Android build attempt | No Android SDK installed in this environment | [Build output](android-build.txt) |
| Formatting check | Read-only check reports 26 files would change with Dart 3.13.1 | Source was not reformatted during this documentation-only update. |

Environment: Windows, Flutter 3.47.1 / Dart 3.13.1, Node 24.22.1, Firebase CLI 15.35.0 and Java 21. Rule tests used port 8085 and demo-medfollow, separate from the documented application demo ports. The saved terminal logs have trailing whitespace and terminal escape sequences removed; result text and exit codes are retained.

The existing Android runtime results and screenshots are indexed separately in [Phase 4 evidence](../README.md). The manual replay checklist is in [Manual verification](../../PHASE4_MANUAL_TESTS.md).

## Final tag gate

Do not create or move final-submission based solely on these automated checks. Complete the final device replay, settle the documented stock-recovery/follow-up scope boundaries, confirm formatting with the selected SDK, and ensure the final source, report and tag agree. No Blackboard upload or final tag is claimed by this record.
