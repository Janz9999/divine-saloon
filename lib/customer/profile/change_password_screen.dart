// lib/customer/profile/change_password_screen.dart
//
// Settings → Password & security. Customers who sign in with email +
// password confirm their current password (Firebase needs a recent sign-in
// before updatePassword) and choose a new one that meets the password policy
// in auth/password_policy.dart.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../auth/auth_routing.dart';
import '../../auth/password_policy.dart';
import 'profile_ui.dart';

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  bool _sendingReset = false;

  /// Set when Firebase rejects the current password, shown under that field.
  String? _currentError;

  User? get _user => FirebaseAuth.instance.currentUser;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _currentError = null);
    if (!_formKey.currentState!.validate()) return;

    final user = _user;
    final email = user?.email;
    if (user == null || email == null) {
      showSnack(context, 'Please sign in again to change your password.');
      return;
    }

    setState(() => _saving = true);
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: _current.text),
      );
      await user.updatePassword(_new.text);
      if (!mounted) return;
      Navigator.pop(context);
      showSnack(context, kPasswordUpdatedMessage);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      switch (e.code) {
        case 'wrong-password':
        case 'invalid-credential':
        case 'invalid-login-credentials':
          setState(() => _currentError = kCurrentPasswordWrongMessage);
          _formKey.currentState!.validate();
        case 'weak-password':
        case 'password-does-not-meet-requirements':
          showSnack(context, kPasswordPolicyMessage);
        case 'too-many-requests':
          showSnack(context, 'Too many attempts. Please try again later.');
        case 'network-request-failed':
          showSnack(context, 'No internet connection. Please try again.');
        default:
          showSnack(
            context,
            e.message ?? 'Could not update your password. Please try again.',
          );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _sendReset() async {
    final email = _user?.email;
    if (_sendingReset || email == null) return;
    setState(() => _sendingReset = true);
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) {
        showSnack(context, 'A password reset link is on its way to $email.');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showSnack(context, e.message ?? 'Could not send the reset email.');
      }
    } finally {
      if (mounted) setState(() => _sendingReset = false);
    }
  }

  Widget get _visibilityToggle => IconButton(
    tooltip: _obscure ? 'Show passwords' : 'Hide passwords',
    icon: Icon(
      _obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
      color: PColors.muted,
    ),
    onPressed: () => setState(() => _obscure = !_obscure),
  );

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null || !usesPasswordSignIn(user)) {
      return const ProfilePage(
        title: 'Password & security',
        subtitle: 'Manage your sign-in.',
        backLabel: 'Settings',
        children: [
          SoftBox(
            title: 'No password to change',
            text:
                'You sign in without a password, so there is nothing to '
                'change here. Your sign-in is managed by the provider you '
                'used to join.',
          ),
        ],
      );
    }

    return Form(
      key: _formKey,
      child: ProfilePage(
        title: 'Password & security',
        subtitle: 'Choose a new password for ${user.email}.',
        backLabel: 'Settings',
        buttonLabel: _saving ? 'Updating…' : 'Update password',
        onButton: _saving ? null : _save,
        caption: 'You’ll stay signed in on this device.',
        children: [
          PField(
            label: 'Current password',
            controller: _current,
            obscure: _obscure,
            suffix: _visibilityToggle,
            validator: (v) {
              if ((v ?? '').isEmpty) return kCurrentPasswordRequiredMessage;
              return _currentError;
            },
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: LinkText(
                _sendingReset ? 'Sending…' : 'Forgot your current password?',
                size: 13,
                onTap: _sendingReset ? null : _sendReset,
              ),
            ),
          ),
          PField(
            label: 'New password',
            controller: _new,
            obscure: _obscure,
            helper: kPasswordRequirementHint,
            validator: (v) {
              final error = validatePassword(v);
              if (error != null) return error;
              if (v == _current.text) return kPasswordSameAsCurrentMessage;
              return null;
            },
          ),
          PField(
            label: 'Confirm new password',
            controller: _confirm,
            obscure: _obscure,
            validator: (v) => v == _new.text ? null : kPasswordMismatchMessage,
          ),
        ],
      ),
    );
  }
}
