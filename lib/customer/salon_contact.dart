// lib/customer/salon_contact.dart
//
// The salon's public contact details and the Website / Call / Direction /
// Share actions on the salon screen. Change the details here only.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class SalonContact {
  SalonContact._();

  static const String name = 'Divine Aesthetics & Beauty';
  static const String website = 'https://divineaestheticsbeautycrewe.com';
  static const String phoneDisplay = '07379 316432';
  static const String phoneE164 = '+447379316432';
  static const String address = '32 West St, Crewe, CW1 3HA, UK';

  static String get shareText =>
      '$name - 32 West St, Crewe, CW1 3HA | Call: $phoneDisplay | $website';

  static Future<void> openWebsite(BuildContext context) =>
      _launch(context, Uri.parse(website), 'Couldn’t open the website.');

  static Future<void> call(BuildContext context) => _launch(
    context,
    Uri(scheme: 'tel', path: phoneE164),
    'Calling isn’t available on this device. Our number is $phoneDisplay.',
  );

  /// Directions in the phone's own maps app: Apple Maps on iOS, Google Maps
  /// (app if installed, otherwise the browser) everywhere else.
  static Future<void> openDirections(BuildContext context) async {
    final apple = Uri.https('maps.apple.com', '/', {'daddr': address});
    final google = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': address,
    });
    final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    if (isIOS && await _tryLaunch(apple)) return;
    if (!context.mounted) return;
    await _launch(context, google, 'Couldn’t open maps. We’re at $address.');
  }

  /// Native share sheet. [origin] is the tapped button, which iPad needs to
  /// position the share popover.
  static Future<void> share(BuildContext context, {Rect? origin}) async {
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: shareText,
          subject: name,
          sharePositionOrigin: origin,
        ),
      );
    } catch (_) {
      if (context.mounted) _snack(context, 'Couldn’t open sharing.');
    }
  }

  // ── helpers ──

  static Future<bool> _tryLaunch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _launch(
    BuildContext context,
    Uri uri,
    String failMessage,
  ) async {
    if (!await _tryLaunch(uri) && context.mounted) _snack(context, failMessage);
  }

  static void _snack(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}
