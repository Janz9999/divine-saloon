// lib/customer/receipt/receipt_actions.dart
//
// "Download receipt" button (plus "View Stripe receipt" when the booking has a
// verified Stripe receipt link). Shows nothing for unpaid bookings.

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_colors.dart';
import '../booking_store.dart';
import 'booking_receipt.dart';

class ReceiptActions extends StatefulWidget {
  final Booking booking;
  final Color color;

  const ReceiptActions({
    super.key,
    required this.booking,
    this.color = AppColors.accent,
  });

  @override
  State<ReceiptActions> createState() => _ReceiptActionsState();
}

class _ReceiptActionsState extends State<ReceiptActions> {
  bool _busy = false;

  void _snack(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Rect? _origin(BuildContext buttonContext) {
    final box = buttonContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _download(BuildContext buttonContext) async {
    if (_busy) return;
    final origin = _origin(buttonContext);
    setState(() => _busy = true);
    try {
      await shareReceiptPdf(
        BookingReceipt.fromBooking(widget.booking),
        origin: origin,
      );
    } catch (_) {
      if (mounted) _snack('Couldn’t create the receipt. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openStripe(Uri uri) async {
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) _snack('Couldn’t open the Stripe receipt.');
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    if (!BookingReceipt.isAvailableFor(b)) return const SizedBox.shrink();
    final stripeUri = BookingReceipt.verifiedStripeReceiptUri(b.receiptUrl);
    final color = widget.color;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: Builder(
            builder: (buttonContext) => OutlinedButton.icon(
              key: const Key('downloadReceipt'),
              onPressed: _busy ? null : () => _download(buttonContext),
              style: OutlinedButton.styleFrom(
                foregroundColor: color,
                backgroundColor: Colors.white,
                side: BorderSide(color: color.withValues(alpha: 0.5)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: _busy
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    )
                  : const Icon(Icons.receipt_long_outlined, size: 20),
              label: const Text(
                'Download receipt',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
        if (stripeUri != null)
          TextButton.icon(
            key: const Key('stripeReceipt'),
            onPressed: () => _openStripe(stripeUri),
            style: TextButton.styleFrom(foregroundColor: color),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('View Stripe receipt'),
          ),
      ],
    );
  }
}
