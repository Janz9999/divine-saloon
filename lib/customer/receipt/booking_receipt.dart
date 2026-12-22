// lib/customer/receipt/booking_receipt.dart
//
// Payment receipt for a paid booking.
//  • BookingReceipt   — the receipt's data, read from the booking's payment
//                       fields (written by the Cloud Function after Stripe
//                       confirmed the payment). Pure Dart, easy to test.
//  • buildReceiptPdf  — renders it as a one-page A4 PDF.
//  • shareReceiptPdf  — opens the native share / save sheet (Save to Files,
//                       Print, Mail, …) with the PDF.

import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../booking_store.dart';

class BookingReceipt {
  final String salonName;
  final String salonAddress;
  final String bookingReference;
  final String paymentReference; // Stripe PaymentIntent id (may be empty)
  final DateTime paidAt;
  final DateTime appointmentAt;
  final String customerName;
  final List<String> services;
  final String specialist;
  final String paymentMethod;
  final double amountPaid; // major units (pounds)
  final String currency; // upper case, e.g. GBP
  final String paymentStatus; // e.g. Paid
  final String bookingStatus; // e.g. Confirmed
  final int? servicePrice; // null = POA
  final double? balanceDue;

  /// Stripe's hosted receipt, only when it is an https://*.stripe.com link.
  final Uri? stripeReceiptUri;

  const BookingReceipt({
    required this.salonName,
    required this.salonAddress,
    required this.bookingReference,
    required this.paymentReference,
    required this.paidAt,
    required this.appointmentAt,
    required this.customerName,
    required this.services,
    required this.specialist,
    required this.paymentMethod,
    required this.amountPaid,
    required this.currency,
    required this.paymentStatus,
    required this.bookingStatus,
    required this.servicePrice,
    required this.balanceDue,
    required this.stripeReceiptUri,
  });

  /// Receipts are offered only for bookings that were paid.
  static bool isAvailableFor(Booking b) => b.isPaid;

  factory BookingReceipt.fromBooking(Booking b) {
    final specialist = (b.workerName ?? '').trim();
    return BookingReceipt(
      salonName: Booking.salonName,
      salonAddress: Booking.salonAddress,
      bookingReference: b.reference,
      paymentReference: b.paymentIntentId.trim(),
      paidAt: b.createdAt,
      appointmentAt: b.startsAt,
      customerName: b.customerName,
      services: [b.serviceName.trim().isEmpty ? 'Treatment' : b.serviceName],
      specialist: specialist.isEmpty ? 'Any available specialist' : specialist,
      paymentMethod: b.paymentMethod.trim().isEmpty
          ? 'Card'
          : b.paymentMethod.trim(),
      amountPaid: b.amountPaidMajor,
      currency: b.currency.toUpperCase(),
      paymentStatus: b.paymentStatus.isEmpty
          ? 'Paid'
          : b.paymentStatus[0].toUpperCase() + b.paymentStatus.substring(1),
      bookingStatus: _bookingStatusLabel(b),
      servicePrice: b.servicePrice,
      balanceDue: b.balanceDue,
      stripeReceiptUri: verifiedStripeReceiptUri(b.receiptUrl),
    );
  }

  static String _bookingStatusLabel(Booking b) => switch (b.status) {
    BookingStatus.pending => 'Awaiting confirmation',
    BookingStatus.confirmed => b.isCompleted ? 'Completed' : 'Confirmed',
    BookingStatus.declined => 'Declined',
    BookingStatus.cancelled => 'Cancelled',
  };

  /// Only https links on stripe.com (e.g. pay.stripe.com) are trusted.
  static Uri? verifiedStripeReceiptUri(String? url) {
    final uri = Uri.tryParse((url ?? '').trim());
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return null;
    }
    final host = uri.host.toLowerCase();
    return host == 'stripe.com' || host.endsWith('.stripe.com') ? uri : null;
  }

  String get fileName =>
      'Receipt-${bookingReference.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '')}.pdf';

  /// e.g. "£10.00".
  String formatMoney(num amount) {
    final symbol = switch (currency) {
      'GBP' => '£',
      'EUR' => '€',
      'USD' => r'$',
      _ => '$currency ',
    };
    return '$symbol${amount.toStringAsFixed(2)}';
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static String _two(int n) => n.toString().padLeft(2, '0');

  /// e.g. "22 Dec 2026, 14:05".
  static String formatDateTime(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}, ${_two(d.hour)}:${_two(d.minute)}';

  /// e.g. "Tue 23 Dec 2026 · 10:00".
  static String formatAppointment(DateTime d) =>
      '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year} · ${_two(d.hour)}:${_two(d.minute)}';

  /// Label / value rows shown on the receipt, in order.
  List<(String, String)> get detailRows => [
    ('Booking reference', bookingReference),
    if (paymentReference.isNotEmpty) ('Payment reference', paymentReference),
    ('Payment date', formatDateTime(paidAt)),
    ('Customer', customerName),
    (services.length == 1 ? 'Service' : 'Services', services.join('\n')),
    ('Specialist', specialist),
    ('Appointment', formatAppointment(appointmentAt)),
    ('Payment method', paymentMethod),
    ('Payment status', paymentStatus),
    ('Booking status', bookingStatus),
  ];
}

