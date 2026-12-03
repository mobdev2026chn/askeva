import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:askeva_app/widgets/skeleton.dart';

const _presets = <String, Widget>{
  'list': SkeletonList(),
  'cards': SkeletonCards(),
  'table': SkeletonTable(),
  'stats': SkeletonStats(count: 5, columns: 3),
  'form': SkeletonForm(),
  'detail': SkeletonDetail(),
  'chat': SkeletonChat(),
};

Future<void> _pumpIn(WidgetTester t, Widget child) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await t.pump(const Duration(milliseconds: 700)); // mid-sweep
}

void main() {
  for (final MapEntry(key: name, value: preset) in _presets.entries) {
    group(name, () {
      testWidgets('fills and clips a bounded area', (t) async {
        await _pumpIn(t, Column(children: [Expanded(child: preset)]));
        expect(t.takeException(), isNull);
      });

      testWidgets('clips inside a short box', (t) async {
        await _pumpIn(t, Center(child: SizedBox(height: 120, child: preset)));
        expect(t.takeException(), isNull);
      });

      testWidgets('sizes to its content inside a scroll view', (t) async {
        await _pumpIn(t, SingleChildScrollView(child: Column(children: [const Text('Header'), preset, const Text('Footer')])));
        expect(t.takeException(), isNull);
        expect(find.text('Footer'), findsOneWidget);
      });

      testWidgets('fits a narrow phone', (t) async {
        t.view.physicalSize = const Size(320, 640);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await _pumpIn(t, preset);
        expect(t.takeException(), isNull);
      });
    });
  }

  testWidgets('sections in one SkeletonView share it', (t) async {
    await _pumpIn(t, const SkeletonView(children: [SkeletonStats(), SkeletonCards(count: 2)]));
    expect(t.takeException(), isNull);
    expect(find.byType(SkeletonView), findsOneWidget);
  });

  testWidgets('stays still when animations are disabled', (t) async {
    await t.pumpWidget(const MediaQuery(
      data: MediaQueryData(disableAnimations: true),
      child: MaterialApp(home: Scaffold(body: SkeletonList())),
    ));
    await t.pump(const Duration(milliseconds: 700));
    expect(t.hasRunningAnimations, isFalse);
  });
}
