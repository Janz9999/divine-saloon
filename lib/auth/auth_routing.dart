// lib/auth/auth_routing.dart
//
// Where a signed-in user goes, shared by login, sign-up, app startup and the
// "Verify your email" screen.
//
// Email verification rule: CUSTOMERS who sign in with email + password must
// verify their address before using the app. Staff (manager / worker)
// accounts are created by the salon and are exempt, so existing staff logins
// keep working. Other providers (Google, Apple — if added later) are exempt
// because they already verify the email address.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../customer/customer_nav.dart';
import '../data/session.dart';
import '../customer/salon_detail_screen.dart';
import '../manager/manager_shell.dart';
import '../worker/worker_shell.dart';

bool isStaffRole(String? role) => role == 'manager' || role == 'worker';

/// Signed in with email + password (as opposed to Google / Apple / phone).
bool usesPasswordSignIn(User user) =>
    user.providerData.any((p) => p.providerId == EmailAuthProvider.PROVIDER_ID);

/// True when [user] must verify their email before entering the app.
bool mustVerifyEmail(User? user, String? role) =>
    user != null &&
    !user.emailVerified &&
    usesPasswordSignIn(user) &&
    !isStaffRole(role);

/// The user's role from users/{uid}, or null if there's no profile.
Future<String?> fetchRole(String uid) async {
  final doc = await FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .get();
  return doc.data()?['role'] as String?;
}

/// The first screen of the app area for [role] (null = no valid role).
Route<void>? homeRouteForRole(String? role) => switch (role) {
  'customer' => MaterialPageRoute(
    settings: const RouteSettings(name: customerRootRoute),
    builder: (_) => const SalonDetailScreen(),
  ),
  'manager' => MaterialPageRoute(
    builder: (_) => const RequireRole('manager', child: ManagerShell()),
  ),
  'worker' => MaterialPageRoute(
    builder: (_) => const RequireRole('worker', child: WorkerShell()),
  ),
  _ => null,
};

/// The worker area opened on top of the manager area, for a manager who
/// also works as a specialist. Back returns to the manager screens.
Route<void> workerViewRoute() => MaterialPageRoute(
  builder: (_) => const RequireRole(
    'worker',
    orSpecialistManager: true,
    child: WorkerShell(),
  ),
);

/// Shows [child] only while the signed-in user's role (from their users/{uid}
/// document, which users can't edit) is [role]. Anyone else — e.g. a
/// customer, or staff whose role was changed while signed in — sees a
/// "no access" screen instead. The Firestore rules enforce the same thing on
/// the data, so this is the UI half of the lock.
///
/// [orSpecialistManager] also lets in a manager who works as a specialist
/// (used for the worker area). A manager can already read everything a
/// worker can, so this grants no extra data access.
class RequireRole extends StatelessWidget {
  final String role;
  final bool orSpecialistManager;
  final Widget child;
  const RequireRole(
    this.role, {
    super.key,
    required this.child,
    this.orSpecialistManager = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SessionUser?>(
      valueListenable: Session.instance.user,
      builder: (context, user, _) {
        if (user == null || user.role == null) {
          // Profile still loading (or signing out).
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (user.role == role ||
            (orSpecialistManager && user.worksAsSpecialist)) {
          return child;
        }
        return Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.lock_outline, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'You don’t have access to this area.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () async {
                      await FirebaseAuth.instance.signOut();
                      if (context.mounted) {
                        Navigator.popUntil(context, (r) => r.isFirst);
                      }
                    },
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
