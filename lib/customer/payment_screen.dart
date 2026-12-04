// lib/customer/payment_screen.dart
//
// "Pay deposit" screen shown after tapping Book Now.
//
// Payments use Stripe's native Payment Sheet (flutter_stripe):
//  1. The app asks the `createBookingPaymentIntent` Cloud Function for a
//     PaymentIntent. The server sets the amount (£10 in pence) and currency
//     (GBP), so they can't be changed from the app. No booking exists yet.
//  2. The Payment Sheet takes the card / Apple Pay / Google Pay payment.
//     Card details go straight to Stripe and never touch this app.
//  3. The app asks `confirmBookingPayment` to check with Stripe that the
//     payment really succeeded; only then does the server create the booking
//     (`bookings/{ref}`, with paymentStatus 'paid', paymentIntentId,
//     amountPaid and currency 'gbp').
//  If the customer closes the sheet or it fails, `cancelBookingPayment`
//  cancels the PaymentIntent — nothing is charged and no booking is made.
//  If the app dies right after paying, Stripe's webhook still creates the
//  booking. See functions/index.js.

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import 'salon_messages.dart' show MessageBadge;
import '../config/app_config.dart';
import '../theme/app_colors.dart';
import 'customer_nav.dart';
import 'profile/profile_ui.dart' show openProfile;
import 'activity_screen.dart';
import 'booking_store.dart';
import 'profile/profile_store.dart';
import 'specialists.dart';

/// Must match the region in functions/index.js.
const String _functionsRegion = 'europe-west2';

class PaymentScreen extends StatefulWidget {
  final String serviceName;
  final int? servicePrice; // null = POA
  final DateTime date;
  final String time;
  final double deposit;

  /// Chosen specialist (null = any available). Sent as workerId.
  final Specialist? specialist;

  const PaymentScreen({
    super.key,
    required this.serviceName,
    required this.servicePrice,
    required this.date,
    required this.time,
    required this.deposit,
    this.specialist,
  });

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

/// ready → preparing (creating PaymentIntent) → paying (sheet open)
///       → finishing (paid, server creating the booking)
enum _Stage { ready, preparing, paying, finishing }

class _PaymentScreenState extends State<PaymentScreen> {
  // Colours from the design
  static const Color _bg = AppColors.bg;
  static const Color _blue = AppColors.accent;
  static const Color _text = AppColors.text;
  static const Color _muted = AppColors.muted;
  static const Color _border = AppColors.border;
  static const Color _infoBg = AppColors.accentSoft;

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  static const List<String> _weekdays = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  final _phoneCtrl = TextEditingController(
    text: CustomerProfile.instance.phone,
  );
  final _phoneKey = GlobalKey<FormFieldState<String>>();

  final _functions = FirebaseFunctions.instanceFor(region: _functionsRegion);

  _Stage _stage = _Stage.ready;

  /// payments/{id} for the attempt in progress (null when idle).
  String? _paymentId;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _paymentSub;

  @override
  void dispose() {
    // Left the screen before paying: cancel the PaymentIntent so it can't be
    // charged without a booking. (Once paid, the server owns the booking.)
    final paymentId = _paymentId;
    if (paymentId != null && _stage != _Stage.finishing) {
      _cancelOnServer(paymentId);
    }
    _paymentSub?.cancel();
    _phoneCtrl.dispose();
    super.dispose();
  }

  /// Deposit in pence (Stripe's smallest GBP unit).
  int get _depositPence => (widget.deposit * 100).round();

  String get _depositLabel => widget.deposit == widget.deposit.roundToDouble()
      ? '£${widget.deposit.toStringAsFixed(0)}'
      : '£${widget.deposit.toStringAsFixed(2)}';

  String get _isoDate => Booking.dateKey(widget.date);

