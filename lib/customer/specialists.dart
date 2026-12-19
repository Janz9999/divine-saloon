// lib/customer/specialists.dart
//
// The salon's real specialists (workers), streamed from the public
// `specialists/{uid}` collection. That collection is filled by the
// syncSpecialistProfile Cloud Function from each worker's users/{uid}
// profile, with public fields only (customers can't read users/{uid}).
//
// The customer's choice is kept in [SpecialistChoice.selected] so the
// booking flow can pick it up (null = "Any available").

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

class Specialist {
  final String id; // the worker's uid
  final String name;
  final String position;
  final String bio;
  final String skills;
  final String? photoUrl;

  const Specialist({
    required this.id,
    required this.name,
    this.position = '',
    this.bio = '',
    this.skills = '',
    this.photoUrl,
  });

  String get firstName => name.trim().split(RegExp(r'\s+')).first;

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) return '?';
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  static Specialist fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    final url = d['photoUrl'] as String?;
    return Specialist(
      id: doc.id,
      name: (d['name'] as String?)?.trim().isNotEmpty == true
          ? (d['name'] as String).trim()
          : 'Specialist',
      position: d['position'] as String? ?? '',
      bio: d['bio'] as String? ?? '',
      skills: d['skills'] as String? ?? '',
      photoUrl: (url != null && url.isNotEmpty) ? url : null,
    );
  }

  /// Admin / test accounts (e.g. "superadmin", "Test Worker") that were
  /// given a staff role but aren't real specialists customers can book.
  /// The proper fix for a real person is `active: false` on users/{uid}.
  static final RegExp _adminOrTest = RegExp(
    r'super\s*admin|\badmin\b|\btest(er|ing)?\b|\bdemo\b|\bdummy\b',
    caseSensitive: false,
  );

  bool get isAdminOrTestAccount =>
      _adminOrTest.hasMatch(name) || _adminOrTest.hasMatch(position);

  /// Active specialists customers can choose, A–Z, live.
  static Stream<List<Specialist>> streamActive() => FirebaseFirestore.instance
      .collection('specialists')
      .where('active', isEqualTo: true)
      .snapshots()
      .map(
        (snap) =>
            [for (final d in snap.docs) Specialist.fromDoc(d)]
                .where((s) => !s.isAdminOrTestAccount)
                .toList()
              ..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              ),
      );
}

/// Shown (and stored as specialistName) when the customer picked "Any".
const String kAnySpecialistLabel = 'Any available specialist';

/// The specialist the customer picked on the salon screen (null = any).
class SpecialistChoice {
  SpecialistChoice._();
  static final ValueNotifier<Specialist?> selected = ValueNotifier(null);
}

/// Round photo, or initials on a soft background when there's no photo (or
/// it fails to load).
class SpecialistAvatar extends StatelessWidget {
  final Specialist? specialist; // null = "Any available"
  final double size;
  const SpecialistAvatar(this.specialist, {super.key, this.size = 60});

  @override
  Widget build(BuildContext context) {
    final s = specialist;
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: AppColors.gold.withValues(alpha: 0.15),
      child: s == null
          ? Icon(
              Icons.groups_outlined,
              color: AppColors.gold,
              size: size * 0.45,
            )
          : Text(
              s.initials,
              style: TextStyle(
                color: AppColors.gold,
                fontSize: size * 0.34,
                fontWeight: FontWeight.w700,
              ),
            ),
    );
    final url = s?.photoUrl;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: url == null
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : fallback,
              ),
      ),
    );
  }
}
