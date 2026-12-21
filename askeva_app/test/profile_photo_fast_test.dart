import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/profile_photo_cache.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/dashboard_screen.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/profile_photo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A 1x1 PNG.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
const _photo = 'https://pps.whatsapp.net/v/t61.24694-24/123_abc.jpg?ccb=11-4&oh=01_AAA&oe=68000000';

// The profile photo shows at once after login, instead of waiting for the
// profile and then a fresh download every time.
void main() {
  late Directory dir;
  // Synchronous: a widget test's fake clock never finishes real file work.
  setUp(() {
    dir = Directory.systemTemp.createTempSync('profile_photo_test');
    ProfilePhotoCache.debugDirectory = dir;
    ProfilePhotoCache.debugReset();
  });
  tearDown(() {
    ProfilePhotoCache.debugDirectory = null;
    ProfilePhotoCache.debugReset();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('the photo is kept on the phone: one download, even with a newly signed link', () async {
    var downloads = 0;
    await http.runWithClient(() async {
      expect(await ProfilePhotoCache.load(_photo), _png);
      expect(downloads, 1);

      // The app is closed and opened again: memory is empty, the phone has it.
      ProfilePhotoCache.debugReset();
      await ProfilePhotoCache.warm(_photo.replaceFirst('oh=01_AAA', 'oh=01_BBB'));
      expect(ProfilePhotoCache.peek(_photo), _png, reason: 'read from the phone before the first frame');
      expect(downloads, 1);
    }, () => MockClient((req) async {
          downloads++;
          return http.Response.bytes(_png, 200, headers: {'content-type': 'image/jpeg'});
        }));
  });

  test('profile and photo arrive before the plan; login and dashboard share one request; photo remembered per user', () async {
    SharedPreferences.setMockInitialValues({});
    final session = Session();
    await session.save(token: 't1', email: 'navi@example.com');
    final auth = AppServices(session).auth;
    final planGate = Completer<void>();
    var profileCalls = 0;
    var photoCalls = 0;

    await http.runWithClient(() async {
      final first = auth.fetchProfile();
      final second = auth.fetchProfile(); // e.g. the dashboard, while login's is running
      expect(identical(first, second), isTrue);

      // The profile (with its photo link) is set while the plan is still loading.
      for (var i = 0; i < 200 && session.profile?['profile_picture_url'] == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(session.profile?['profile_picture_url'], _photo);
      expect(planGate.isCompleted, isFalse);
      expect(session.rememberedPhotoUrl, _photo);
      for (var i = 0; i < 200 && ProfilePhotoCache.peek(_photo) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(ProfilePhotoCache.peek(_photo), _png, reason: 'the photo download starts with the profile');

      planGate.complete();
      final map = await first;
      expect(map['plan'], {'name': 'standard'});
      expect(session.profile?['plan'], {'name': 'standard'});
      expect(profileCalls, 1);
      expect(photoCalls, 1);

      // Logging out forgets it on screen, but the same user gets it back at
      // their next login, before the profile loads. Another user doesn't.
      await session.clear();
      expect(session.rememberedPhotoUrl, isNull);
      await session.save(token: 't2', email: 'Navi@Example.com');
      expect(session.rememberedPhotoUrl, _photo);
      await session.clear();
      await session.save(token: 't3', email: 'someone.else@example.com');
      expect(session.rememberedPhotoUrl, isNull);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/users/profile')) {
            profileCalls++;
            return http.Response(jsonEncode({'name': 'Navi', 'profile_picture_url': _photo}), 200);
          }
          if (path.endsWith('/chatbots/user/plan')) {
            await planGate.future;
            return http.Response(jsonEncode({'plan': {'name': 'standard'}}), 200);
          }
          if (req.url.host == 'pps.whatsapp.net') {
            photoCalls++;
            return http.Response.bytes(_png, 200);
          }
          return http.Response('{}', 200);
        }));
  });

  testWidgets('right after login the dashboard shows the photo from the phone, without waiting', (t) async {
    SharedPreferences.setMockInitialValues({'profile_photo_url:navi@example.com': _photo});
    await t.runAsync(() => File('${dir.path}${Platform.pathSeparator}${ProfilePhotoCache.keyFor(_photo)}').writeAsBytes(_png));

    final session = Session();
    await t.runAsync(() => session.save(token: 't1', email: 'navi@example.com'));
    expect(session.profile, isNull, reason: 'the profile has not loaded yet');
    expect(session.rememberedPhotoUrl, _photo);
    // What login does: read this user's photo from the phone.
    await t.runAsync(() => ProfilePhotoCache.load(_photo));

    await t.pumpWidget(AppScope(
      services: AppServices(session),
      child: MaterialApp(theme: AppTheme.light, home: const Scaffold(body: Center(child: DashboardProfileAvatar()))),
    ));
    final photo = find.descendant(of: find.byType(ProfilePhoto), matching: find.byType(Image));
    expect(photo, findsOneWidget, reason: 'the photo is on the first frame, not the initial');
    expect(t.widget<Image>(photo).image, isA<MemoryImage>());
  });
}