  void _showMessage(String text, {Color color = AppColors.danger}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text), backgroundColor: color));
  }

  // ───────────────────────── Payment ─────────────────────────

  Future<void> _startPayment() async {
    if (_stage != _Stage.ready) return;
    if (!AppConfig.paymentsEnabled) {
      _showMessage(
        AppConfig.paymentsSupportedOnThisDevice
            ? 'Payments aren\'t set up in this build of the app yet.'
            : 'Please use the Divine app on your phone to pay your deposit.',
      );
      return;
    }
    if (!_phoneKey.currentState!.validate()) return;
    final phone = _phoneCtrl.text.trim();
    if (phone != CustomerProfile.instance.phone) {
      CustomerProfile.instance.update(
        () => CustomerProfile.instance.phone = phone,
      );
    }

    setState(() => _stage = _Stage.preparing);

    // Step 1: PaymentIntent from the server.
    final String paymentId;
    final String clientSecret;
    try {
      final result = await _functions
          .httpsCallable('createBookingPaymentIntent')
          .call<Map<String, dynamic>>({
            'serviceName': widget.serviceName,
            'servicePrice': widget.servicePrice,
            'date': _isoDate,
            'time': widget.time,
            'phone': phone,
            'customerName': CustomerProfile.instance.fullName,
            'amount': _depositPence, // checked against the server's price
            'currency': 'gbp',
            'workerId': widget.specialist?.id, // checked on the server
          });
      paymentId = result.data['paymentId'] as String;
      clientSecret = result.data['clientSecret'] as String;
    } on FirebaseFunctionsException catch (e) {
      _backToReady(
        e.message ?? 'Could not start the payment. Please try again.',
      );
      return;
    } catch (_) {
      _backToReady(
        'Could not start the payment. Check your connection and try again.',
      );
      return;
    }
    _paymentId = paymentId;

    // Step 2: Payment Sheet.
    try {
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: _sheetParams(clientSecret),
      );
      if (!mounted) return;
      setState(() => _stage = _Stage.paying);
      await Stripe.instance.presentPaymentSheet();
    } on StripeException catch (e) {
      _abandonAttempt(
        e.error.code == FailureCode.Canceled
            ? 'Payment cancelled. No money was taken.'
            : (e.error.localizedMessage ??
                  'The payment didn\'t go through. No money was taken.'),
        color: e.error.code == FailureCode.Canceled
            ? AppColors.muted
            : AppColors.danger,
      );
      return;
    } catch (_) {
      _abandonAttempt('The payment didn\'t go through. No money was taken.');
      return;
    }

    // Step 3: paid → the server checks with Stripe and creates the booking.
    if (!mounted) return;
    setState(() => _stage = _Stage.finishing);
    _listenForBooking(paymentId); // backup: the webhook may finish first
    await _confirmOnServer(paymentId);
  }

  SetupPaymentSheetParameters _sheetParams(String clientSecret) {
    final profile = CustomerProfile.instance;
    return SetupPaymentSheetParameters(
      paymentIntentClientSecret: clientSecret,
      merchantDisplayName: AppConfig.merchantDisplayName,
      billingDetails: BillingDetails(
        name: profile.fullName.trim().isEmpty ? null : profile.fullName.trim(),
        email: profile.email.trim().isEmpty ? null : profile.email.trim(),
        phone: _phoneCtrl.text.trim(),
      ),
      applePay: AppConfig.appleMerchantId.isEmpty
          ? null
          : const PaymentSheetApplePay(merchantCountryCode: 'GB'),
      googlePay: PaymentSheetGooglePay(
        merchantCountryCode: 'GB',
        currencyCode: 'GBP',
        testEnv: AppConfig.isStripeTestMode,
      ),
      appearance: const PaymentSheetAppearance(
        colors: PaymentSheetAppearanceColors(primary: AppColors.accent),
      ),
    );
  }

  /// Ask the server to verify the payment with Stripe and create the booking.
  Future<void> _confirmOnServer(String paymentId) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final result = await _functions
            .httpsCallable('confirmBookingPayment')
            .call<Map<String, dynamic>>({'paymentId': paymentId});
        final ref = result.data['bookingRef'] as String?;
        if (ref != null) {
          await _onBooked(ref);
          return;
        }
        // e.g. "processing": keep listening; the webhook will finish it.
        break;
      } on FirebaseFunctionsException catch (e) {
        if (e.code == 'internal' || e.code == 'not-found') {
          _paymentSub?.cancel();
          _paymentId = null;
          if (!mounted) return;
          setState(() => _stage = _Stage.ready);
          _showMessage(
            e.message ?? 'Something went wrong. Please contact the salon.',
          );
          return;
        }
        await Future<void>.delayed(Duration(seconds: 1 + attempt));
      } catch (_) {
        await Future<void>.delayed(Duration(seconds: 1 + attempt));
      }
    }
    // Paid, but we couldn't confirm right now. The payments listener (and the
    // webhook behind it) will still finish — give it a little time.
    await Future<void>.delayed(const Duration(seconds: 15));
    if (!mounted || _stage != _Stage.finishing) return;
    _paymentSub?.cancel();
    _paymentId = null;
    _showMessage(
      'Payment received! Your booking will appear in My bookings shortly.',
      color: _blue,
    );
    Navigator.popUntil(context, isCustomerRoot);
  }

  /// Backup: Stripe's webhook marks payments/{id} as paid with its bookingRef.
  void _listenForBooking(String paymentId) {
    _paymentSub?.cancel();
    _paymentSub = FirebaseFirestore.instance
        .collection('payments')
        .doc(paymentId)
        .snapshots()
        .listen((snap) {
          final ref = snap.data()?['bookingRef'] as String?;
          if (ref != null) _onBooked(ref);
        }, onError: (_) {});
  }

  /// Sheet closed / failed: cancel the PaymentIntent and go back to the form.
  void _abandonAttempt(String message, {Color color = AppColors.danger}) {
    final paymentId = _paymentId;
    _paymentId = null;
    if (paymentId != null) _cancelOnServer(paymentId);
    _backToReady(message, color: color);
  }

  /// Fire-and-forget cancel. If it fails, cleanupAbandonedPayments (hourly)
  /// cancels the PaymentIntent instead. If the customer had in fact paid, the
  /// server creates the booking rather than cancelling.
  void _cancelOnServer(String paymentId) {
    unawaited(
      _functions
          .httpsCallable('cancelBookingPayment')
          .call<Map<String, dynamic>>({'paymentId': paymentId})
          .then((_) {}, onError: (_) {}),
    );
  }

  void _backToReady(String message, {Color color = AppColors.danger}) {
    if (!mounted) return;
    setState(() => _stage = _Stage.ready);
    _showMessage(message, color: color);
  }

  /// The server created the booking → show it.
  bool _shown = false;
  Future<void> _onBooked(String bookingRef) async {
    if (_shown || !mounted) return;
    _shown = true;
    await _paymentSub?.cancel();
    _paymentSub = null;
    _paymentId = null;

    Booking? booking = BookingStore.instance.find(bookingRef);
    for (var attempt = 0; booking == null && attempt < 3; attempt++) {
      try {
        booking = await BookingStore.instance.fetch(bookingRef);
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    if (!mounted) return;

    if (booking == null) {
      // Paid and booked, but couldn't load it right now — it's safe in Firestore.
      _showMessage(
        'Payment received! Your booking $bookingRef will appear in My bookings shortly.',
        color: _blue,
      );
      Navigator.popUntil(context, isCustomerRoot);
      return;
    }

    // Show "Booking confirmed" (back arrow goes to My bookings, not the payment form).
    final confirmed = booking;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) =>
            BookingDetailScreen(booking: confirmed, justBooked: true),
      ),
      isCustomerRoot,
    );
  }

  String _formatDate(DateTime d) =>
      '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

  // ───────────────────────── UI ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final busy = _stage != _Stage.ready;
    return PopScope(
      // No leaving while the sheet is open or the booking is being created.
      canPop: !busy,
      child: Scaffold(
        backgroundColor: _bg,
        bottomNavigationBar: _buildBottomNav(),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              _buildTopBar(),
              const SizedBox(height: 18),
              const Text(
                'Pay your deposit',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: _text,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Pay your deposit to confirm your booking.',
                style: TextStyle(fontSize: 14, color: _muted),
              ),
              const SizedBox(height: 18),
              _buildSummary(),
              const SizedBox(height: 22),
              _buildContact(),
              const SizedBox(height: 22),
              _buildHowYouPay(),
              const SizedBox(height: 22),
              if (_stage == _Stage.finishing)
                _buildFinishingPanel()
              else
                _buildPayButton(),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  'Only the $_depositLabel deposit is charged today.',
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Row(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => Navigator.maybePop(context),
          child: const Padding(
            padding: EdgeInsets.all(4),
            child: Icon(Icons.arrow_back, color: _text, size: 22),
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'Payment',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: _text,
          ),
        ),
      ],
    );
  }

  // Booking summary card
  Widget _buildSummary() {
    final price = widget.servicePrice;
    return _whiteBox(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.spa_outlined,
                  color: AppColors.accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.serviceName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: _text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_formatDate(widget.date)} · ${widget.time}',
                      style: const TextStyle(fontSize: 12.5, color: _muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 24, color: _border),
          _summaryRow('Specialist', widget.specialist?.name ?? 'Any available'),
          const SizedBox(height: 6),
          _summaryRow('Treatment price', price == null ? 'POA' : '£$price'),
          const SizedBox(height: 6),
          _summaryRow('Deposit due now', _depositLabel, bold: true),
          if (price != null && price > widget.deposit) ...[
            const SizedBox(height: 6),
            _summaryRow(
              'Remaining balance',
              '£${(price - widget.deposit).toStringAsFixed(0)}',
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, {bool bold = false}) {
    final style = TextStyle(
      fontSize: 13.5,
      color: bold ? _text : _muted,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    );
    return Row(
      children: [
        Expanded(child: Text(label, style: style)),
        Text(value, style: style),
      ],
    );
  }

  // Phone number
  Widget _buildContact() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your phone number',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: _text,
          ),
        ),
        const SizedBox(height: 10),
        TextFormField(
          key: _phoneKey,
          controller: _phoneCtrl,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
          ],
          validator: (v) =>
              (v ?? '').replaceAll(RegExp(r'[^0-9]'), '').length < 10
              ? 'Enter a valid phone number'
              : null,
          style: const TextStyle(fontSize: 15, color: _text),
          decoration: _inputDecoration(hint: '07123 456789'),
        ),
        const SizedBox(height: 6),
        const Text(
          'The salon uses this to contact you about your booking.',
          style: TextStyle(fontSize: 12, color: _muted),
        ),
      ],
    );
  }

  // Accepted methods + security note
  Widget _buildHowYouPay() {
    Widget chip(IconData icon, String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: _text),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 12.5, color: _text)),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'How you\'ll pay',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: _text,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            chip(Icons.credit_card, 'Debit / credit card'),
            chip(Icons.apple, 'Apple Pay'),
            chip(Icons.account_balance_wallet_outlined, 'Google Pay'),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _infoBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.verified_user_outlined, color: _blue, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Secure payment by Stripe',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _text,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'You\'ll pay in Stripe\'s secure payment sheet. '
                      'The salon never sees or stores your card number.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _muted,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPayButton() {
    final opening = _stage == _Stage.preparing || _stage == _Stage.paying;
    return SizedBox(
      height: 54,
      child: FilledButton(
        onPressed: opening ? null : _startPayment,
        style: FilledButton.styleFrom(
          backgroundColor: _blue,
          disabledBackgroundColor: _blue.withValues(alpha: 0.6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: opening
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Colors.white,
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.lock_outline, size: 20, color: Colors.white),
                  const SizedBox(width: 8),
                  Text(
                    'Pay $_depositLabel deposit',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // Shown after the Payment Sheet succeeds, while the server creates the booking
  Widget _buildFinishingPanel() {
    return _whiteBox(
      borderColor: _blue,
      padding: const EdgeInsets.all(16),
      child: const Column(
        children: [
          SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.6, color: _blue),
          ),
          SizedBox(height: 12),
          Text(
            'Payment received — confirming your booking…',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: _text,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'This only takes a moment. Please keep the app open.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: _muted, height: 1.35),
          ),
        ],
      ),
    );
  }

  // ───────────────────────── Small helpers ─────────────────────────

  InputDecoration _inputDecoration({String? hint, Widget? suffix}) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c, width: w),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.muted),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      suffixIcon: suffix,
      enabledBorder: border(_border),
      focusedBorder: border(_blue, 1.5),
      errorBorder: border(AppColors.danger.withValues(alpha: 0.6)),
      focusedErrorBorder: border(AppColors.danger, 1.5),
    );
  }

  Widget _whiteBox({
    required Widget child,
    EdgeInsets? padding,
    Color borderColor = _border,
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: child,
    );
  }

  Widget _buildBottomNav() {
    return Container(
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 56,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                icon: Icon(Icons.search, color: AppColors.muted),
                onPressed: () {},
              ),
              IconButton(
                icon: Icon(Icons.home_outlined, color: AppColors.muted),
                onPressed: () => goCustomerHome(context),
              ),
              IconButton(
                icon: MessageBadge(
                  child: Icon(Icons.bookmark_border, color: AppColors.muted),
                ),
                onPressed: () => openActivity(context),
              ),
              IconButton(
                icon: const Icon(
                  Icons.account_circle_outlined,
                  color: Colors.black,
                ),
                onPressed: () => openProfile(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
