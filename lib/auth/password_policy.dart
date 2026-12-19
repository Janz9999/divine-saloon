// lib/auth/password_policy.dart
//
// Customer password rule, shared by every screen that sets a password.
// Keep this in step with the Firebase Authentication password policy
// (Firebase console → Authentication → Settings → Password policy):
//   • minimum length 7 (strictly longer than 6 characters)
//   • require a numeric character (0-9)
// Firebase enforces the policy server-side too; this check gives the user a
// clear message before the request is sent.

const int kMinPasswordLength = 7;

final RegExp _digit = RegExp(r'[0-9]');

/// Short requirement text to show under password fields.
const String kPasswordRequirementHint =
    'At least 7 characters, including a number (0-9)\n'
    'අවම වශයෙන් අක්ෂර 7ක්, අංකයක් (0-9) සමඟ';

const String kPasswordTooShortMessage =
    'Password must be at least 7 characters long.\n'
    'මුරපදය අවම වශයෙන් අක්ෂර 7ක් දිග විය යුතුය.';

const String kPasswordNeedsDigitMessage =
    'Password must contain at least one number (0-9).\n'
    'මුරපදයේ අවම වශයෙන් එක් අංකයක් (0-9) තිබිය යුතුය.';

/// Shown when Firebase rejects a password (`weak-password` or
/// `password-does-not-meet-requirements`).
const String kPasswordPolicyMessage =
    'Password must be at least 7 characters and include a number (0-9).\n'
    'මුරපදය අවම වශයෙන් අක්ෂර 7ක් විය යුතු අතර අංකයක් (0-9) ද තිබිය යුතුය.';

/// Returns an error message if [password] breaks the policy, otherwise null.
/// Usable directly as a `TextFormField.validator`.
String? validatePassword(String? password) {
  final p = password ?? '';
  if (p.length < kMinPasswordLength) return kPasswordTooShortMessage;
  if (!_digit.hasMatch(p)) return kPasswordNeedsDigitMessage;
  return null;
}

// Change-password screen messages.

const String kCurrentPasswordRequiredMessage =
    'Please enter your current password.\n'
    'කරුණාකර ඔබගේ වත්මන් මුරපදය ඇතුළත් කරන්න.';

const String kCurrentPasswordWrongMessage =
    'Your current password is incorrect.\n'
    'ඔබගේ වත්මන් මුරපදය වැරදියි.';

const String kPasswordSameAsCurrentMessage =
    'New password must be different from your current password.\n'
    'නව මුරපදය වත්මන් මුරපදයට වඩා වෙනස් විය යුතුය.';

const String kPasswordMismatchMessage =
    'Passwords don’t match.\n'
    'මුරපද නොගැළපේ.';

const String kPasswordUpdatedMessage =
    'Password updated.\n'
    'මුරපදය යාවත්කාලීන කරන ලදී.';
