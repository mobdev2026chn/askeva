import 'package:askeva_app/widgets/conversation_profile_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The Profile Details panel on a small iPhone: ~320px wide content, the
  // "Labels" key on the left and the chips + ⊕ on the right (as _kv lays it out).
  testWidgets('the add-label button stays on screen however many labels there are', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    var added = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            const Expanded(child: Text('Labels')),
            Flexible(
              flex: 2,
              child: ChipsWithAddButton(
                chips: [for (var i = 1; i <= 5; i++) Chip(label: Text('test $i'))],
                onAdd: () => added++,
                addTooltip: 'Add label',
              ),
            ),
          ]),
        ),
      ),
    ));

    expect(t.takeException(), isNull);
    final add = find.byTooltip('Add label');
    final rect = t.getRect(add);
    expect(rect.right, lessThanOrEqualTo(320), reason: 'the ⊕ must not be pushed off the right edge');
    for (var i = 1; i <= 5; i++) {
      expect(t.getRect(find.text('test $i')).right, lessThanOrEqualTo(320), reason: 'every label chip is visible');
    }

    await t.tap(add);
    expect(added, 1);
  });
}
