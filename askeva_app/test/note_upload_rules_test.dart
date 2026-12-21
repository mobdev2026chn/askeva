import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/note_upload_rules.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Hands back one chosen file and records what the picker was asked for.
class _FakePicker extends FilePicker {
  final PlatformFile file;
  List<String>? askedFor;
  _FakePicker(this.file);

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    askedFor = allowedExtensions;
    return FilePickerResult([file]);
  }
}

// Lead › Notes: uploads follow my.askeva.io's Add Note rules (formats, size
// limits, wording), and each note shows the time it was really added.
void main() {
  const mb = 1024 * 1024;

  test('images: JPG, JPEG and PNG only, up to 5MB', () {
    expect(noteUploadError('image', 'photo.png', mb), isNull);
    expect(noteUploadError('image', 'PHOTO.JPEG', mb), isNull);
    for (final ext in ['gif', 'webp', 'svg']) {
      expect(noteUploadError('image', 'pic.$ext', mb), 'Invalid image format (.$ext)! Only JPG, JPEG, and PNG images are allowed (max 5MB).');
    }
    expect(noteUploadError('image', 'big.png', 5 * mb + 1), 'File size exceeds limit! Maximum size for image is 5MB.');
    expect(noteUploadError('image', 'noext', mb), contains('(unknown)'));
  });

  test('video, audio and documents match the web too', () {
    expect(noteUploadError('video', 'clip.3gp', mb), isNull);
    expect(noteUploadError('video', 'clip.mov', mb), startsWith('Invalid video format (.mov)!'));
    expect(noteUploadError('video', 'clip.mp4', 16 * mb + 1), 'File size exceeds limit! Maximum size for video is 16MB.');
    expect(noteUploadError('audio', 'song.flac', mb), isNull);
    expect(noteUploadError('audio', 'song.wma', mb), isNull);
    expect(noteUploadError('audio', 'song.opus', mb), 'song.opus is not a supported audio format');
    expect(noteUploadError('audio', 'song.mp3', 10 * mb + 1), 'song.mp3 exceeds 10MB limit for audio files');
    expect(noteUploadError('document', 'list.csv', mb), 'Invalid file type. Allowed: PDF, DOC, DOCX, XLS, XLSX, TXT, PPT, PPTX');
    expect(noteUploadError('document', 'deck.pptx', mb), isNull);
    expect(noteUploadError('document', 'deck.pdf', 10 * mb + 1), 'deck.pdf exceeds 10MB limit');
  });

  Future<void> openNotes(WidgetTester t, {List<Map<String, dynamic>> notes = const []}) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    // The Notes sheet holds a voice recorder (the record plugin).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Kannadiyar', 'mobile': '9876543210'});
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
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads/lead-1/notes')) return http.Response(jsonEncode({'data': notes}), 200);
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}
  }

  testWidgets('a note shows the time it was added, in local time', (t) async {
    final added = DateTime.utc(2026, 12, 9, 9, 16);
    await openNotes(t, notes: [
      {'_id': 'n1', 'type': 'text', 'content': 'test', 'createdAt': added.toIso8601String()},
    ]);
    final l = added.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    expect(find.text('${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}'), findsOneWidget, reason: '14:46 in India, not 09:16 UTC');
  });

  testWidgets('a GIF is refused with the web message', (t) async {
    final picker = _FakePicker(PlatformFile(name: 'funny.gif', size: 2048, path: 'C:/nowhere/funny.gif'));
    FilePicker.platform = picker;
    await openNotes(t);

    await t.tap(find.text('Image'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Accepted: JPG, JPEG, PNG (max 5MB)'), findsOneWidget);

    await t.tap(find.text('Choose image file'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(picker.askedFor, ['jpg', 'jpeg', 'png'], reason: 'the picker offers only what the web accepts');
    expect(find.text('Invalid image format (.gif)! Only JPG, JPEG, and PNG images are allowed (max 5MB).'), findsOneWidget);
    expect(find.text('funny.gif'), findsNothing, reason: 'not attached');
    await t.pump(const Duration(seconds: 4));
  });
}
