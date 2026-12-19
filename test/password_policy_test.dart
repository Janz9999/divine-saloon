import 'package:flutter_test/flutter_test.dart';
import 'package:salon_app/auth/password_policy.dart';

void main() {
  test('rejects 6 characters or fewer', () {
    expect(validatePassword('abc12'), kPasswordTooShortMessage);
    expect(validatePassword('abcd12'), kPasswordTooShortMessage);
    expect(validatePassword(''), kPasswordTooShortMessage);
    expect(validatePassword(null), kPasswordTooShortMessage);
  });

  test('requires a digit', () {
    expect(validatePassword('abcdefg'), kPasswordNeedsDigitMessage);
  });

  test('accepts 7+ characters with a digit', () {
    expect(validatePassword('abcdef1'), isNull);
    expect(validatePassword('1234567'), isNull);
  });
}
