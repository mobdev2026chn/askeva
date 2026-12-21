import 'package:askeva_app/widgets/dashboard_sheets.dart' show appToast;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tapping ✕ closes the toast', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (c) => TextButton(onPressed: () => appToast(c, 'Font changed to Manrope', isSuccess: true), child: const Text('go'))),
      ),
    ));
    await t.tap(find.text('go'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Font changed to Manrope'), findsOneWidget);
    // A tap just beside the icon still lands in the close area.
    await t.tapAt(t.getCenter(find.byIcon(Icons.close_rounded)) + const Offset(12, 12));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Font changed to Manrope'), findsNothing);
    await t.pump(const Duration(seconds: 4));
  });
}
