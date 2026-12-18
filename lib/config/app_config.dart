// lib/config/app_config.dart
//
// Build-time settings, passed with --dart-define-from-file so test and live
// Stripe keys never live in the source code:
//
//   flutter run   --dart-define-from-file=config/stripe.test.json
//   flutter build appbundle --dart-define-from-file=config/stripe.live.json
//
// Release builds made in Xcode (Product > Archive) read config/stripe.live.json
// by themselves: see ios/scripts/stripe_defines.sh.
//
// See config/stripe.example.json. Only the PUBLISHABLE key goes in the app;
// the secret key is a Firebase secret used by functions/index.js.

import 'package:flutter/foundation.dart';

class AppConfig {
  AppConfig._();

  /// pk_test_… or pk_live_…  (empty = payments switched off).
  static const String stripePublishableKey = String.fromEnvironment(
    'STRIPE_PUBLISHABLE_KEY',
  );

  /// Apple Pay merchant ID, e.g. merchant.com.divinesalon.app (optional).
  /// Leave empty until it's set up in the Apple Developer account + Xcode.
  static const String appleMerchantId = String.fromEnvironment(
    'STRIPE_MERCHANT_ID',
  );

  /// Business name shown in the Payment Sheet.
  static const String merchantDisplayName = 'Divine Aesthetics & Beauty';

  /// Public privacy policy (also enter this URL in App Store Connect and the
  /// Play Console). Default: the page in hosting/ on Firebase Hosting.
  static const String privacyPolicyUrl = String.fromEnvironment(
    'PRIVACY_POLICY_URL',
    defaultValue: 'https://divine-saloon.web.app/privacy.html',
  );

  /// Public account-deletion info page (Google Play asks for this link).
  static const String accountDeletionUrl = String.fromEnvironment(
    'ACCOUNT_DELETION_URL',
    defaultValue: 'https://divine-saloon.web.app/delete-account.html',
  );

  static bool get isStripeTestMode =>
      stripePublishableKey.startsWith('pk_test_');

  /// The Payment Sheet only exists on Android and iOS.
  static bool get paymentsSupportedOnThisDevice =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get paymentsEnabled =>
      stripePublishableKey.isNotEmpty && paymentsSupportedOnThisDevice;
}
