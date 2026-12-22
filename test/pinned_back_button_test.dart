import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_app/customer/pinned_back_button.dart';

/// A long scrolling page laid out like the category / treatment screens.
class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 30),
            child: Column(
              children: [
                Container(height: 230, color: Colors.grey),
                for (var i = 0; i < 40; i++)
                  ListTile(title: Text('Row $i'), onTap: () {}),
              ],
            ),
          ),
          const PinnedBackButton(left: 28, top: 22, size: 34),
        ],
      ),
    ),
  );
}

void main() {
  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.padding = const FakeViewPadding(top: 59); // Dynamic Island
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const _Page()),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final back = find.byKey(const Key('pinnedBackButton'));

  testWidgets('stays in place while scrolling and still goes back', (
    tester,
  ) async {
    await pumpPage(tester);
    final before = tester.getTopLeft(back);
    final rowBefore = tester.getTopLeft(find.text('Row 0')).dy;

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    // The content really scrolled…
    expect(tester.getTopLeft(find.text('Row 0')).dy, lessThan(rowBefore - 500));
    expect(tester.getTopLeft(back), before);

    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('sits below the status bar / Dynamic Island', (tester) async {
    await pumpPage(tester);
    final dpr = tester.view.devicePixelRatio;
    final safeTop = 59 / dpr;
    expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(safeTop));
  });

  testWidgets('small circle still gets a 48pt tap target', (tester) async {
    await pumpPage(tester);
    final size = tester.getSize(back);
    expect(size.width, greaterThanOrEqualTo(PinnedBackButton.minTapTarget));
    expect(size.height, greaterThanOrEqualTo(PinnedBackButton.minTapTarget));
  });
}
