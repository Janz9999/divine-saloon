// lib/auth/verify_email_screen.dart
//
// Shown to customers who signed up with email + password until they click
// the link Firebase emails them (see auth_routing.dart → mustVerifyEmail).
// Reached from sign-up, from login, and on app startup.
//
// When verified, the stack is rebuilt as [Welcome, <role's home>] so that
// logging out (popUntil isFirst) still lands on the Welcome screen.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../main.dart' show AuthScreen, WelcomeScreen;
import '../theme/app_colors.dart';
import 'auth_routing.dart';

/// Firebase rate-limits verification emails; one per minute is plenty.
const Duration _resendCooldown = Duration(seconds: 60);

class VerifyEmailScreen extends StatefulWidget {
  /// True right after sign-up, when an email has just been sent.
  final bool emailJustSent;

  const VerifyEmailScreen({super.key, this.emailJustSent = false});

  /// When the last verification email was sent (kept across screens, so
  /// leaving and coming back doesn't reset the cooldown).
  static DateTime? lastSentAt;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen>
    with WidgetsBindingObserver {
  Timer? _ticker;
  int _secondsLeft = 0;
  bool _checking = false;
  bool _sending = false;

  String get _email => FirebaseAuth.instance.currentUser?.email ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.emailJustSent) VerifyEmailScreen.lastSentAt = DateTime.now();
    _startCooldownTicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  /// Coming back from the mail app: check quietly in case they just verified.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkVerified(quiet: true);
  }

  // ───────────────────────── Cooldown ─────────────────────────

  void _startCooldownTicker() {
    _ticker?.cancel();
    _updateSecondsLeft();
    if (_secondsLeft == 0) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(_updateSecondsLeft);
      if (_secondsLeft == 0) t.cancel();
    });
  }

  void _updateSecondsLeft() {
    final last = VerifyEmailScreen.lastSentAt;
    final left = last == null
        ? 0
        : _resendCooldown.inSeconds - DateTime.now().difference(last).inSeconds;
    _secondsLeft = left.clamp(0, _resendCooldown.inSeconds);
  }

  // ───────────────────────── Actions ─────────────────────────

  void _snack(String text, {Color color = AppColors.text}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), backgroundColor: color));
  }

  Future<void> _resend() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _sending || _secondsLeft > 0) return;
    setState(() => _sending = true);
    try {
      await user.sendEmailVerification();
      VerifyEmailScreen.lastSentAt = DateTime.now();
      _snack('Verification email sent to $_email.', color: Colors.green);
    } on FirebaseAuthException catch (e) {
      if (e.code == 'too-many-requests') {
        // Firebase is throttling us — wait out a full cooldown before retrying.
        VerifyEmailScreen.lastSentAt = DateTime.now();
        _snack(
          'Too many emails sent. Please wait a minute, and check your spam folder.',
          color: AppColors.danger,
        );
      } else if (e.code == 'network-request-failed') {
        _snack(
          'No internet connection. Please try again.',
          color: AppColors.danger,
        );
      } else {
        _snack(
          e.message ?? 'Could not send the email. Please try again.',
          color: AppColors.danger,
        );
      }
    } catch (_) {
      _snack(
        'Could not send the email. Please try again.',
        color: AppColors.danger,
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _startCooldownTicker();
      }
    }
  }

  /// "I've verified my email": refresh the user from Firebase and continue
  /// into the app if the address is now verified.
  Future<void> _checkVerified({bool quiet = false}) async {
    if (_checking) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (!quiet) _goToWelcome();
      return;
    }
    setState(() => _checking = true);
    try {
      await user.reload();
      final fresh = FirebaseAuth.instance.currentUser;
      if (fresh?.emailVerified != true) {
        if (!quiet) {
          _snack(
            'Not verified yet. Tap the link in the email we sent to $_email, then try again.',
          );
        }
        return;
      }
      // Refresh the ID token so the server (Cloud Functions) also sees
      // email_verified = true straight away.
      await fresh!.getIdToken(true);
      final role = await fetchRole(fresh.uid);
      if (!mounted) return;
      final home = homeRouteForRole(role);
      if (home == null) {
        await FirebaseAuth.instance.signOut();
        _goToWelcome();
        _snack(
          'Your account has no valid role assigned. Please contact the salon.',
        );
        return;
      }
      final nav = Navigator.of(context);
      nav.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
        (_) => false,
      );
      nav.push(home);
    } on FirebaseAuthException catch (e) {
      if (const {
        'user-not-found',
        'user-disabled',
        'user-token-expired',
      }.contains(e.code)) {
        // Account deleted / disabled meanwhile — start again.
        await FirebaseAuth.instance.signOut();
        _goToWelcome();
        _snack('Please sign in again.');
      } else if (!quiet) {
        _snack(
          e.code == 'network-request-failed'
              ? 'No internet connection. Please try again.'
              : (e.message ?? 'Could not check right now. Please try again.'),
          color: AppColors.danger,
        );
      }
    } catch (_) {
      if (!quiet) {
        _snack(
          'Could not check right now. Please try again.',
          color: AppColors.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// "Sign out / use a different email": back to the sign-up form.
  Future<void> _signOut() async {
    await FirebaseAuth.instance.signOut();
    VerifyEmailScreen.lastSentAt = null;
    if (!mounted) return;
    final nav = Navigator.of(context);
    nav.pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
      (_) => false,
    );
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const AuthScreen(startWithSignUp: true),
      ),
    );
  }

  void _goToWelcome() {
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
      (_) => false,
    );
  }

  // ───────────────────────── UI ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final canResend = _secondsLeft == 0 && !_sending;
    return PopScope(
      // No way "back" into the app without verifying — use Sign out instead.
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
            children: [
              Center(
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: AppColors.gold.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.mark_email_unread_outlined,
                    color: AppColors.gold,
                    size: 38,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'Verify your email',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                widget.emailJustSent
                    ? 'We’ve sent a verification link to'
                    : 'Please verify your email address before continuing. '
                          'We sent a link to',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: AppColors.muted),
              ),
              const SizedBox(height: 4),
              Text(
                _email,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Step(
                      n: 1,
                      text: 'Open your inbox and find the email from Divine.',
                    ),
                    SizedBox(height: 10),
                    _Step(
                      n: 2,
                      text: 'Can’t see it? Check your spam or junk folder — it can take a minute or two to arrive.',
                    ),
                    SizedBox(height: 10),
                    _Step(
                      n: 3,
                      text: 'Tap the link in the email, then come back here.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              SizedBox(
                height: 54,
                child: FilledButton(
                  onPressed: _checking ? null : () => _checkVerified(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.gold,
                    disabledBackgroundColor: AppColors.gold.withValues(
                      alpha: 0.6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _checking
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'I’ve verified my email',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 50,
                child: OutlinedButton(
                  onPressed: canResend ? _resend : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.text,
                    side: const BorderSide(color: AppColors.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    _sending
                        ? 'Sending…'
                        : _secondsLeft > 0
                        ? 'Resend email in ${_secondsLeft}s'
                        : 'Resend verification email',
                  ),
                ),
              ),
              const SizedBox(height: 20),
              TextButton(
                onPressed: _signOut,
                style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                child: const Text('Sign out / use a different email'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int n;
  final String text;
  const _Step({required this.n, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.gold,
            shape: BoxShape.circle,
          ),
          child: Text(
            '$n',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.text,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
