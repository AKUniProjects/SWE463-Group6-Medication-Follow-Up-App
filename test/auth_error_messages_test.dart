import 'package:flutter_test/flutter_test.dart';
import 'package:medication_follow_up_app/services/auth_repository.dart';
import 'package:medication_follow_up_app/services/firebase_auth_repository.dart';

/// FIX-07 (A1/A2): each failure class has its own, accurate message.
void main() {
  test('credentials, network, service and profile failures differ', () {
    final byCode = {
      'invalid-credential': AuthErrorCode.invalidCredentials,
      'wrong-password': AuthErrorCode.invalidCredentials,
      'user-not-found': AuthErrorCode.invalidCredentials,
      'network-request-failed': AuthErrorCode.network,
      'web-network-request-failed': AuthErrorCode.network,
      'timeout': AuthErrorCode.network,
      'internal-error': AuthErrorCode.serviceUnavailable,
      'web-internal-error': AuthErrorCode.serviceUnavailable,
      'operation-not-allowed': AuthErrorCode.serviceUnavailable,
      'invalid-api-key': AuthErrorCode.serviceUnavailable,
      'app-not-authorized': AuthErrorCode.serviceUnavailable,
      'unavailable': AuthErrorCode.serviceUnavailable,
      'too-many-requests': AuthErrorCode.tooManyRequests,
      'brand-new-code': AuthErrorCode.unknown,
    };
    byCode.forEach((code, expected) {
      expect(mapFirebaseAuthCode(code), expected, reason: code);
    });

    final messages = {
      for (final code in [
        AuthErrorCode.invalidCredentials,
        AuthErrorCode.network,
        AuthErrorCode.serviceUnavailable,
        AuthErrorCode.profileLoadFailed,
        AuthErrorCode.unknown,
      ])
        code: AuthException(code).message,
    };
    expect(messages.values.toSet(), hasLength(messages.length));
    for (final code in [
      AuthErrorCode.network,
      AuthErrorCode.serviceUnavailable,
      AuthErrorCode.profileLoadFailed,
    ]) {
      expect(messages[code], isNot(contains('password')), reason: '$code');
    }
    expect(messages[AuthErrorCode.profileLoadFailed], contains('profile'));
  });

  test('messages never contain raw exception text', () {
    for (final code in AuthErrorCode.values) {
      final message = AuthException(code).message;
      expect(message, isNot(contains('Exception')));
      expect(message, isNot(contains('firebase')));
    }
  });
}
