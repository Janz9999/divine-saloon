import 'package:flutter/material.dart';

import 'salon_messages.dart' show MessageBadge;
import '../theme/app_colors.dart';
import 'customer_nav.dart';
import 'profile/profile_ui.dart' show openProfile;
import 'activity_screen.dart';
import 'gallery_store.dart';
import 'salon_contact.dart';
import 'specialists.dart';

class SalonDetailScreen extends StatefulWidget {
  const SalonDetailScreen({super.key});

  @override
  State<SalonDetailScreen> createState() => _SalonDetailScreenState();
}

class _SalonDetailScreenState extends State<SalonDetailScreen> {
  String selectedCategory = 'ALL';
  final Stream<List<Specialist>> _specialists = Specialist.streamActive();

  final List<String> categories = galleryCategories;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Image.network(
                          'https://images.unsplash.com/photo-1560066984-138dadb4c035?q=80&w=800',
                          height: 220,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Divine Aesthetics & Beauty',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.black,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Row(
                            children: [
                              Text(
                                'Charmaine ',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.text,
                                ),
                              ),
                              Text(
                                '(Owner)',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          const Row(
                            children: [
                              Icon(
                                Icons.location_on_outlined,
                                size: 16,
                                color: AppColors.muted,
                              ),
                              SizedBox(width: 4),
                              Text(
                                '32 West St, Crewe CW1 3HA',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Row(
                            children: [
                              Text(
                                '4.9 ',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black,
                                ),
                              ),
                              Icon(
                                Icons.star_outline,
                                size: 18,
                                color: AppColors.gold,
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _buildActionButton(
                                Icons.language,
                                'Website',
                                (_) => SalonContact.openWebsite(context),
                              ),
                              _buildActionButton(
                                Icons.phone_outlined,
                                'Call',
                                (_) => SalonContact.call(context),
                              ),
                              _buildActionButton(
                                Icons.location_on_outlined,
                                'Direction',
                                (_) => SalonContact.openDirections(context),
                              ),
                              _buildActionButton(
                                Icons.share_outlined,
                                'Share',
                                (origin) =>
                                    SalonContact.share(context, origin: origin),
                              ),
                            ],
                          ),
                          const SizedBox(height: 28),
                          const Text(
                            'Choose Specialist',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: Colors.black,
                            ),
                          ),
                          const SizedBox(height: 16),
                          _buildSpecialists(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Divider(thickness: 1, height: 1),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 38,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: categories.length,
                        itemBuilder: (context, index) {
                          final category = categories[index];
                          final isSelected = selectedCategory == category;

                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                selectedCategory = isSelected
                                    ? 'ALL'
                                    : category;
                              });
                            },
                            child: Container(
                              margin: const EdgeInsets.only(right: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Colors.black
                                    : AppColors.surface,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: isSelected
                                      ? Colors.black
                                      : AppColors.border,
                                ),
                              ),
                              child: Text(
                                category,
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : AppColors.text,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Photos posted by the manager (Manager › Gallery).
                    ValueListenableBuilder<List<GalleryPost>>(
                      valueListenable: GalleryStore.instance.posts,
                      builder: (context, _, _) {
                        final shown = GalleryStore.instance.filtered(
                          selectedCategory,
                        );
                        if (shown.isEmpty) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 40),
                            child: Center(
                              child: Text(
                                'No photos in this category yet.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.muted,
                                ),
                              ),
                            ),
                          );
                        }
                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: shown.length,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 3,
                                mainAxisSpacing: 3,
                                childAspectRatio: 1.0,
                              ),
                          itemBuilder: (context, index) => GestureDetector(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    GalleryPhotoScreen(post: shown[index]),
                              ),
                            ),
                            child: ColoredBox(
                              color: AppColors.border,
                              child: GalleryImage(shown[index]),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),

