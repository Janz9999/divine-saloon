// lib/customer/pinned_back_button.dart
//
// Circular translucent "<" back button that stays put while the page scrolls.
// Use it as the last child of a Stack that sits inside the page's SafeArea
// (so it never covers the status bar / Dynamic Island), above the scroll view:
//
//   SafeArea(child: Stack(children: [
//     SingleChildScrollView(...),
//     PinnedBackButton(left: 28, top: 22),
//   ]))

import 'package:flutter/material.dart';

class PinnedBackButton extends StatelessWidget {
  /// Where the visible circle's top-left corner goes, inside the safe area.
  final double left;
  final double top;

  /// Diameter of the visible circle.
  final double size;
  final double iconSize;
  final double opacity;

  /// Defaults to popping the current route.
  final VoidCallback? onPressed;

  /// Minimum tap target (Apple HIG / Material: 44–48 pt).
  static const double minTapTarget = 48;

  const PinnedBackButton({
    super.key,
    required this.left,
    required this.top,
    this.size = 44,
    this.iconSize = 28,
    this.opacity = 0.3,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    // Grow the tappable area around the circle without moving the circle.
    final hit = size < minTapTarget ? minTapTarget : size;
    final inset = (hit - size) / 2;
    return Positioned(
      left: left - inset,
      top: top - inset,
      child: Semantics(
        button: true,
        label: 'Back',
        child: GestureDetector(
          key: const Key('pinnedBackButton'),
          behavior: HitTestBehavior.opaque,
          onTap: onPressed ?? () => Navigator.maybePop(context),
          child: SizedBox(
            width: hit,
            height: hit,
            child: Center(
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: opacity),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.chevron_left,
                  color: Colors.white,
                  size: iconSize,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
