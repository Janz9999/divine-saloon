import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_app/customer/booking_store.dart';
import 'package:salon_app/customer/receipt/booking_receipt.dart';
import 'package:salon_app/customer/receipt/receipt_actions.dart';

Booking _booking({
  String? workerName,
  String paymentStatus = 'paid',
  int? amountPaid = 1000,
  double depositPaid = 10,
  String? receiptUrl,
  String paymentIntentId = 'pi_123',
  int? servicePrice = 50,
}) => Booking(
  reference: 'BK-10482',
  customerName: 'Zoë Ann',
  serviceName: 'Hydrafacial',
  servicePrice: servicePrice,
  depositPaid: depositPaid,
  date: DateTime(2027, 1, 5),
  time: '10:00',
  paymentMethod: 'Visa ending in 4242',
  workerName: workerName,
  paymentStatus: paymentStatus,
  amountPaid: amountPaid,
  currency: 'gbp',
  paymentIntentId: paymentIntentId,
  receiptUrl: receiptUrl,
  createdAt: DateTime(2026, 12, 22, 14, 5),
  status: BookingStatus.confirmed,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BookingReceipt data', () {
    test('reads the booking and payment fields', () {
      final r = BookingReceipt.fromBooking(_booking(workerName: 'Paige'));
      expect(r.salonName, 'Divine Aesthetics & Beauty');
      expect(r.bookingReference, 'BK-10482');
      expect(r.paymentReference, 'pi_123');
      expect(r.services, ['Hydrafacial']);
      expect(r.specialist, 'Paige');
      expect(r.amountPaid, 10);
      expect(r.currency, 'GBP');
      expect(r.paymentStatus, 'Paid');
      expect(r.formatMoney(r.amountPaid), '£10.00');
      expect(r.balanceDue, 40);
      expect(r.fileName, 'Receipt-BK-10482.pdf');
      expect(BookingReceipt.formatDateTime(r.paidAt), '22 Dec 2026, 14:05');
      expect(
        BookingReceipt.formatAppointment(r.appointmentAt),
        'Tue 5 Jan 2027 · 10:00',
      );
    });

    test('no specialist chosen reads "Any available specialist"', () {
      expect(
        BookingReceipt.fromBooking(_booking()).specialist,
        'Any available specialist',
      );
      expect(
        BookingReceipt.fromBooking(_booking(workerName: ' ')).specialist,
        'Any available specialist',
      );
    });

    test('falls back to depositPaid when amountPaid is missing', () {
      final r = BookingReceipt.fromBooking(
        _booking(amountPaid: null, depositPaid: 12.5),
      );
      expect(r.amountPaid, 12.5);
    });

    test('payment reference row is omitted when unknown', () {
      final r = BookingReceipt.fromBooking(_booking(paymentIntentId: ''));
      expect(
        r.detailRows.map((e) => e.$1),
        isNot(contains('Payment reference')),
      );
    });

    test('only https stripe.com receipt links are trusted', () {
      Uri? v(String? s) => BookingReceipt.verifiedStripeReceiptUri(s);
      expect(v('https://pay.stripe.com/receipts/abc'), isNotNull);
      expect(v('https://stripe.com/receipt'), isNotNull);
      expect(v('http://pay.stripe.com/receipts/abc'), isNull);
      expect(v('https://pay.stripe.com.evil.com/x'), isNull);
      expect(v('https://evilstripe.com/x'), isNull);
      expect(v('https://user@pay.stripe.com/x'), isNull);
      expect(v('javascript:alert(1)'), isNull);
      expect(v(''), isNull);
      expect(v(null), isNull);
    });
  });

  group('isPaid', () {
    test('paid bookings and legacy bookings with a deposit', () {
      expect(_booking().isPaid, isTrue);
      expect(_booking(paymentStatus: '').isPaid, isTrue);
    });
    test('unpaid bookings', () {
      expect(_booking(paymentStatus: 'pending').isPaid, isFalse);
      expect(
        _booking(paymentStatus: '', amountPaid: null, depositPaid: 0).isPaid,
        isFalse,
      );
    });
  });

  test('builds a PDF', () async {
    final bytes = await buildReceiptPdf(
      BookingReceipt.fromBooking(
        _booking(receiptUrl: 'https://pay.stripe.com/receipts/abc'),
      ),
    );
    expect(bytes.length, greaterThan(1000));
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  group('ReceiptActions', () {
    Future<void> pump(WidgetTester tester, Booking b) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ReceiptActions(booking: b)),
      ),
    );

    testWidgets('shows the download button for a paid booking', (tester) async {
      await pump(tester, _booking());
      expect(find.text('Download receipt'), findsOneWidget);
      expect(find.text('View Stripe receipt'), findsNothing);
    });

    testWidgets('offers the Stripe receipt when a verified link exists', (
      tester,
    ) async {
      await pump(
        tester,
        _booking(receiptUrl: 'https://pay.stripe.com/receipts/abc'),
      );
      expect(find.text('View Stripe receipt'), findsOneWidget);
    });

    testWidgets('hides the Stripe option for an unverified link', (
      tester,
    ) async {
      await pump(tester, _booking(receiptUrl: 'https://example.com/r'));
      expect(find.text('View Stripe receipt'), findsNothing);
    });

    testWidgets('shows nothing for an unpaid booking', (tester) async {
      await pump(tester, _booking(paymentStatus: 'pending'));
      expect(find.text('Download receipt'), findsNothing);
    });
  });
}