// ───────────────────────── PDF ─────────────────────────

/// Inter (the app font) so names with accents etc. render; falls back to the
/// built-in Helvetica if the font can't be loaded.
Future<pw.ThemeData> _theme() async {
  try {
    final regular = await rootBundle.load('assets/fonts/Inter-Regular.ttf');
    final bold = await rootBundle.load('assets/fonts/Inter-Bold.ttf');
    return pw.ThemeData.withFont(
      base: pw.Font.ttf(regular),
      bold: pw.Font.ttf(bold),
    );
  } catch (_) {
    return pw.ThemeData.base();
  }
}

Future<Uint8List> buildReceiptPdf(
  BookingReceipt r, {
  pw.ThemeData? theme,
}) async {
  const ink = PdfColor.fromInt(0xFF1F2937);
  const muted = PdfColor.fromInt(0xFF6B7280);
  const line = PdfColor.fromInt(0xFFE5E7EB);
  const soft = PdfColor.fromInt(0xFFF3F4F6);

  final doc = pw.Document(
    title: 'Receipt ${r.bookingReference}',
    author: r.salonName,
    creator: r.salonName,
  );

  pw.Widget row(String label, String value, {bool strong = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 7),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: 150,
              child: pw.Text(
                label,
                style: const pw.TextStyle(fontSize: 10.5, color: muted),
              ),
            ),
            pw.Expanded(
              child: pw.Text(
                value,
                style: pw.TextStyle(
                  fontSize: 10.5,
                  color: ink,
                  fontWeight: strong ? pw.FontWeight.bold : null,
                ),
              ),
            ),
          ],
        ),
      );

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      theme: theme ?? await _theme(),
      margin: const pw.EdgeInsets.fromLTRB(48, 52, 48, 48),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          // Header
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      r.salonName,
                      style: pw.TextStyle(
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                        color: ink,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      r.salonAddress,
                      style: const pw.TextStyle(fontSize: 10, color: muted),
                    ),
                  ],
                ),
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'PAYMENT RECEIPT',
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: muted,
                      letterSpacing: 1.2,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    r.bookingReference,
                    style: const pw.TextStyle(fontSize: 10, color: muted),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 28),

          // Amount paid
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(18),
            decoration: pw.BoxDecoration(
              color: soft,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Total paid',
                        style: const pw.TextStyle(fontSize: 10.5, color: muted),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        '${r.formatMoney(r.amountPaid)} ${r.currency}',
                        style: pw.TextStyle(
                          fontSize: 24,
                          fontWeight: pw.FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Text(
                  r.paymentStatus.toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                    color: const PdfColor.fromInt(0xFF15803D),
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 22),

          // Details
          for (final (label, value) in r.detailRows) ...[
            row(label, value),
            pw.Divider(color: line, height: 1, thickness: 0.6),
          ],
          pw.SizedBox(height: 16),

          // Summary
          if (r.servicePrice != null)
            row('Service price', r.formatMoney(r.servicePrice!)),
          row('Deposit paid', r.formatMoney(r.amountPaid), strong: true),
          if (r.balanceDue != null && r.balanceDue! > 0)
            row('Balance due at the salon', r.formatMoney(r.balanceDue!)),

          pw.Spacer(),
          pw.Divider(color: line, thickness: 0.6),
          pw.SizedBox(height: 8),
          pw.Text(
            'Thank you for booking with ${r.salonName}. Please quote your '
            'booking reference when you get in touch.',
            style: const pw.TextStyle(fontSize: 9.5, color: muted),
          ),
          if (r.stripeReceiptUri != null) ...[
            pw.SizedBox(height: 6),
            pw.UrlLink(
              destination: r.stripeReceiptUri.toString(),
              child: pw.Text(
                'View the card receipt from Stripe',
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColor.fromInt(0xFF2563EB),
                  decoration: pw.TextDecoration.underline,
                ),
              ),
            ),
          ],
          pw.SizedBox(height: 6),
          pw.Text(
            'Generated ${BookingReceipt.formatDateTime(DateTime.now())}',
            style: const pw.TextStyle(fontSize: 8.5, color: muted),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}

/// Builds the PDF and opens the native share / save sheet.
/// [origin] is the tapped button, which iPad needs to anchor the popover.
Future<void> shareReceiptPdf(BookingReceipt r, {Rect? origin}) async {
  final bytes = await buildReceiptPdf(r);
  await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile.fromData(bytes, mimeType: 'application/pdf', name: r.fileName),
      ],
      fileNameOverrides: [r.fileName],
      subject: '${r.salonName} receipt ${r.bookingReference}',
      sharePositionOrigin: origin,
    ),
  );
}
