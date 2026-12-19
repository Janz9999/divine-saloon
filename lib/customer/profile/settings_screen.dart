// lib/customer/profile/settings_screen.dart

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'change_password_screen.dart';
import 'profile_store.dart';
import 'profile_ui.dart';
import '../../config/app_config.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_text.dart';

/// Opens the public privacy policy (App Store / Play Store requirement).
Future<void> openPrivacyPolicy(BuildContext context) async {
  final ok = await launchUrl(
    Uri.parse(AppConfig.privacyPolicyUrl),
    mode: LaunchMode.inAppBrowserView,
  );
  if (!ok && context.mounted) {
    showSnack(context, 'Couldn’t open the privacy policy.');
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<void> _logOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PColors.bg,
        title: Text('Log out?', style: serif(22)),
        content: const Text('You can sign back in at any time.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stay'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Log out',
              style: TextStyle(color: PColors.brown),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await FirebaseAuth.instance.signOut();
    if (context.mounted) {
      Navigator.popUntil(
        context,
        (r) => r.isFirst,
      ); // back to the welcome screen
    }
  }

  /// Permanently deletes the account (App Store 5.1.1(v), Google Play).
  /// Done by the `deleteAccount` Cloud Function so it also removes the
  /// profile, photo and messages, cancels upcoming bookings and unpaid
  /// payments, and anonymises payment records the salon must keep.
  Future<void> _deleteAccount(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PColors.bg,
        title: Text('Delete your account?', style: serif(22)),
        content: const Text(
          'This permanently deletes your profile, photo, preferences and '
          'messages, and cancels any upcoming bookings. Deposits already '
          'paid are not refunded automatically — contact the salon first if '
          'you need one.\n\n'
          'We keep a record of past payments (amount and date only, without '
          'your name or phone number) because UK law requires it.\n\n'
          'This can’t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep account'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    );
    try {
      await FirebaseFunctions.instanceFor(region: 'europe-west2')
          .httpsCallable('deleteAccount')
          .call<Map<String, dynamic>>();
      // The Auth user is gone on the server; clear the local session too.
      await FirebaseAuth.instance.signOut();
      if (!context.mounted) return;
      Navigator.popUntil(context, (r) => r.isFirst); // welcome screen
      showSnack(context, 'Your account has been deleted.');
    } on FirebaseFunctionsException catch (e) {
      if (!context.mounted) return;
      Navigator.pop(context); // progress dialog
      showSnack(
        context,
        e.message ?? 'Couldn’t delete your account. Please try again.',
      );
    } catch (_) {
      if (!context.mounted) return;
      Navigator.pop(context);
      showSnack(
        context,
        'Couldn’t delete your account. Check your connection and try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = CustomerProfile.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) => ProfilePage(
        title: 'Settings',
        subtitle: 'Make Divine work for you.',
        children: [
          Text('Notifications', style: serif(22)),
          const SizedBox(height: 12),
          PCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Column(
              children: [
                _toggle(
                  'Appointment reminders',
                  'Stay on top of your next visit',
                  p.appointmentReminders,
                  (v) => p.update(() => p.appointmentReminders = v),
                ),
                const Divider(height: 1, color: PColors.border),
                _toggle(
                  'Offers & salon news',
                  'A little inspiration in your inbox',
                  p.offersAndNews,
                  (v) => p.update(() => p.offersAndNews = v),
                ),
                const Divider(height: 1, color: PColors.border),
                _toggle(
                  'Rewards updates',
                  'Know when a treat is ready',
                  p.rewardsUpdates,
                  (v) => p.update(() => p.rewardsUpdates = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
          Text('Account & support', style: serif(22)),
          const SizedBox(height: 12),
          PCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Column(
              children: [
                _link(
                  context,
                  'Password & security',
                  'Manage your sign-in',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ChangePasswordScreen(),
                    ),
                  ),
                ),
                const Divider(height: 1, color: PColors.border),
                _link(context, 'Language', 'English (UK)'),
                const Divider(height: 1, color: PColors.border),
                _link(context, 'Help & support', 'We’re here for you'),
                const Divider(height: 1, color: PColors.border),
                _link(
                  context,
                  'Privacy policy',
                  'How we care for your data',
                  onTap: () => openPrivacyPolicy(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 26),
          OutlinedButton(
            onPressed: () => _logOut(context),
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: PColors.brown,
              minimumSize: const Size.fromHeight(54),
              side: const BorderSide(color: PColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              textStyle: const TextStyle(
                fontFamily: AppFonts.body,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: const Text('Log out'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _deleteAccount(context),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.danger,
              minimumSize: const Size.fromHeight(48),
            ),
            child: const Text('Delete account'),
          ),
          const SizedBox(height: 18),
          const Text(
            'Divine Aesthetics & Beauty · Version 1.0.0',
            style: TextStyle(fontSize: 12.5, color: PColors.muted),
          ),
          const SizedBox(height: 40),
          const Center(
            child: Text(
              'A little care, every day.',
              style: TextStyle(color: PColors.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toggle(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 15, color: PColors.text),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 12, color: PColors.muted),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: PColors.green,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _link(
    BuildContext context,
    String title,
    String subtitle, {
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap ?? () => showSnack(context, '$title — coming soon'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 15, color: PColors.text),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 12, color: PColors.muted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: PColors.text),
          ],
        ),
      ),
    );
  }
}
