import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:askeva_app/theme/app_fonts.dart';

/// Loaded automatically by `flutter test` for every test in this package.
/// Registers the app's real fonts — Poppins, and the text and heading fonts
/// [AppFonts.current] picks — plus Material icons, so text measures
/// realistically. Otherwise flutter_test uses a square placeholder glyph that
/// is far wider than real fonts and produces false RenderFlex overflows.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  Future<void> load(String family, Iterable<String> paths) async {
    final files = paths.map(File.new).where((f) => f.existsSync()).toList();
    if (files.isEmpty) return;
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(f.readAsBytesSync()).buffer)));
    }
    await loader.load();
  }

  await load('Poppins', ['test/fonts/Poppins-Regular.ttf', 'test/fonts/Poppins-Bold.ttf']);

  // Every weight of the current pair, from the bundled font files.
  final fontDir = Directory('assets/fonts');
  for (final family in {AppFonts.sans, AppFonts.display}.whereType<String>()) {
    if (family == 'Poppins' || !fontDir.existsSync()) continue;
    final files = fontDir.listSync().whereType<File>().map((f) => f.path).where((p) {
      final name = p.split(Platform.pathSeparator).last.split('/').last;
      return name.startsWith('$family-') && name.endsWith('.ttf');
    });
    await load(family, files);
  }

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    await load('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }

  await testMain();
}