            // UPDATED BOTTOM NAVIGATION BAR WITH WORKING HOME BUTTON
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  // Search Icon (Active on Salon Detail Screen)
                  IconButton(
                    icon: const Icon(
                      Icons.search,
                      color: Colors.black,
                      size: 28,
                    ),
                    onPressed: () {},
                  ),

                  // Home Icon -> Navigates to CustomerHomeScreen
                  IconButton(
                    icon: const Icon(
                      Icons.home_outlined,
                      color: AppColors.muted,
                      size: 28,
                    ),
                    onPressed: () => goCustomerHome(context),
                  ),

                  // Bookmark Icon
                  IconButton(
                    icon: const MessageBadge(
                      child: Icon(
                        Icons.bookmark_border,
                        color: AppColors.muted,
                        size: 28,
                      ),
                    ),
                    onPressed: () => openActivity(context),
                  ),

                  // Profile Icon
                  IconButton(
                    icon: const Icon(
                      Icons.person_outline,
                      color: AppColors.muted,
                      size: 28,
                    ),
                    onPressed: () => openProfile(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Live list of the salon's specialists (Firestore `specialists`), with
  /// "Any available" first. The pick goes to [SpecialistChoice.selected],
  /// which the booking flow sends to the server as workerId.
  Widget _buildSpecialists() {
    return StreamBuilder<List<Specialist>>(
      stream: _specialists,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Couldn’t load our team right now.',
              style: TextStyle(fontSize: 13, color: AppColors.muted),
            ),
          );
        }
        if (!snap.hasData) {
          return const SizedBox(
            height: 96,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final team = snap.data!;
        return ValueListenableBuilder<Specialist?>(
          valueListenable: SpecialistChoice.selected,
          builder: (context, chosen, _) {
            // Drop a choice that's no longer on the team.
            final current = team.where((s) => s.id == chosen?.id).firstOrNull;
            if (chosen != null && current == null) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => SpecialistChoice.selected.value = null,
              );
            }
            final picked = current;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 96,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: team.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 18),
                    itemBuilder: (context, i) {
                      final s = i == 0 ? null : team[i - 1];
                      return _specialistChip(s, picked?.id == s?.id);
                    },
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  picked == null ? kAnySpecialistLabel : 'About ${picked.name}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                if (picked != null && picked.position.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    picked.position,
                    style: const TextStyle(fontSize: 13, color: AppColors.gold),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  picked == null
                      ? (team.isEmpty
                            ? 'Book any treatment and the salon will match you with the right person.'
                            : 'No preference? We’ll match you with the right person for your treatment.')
                      : (picked.bio.isNotEmpty
                            ? picked.bio
                            : '${picked.firstName} is part of the Divine team.'),
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.muted,
                    height: 1.4,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _specialistChip(Specialist? s, bool isSelected) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: s == null ? kAnySpecialistLabel : s.name,
      child: GestureDetector(
        // Opaque so taps on the gaps around the avatar/name also select.
        behavior: HitTestBehavior.opaque,
        onTap: () => SpecialistChoice.selected.value = s,
        child: SizedBox(
          width: 68,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? Colors.black : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: SpecialistAvatar(s, size: 60),
              ),
              const SizedBox(height: 8),
              Text(
                s == null ? 'Any' : s.firstName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected ? Colors.black : AppColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [onTap] gets the button's on-screen rectangle (used to anchor the iPad
  /// share popover).
  Widget _buildActionButton(
    IconData icon,
    String label,
    void Function(Rect? origin) onTap,
  ) {
    return Builder(
      builder: (btnContext) => Semantics(
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            final box = btnContext.findRenderObject() as RenderBox?;
            onTap(
              box == null ? null : box.localToGlobal(Offset.zero) & box.size,
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: _actionButtonBody(icon, label),
          ),
        ),
      ),
    );
  }

  Widget _actionButtonBody(IconData icon, String label) {
    return Column(
      children: [
        Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: Colors.black, size: 22),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.muted),
        ),
      ],
    );
  }
}
