import 'package:flutter_test/flutter_test.dart';
import 'package:salon_app/customer/booking_store.dart';
import 'package:salon_app/customer/specialists.dart';

Booking _booking({String? workerName}) => Booking(
  reference: 'BK-1',
  customerName: 'Ann',
  serviceName: 'Facial',
  servicePrice: 50,
  depositPaid: 10,
  date: DateTime(2027, 1, 1),
  time: '10:00',
  paymentMethod: 'Visa',
  workerName: workerName,
  createdAt: DateTime(2026, 12, 1),
);

void main() {
  test('admin / test accounts are not offered as specialists', () {
    for (final name in ['superadmin', 'Super Admin', 'Admin', 'Test Worker']) {
      expect(
        Specialist(id: 'x', name: name).isAdminOrTestAccount,
        isTrue,
        reason: name,
      );
    }
    for (final name in ['Paige', 'Adminah Khan', 'Celeste', 'Testa Rossi']) {
      expect(
        Specialist(id: 'x', name: name).isAdminOrTestAccount,
        isFalse,
        reason: name,
      );
    }
  });

  test('booking shows the chosen specialist, or Any available', () {
    expect(_booking(workerName: 'Paige').specialistLabel, 'Paige');
    expect(_booking().specialistLabel, 'Any available');
    expect(_booking(workerName: '  ').specialistLabel, 'Any available');
  });
}
