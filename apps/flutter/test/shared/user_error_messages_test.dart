import 'package:alshaeri_mobile/shared/user_error_messages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('JWT expiry is shown as an expired session', () {
    expect(
      userErrorMessage(Exception('JWT expired')),
      'انتهت جلسة الدخول. سجّل الدخول مرة أخرى ثم حاول.',
    );
  });

  test('failed session refresh is shown as an expired session', () {
    expect(
      userErrorMessage(Exception('session_refresh_failed')),
      'انتهت جلسة الدخول. سجّل الدخول مرة أخرى ثم حاول.',
    );
  });
}
