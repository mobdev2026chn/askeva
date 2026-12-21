import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/conversation_screen.dart' show VoiceMessagePlayer;
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for the native audioplayers plugin: answers `create`, reports
/// "prepared" once a source is set, and records every call.
class _FakeAudioPlugin {
  final calls = <MethodCall>[];
  final _sinks = <String, MockStreamHandlerEventSink>{};

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers.global'), (_) async => null);
    // The Notes sheet also holds a voice recorder (the record plugin).
    m.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
    m.setMockStreamHandler(const EventChannel('xyz.luan/audioplayers.global/events'), MockStreamHandler.inline(onListen: (_, _) {}));
    m.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers'), (call) async {
      calls.add(call);
      final id = ((call.arguments as Map?)?['playerId'] ?? '').toString();
      switch (call.method) {
        case 'create':
          m.setMockStreamHandler(
            EventChannel('xyz.luan/audioplayers/events/$id'),
            MockStreamHandler.inline(onListen: (_, sink) {
              _sinks[id] = sink;
            }),
          );
        case 'setSourceUrl':
          Future<void>.microtask(() => _sinks[id]?.success({'event': 'audio.onPrepared', 'value': true}));
        case 'getDuration':
          return 7000;
        case 'getCurrentPosition':
          return 0;
      }
      return null;
    });
  }

  List<String> urlsSet() => [
        for (final c in calls)
          if (c.method == 'setSourceUrl') ((c.arguments as Map)['url']).toString(),
      ];
}

// Lead › Notes: an audio note plays inside the app (play/pause, progress,
// length) like the web's "Play Audio" — it no longer hands the DigitalOcean
// URL to the browser, which downloaded the file.
void main() {
  const recorded = 'https://askeva.blr1.digitaloceanspaces.com/media/recorded_audio_1733720000000.m4a';
  const uploaded = 'https://askeva.blr1.digitaloceanspaces.com/media/song.mp3';

  testWidgets('audio notes play in the app', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(360, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final audio = _FakeAudioPlugin()..install();

    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Kannadiyar', 'mobile': '9876543210'});
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/lead-configuration/leads/lead-1/notes')) {
        return http.Response(jsonEncode({
          'data': [
            {'_id': 'n1', 'type': 'audio', 'audioSource': 'record', 'audioData': recorded, 'createdAt': '2026-12-09T03:51:00Z'},
            {'_id': 'n2', 'type': 'audio', 'audioSource': 'upload', 'audioData': {'fileUrl': uploaded}, 'createdAt': '2026-12-09T03:47:00Z'},
          ],
        }), 200);
      }
      return http.Response('[]', 200);
    });

    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(onPressed: () => showNotesSheet(context, lead), child: const Text('open')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await settle();

      final first = t.widget<VoiceMessagePlayer>(find.byType(VoiceMessagePlayer).first);
      expect(first.url, recorded);
      expect(first.width <= 280, isTrue, reason: 'fits the note card');
      expect(find.text('Recorded Audio'), findsOneWidget);
      expect(find.byIcon(Icons.open_in_new_rounded), findsNothing, reason: 'no hand-off to the browser');
      expect(find.text('0:00 / 0:07'), findsOneWidget, reason: 'length shows before playing');

      final play = find.byIcon(Icons.play_arrow_outlined).first;
      await t.ensureVisible(play);
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(play);
      await settle();
      expect(audio.urlsSet(), contains(recorded), reason: 'streams the note itself');
      expect(audio.calls.map((c) => c.method), contains('resume'), reason: 'starts playing in the app');

      // The older note (lower in the newest-first list) reads {fileUrl}.
      final list = find.ancestor(of: find.text('Recorded Audio'), matching: find.byType(Scrollable)).first;
      final listEl = t.element(list);
      await t.scrollUntilVisible(find.text('Uploaded Audio'), 150, scrollable: find.byElementPredicate((e) => e == listEl));
      await settle();
      final urls = t.widgetList<VoiceMessagePlayer>(find.byType(VoiceMessagePlayer)).map((p) => p.url);
      expect(urls, contains(uploaded));

      // Close everything so the players are disposed.
      await t.pumpWidget(const SizedBox());
      await settle();
    }, () => client);
    while (t.takeException() != null) {}
  });
}
