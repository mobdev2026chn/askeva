import 'package:askeva_app/widgets/note_media_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Pushes extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => routes.add(route);
}

void main() {
  for (final type in ['image', 'video']) {
    testWidgets('a $type note opens inside the app', (t) async {
      final obs = _Pushes();
      await t.pumpWidget(MaterialApp(
        navigatorObservers: [obs],
        home: Scaffold(
          body: NoteMediaPreview.fromNote({
            'type': type,
            'mediaData': [
              {'name': 'clip.$type', 'url': 'https://askeva.blr1.digitaloceanspaces.com/x/2026-12-16T10:00:00.000Z-clip.$type'},
            ],
          }),
        ),
      ));
      final before = obs.routes.length;
      await t.tap(find.byKey(ValueKey('note-media-$type')));
      await t.pump(const Duration(milliseconds: 300));
      expect(obs.routes.length, before + 1, reason: 'pushes the in-app viewer');
      await t.pumpWidget(const SizedBox());
      while (t.takeException() != null) {}
    });
  }

  testWidgets('a document note shows its name, not the storage link', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NoteMediaPreview.fromNote({
          'type': 'document',
          'mediaData': [
            {'url': 'https://askeva.blr1.digitaloceanspaces.com/x/2026-12-16T10:00:00.000Z-report.pdf'},
          ],
        }),
      ),
    ));
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('Tap to preview'), findsOneWidget);
    expect(find.textContaining('digitaloceanspaces'), findsNothing);
  });

  testWidgets('appointment notes: a video plays in the note, every file is shown', (t) async {
    final obs = _Pushes();
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [obs],
      home: Scaffold(
        body: NoteMediaPreview.allFromNote({
          'type': 'video',
          'mediaData': [
            {'name': 'one.mp4', 'url': 'https://x/one.mp4'},
            {'name': 'two.mp4', 'url': 'https://x/two.mp4'},
          ],
        }, inline: true),
      ),
    ));
    expect(find.text('one.mp4'), findsOneWidget);
    expect(find.text('two.mp4'), findsOneWidget);
    final before = obs.routes.length;
    await t.tap(find.byKey(const ValueKey('note-media-video')).first);
    await t.pump(const Duration(milliseconds: 300));
    expect(obs.routes.length, before, reason: 'stays on the same screen');
    await t.pumpWidget(const SizedBox());
    while (t.takeException() != null) {}
  });
}
