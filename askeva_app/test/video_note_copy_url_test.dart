import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/video_notes_screen.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

// Ticketing › Settings › Video Notes: each note has the web's "Copy video
// URL" button.
void main() {
  testWidgets('Copy video URL puts the note\'s URL on the clipboard', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(360, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(theme: AppTheme.light, home: const Scaffold(body: VideoNotesScreen())),
      ));
      await _settle(t);
      expect(t.takeException(), isNull, reason: 'the row fits at 360 wide');
      await t.tap(find.byTooltip('Copy video URL').first);
      await _settle(t, 4);
      expect(copied, 'https://cdn.example.com/testtttt.mp4');
      expect(find.text('Video URL copied to clipboard'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/ticketing/settings/video-notes')) {
            return http.Response(
                jsonEncode({
                  'data': [
                    {'id': 'v1', 'title': 'testtttt', 'description': 'demo', 'videoUrl': 'https://cdn.example.com/testtttt.mp4'},
                  ]
                }),
                200);
          }
          return http.Response('{}', 200);
        }));
    await t.pump(const Duration(seconds: 4));
  });
}
