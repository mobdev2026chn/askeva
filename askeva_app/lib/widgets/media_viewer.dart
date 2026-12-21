import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'dashboard_sheets.dart' show appToast;

enum MediaKind { image, video, document }

/// Opens chat media inside the app instead of the browser: photos in a
/// full-screen zoomable viewer, videos in a full-screen player, documents
/// downloaded and shown in the phone's file preview (Quick Look on iOS, the
/// default viewer app on Android).
/// [showDownload]: false hides the viewer's download button (the QR Code
/// screen keeps Download in its history only).
Future<void> openMedia(BuildContext context, String url, {required MediaKind kind, String fileName = '', bool showDownload = true}) async {
  if (url.isEmpty) return;
  final name = fileName.isNotEmpty ? fileName : mediaFileName(url);
  switch (kind) {
    case MediaKind.image:
    case MediaKind.video:
      await Navigator.of(context).push(PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, _, _) => kind == MediaKind.image
            ? _ImageViewer(url: url, fileName: name, showDownload: showDownload)
            : _VideoViewer(url: url, fileName: name),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      ));
    case MediaKind.document:
      await _openDocument(context, url, name);
  }
}

/// The file name in a media URL. Uploads are stored as
/// `<ISO timestamp>Z-<original name>`, so the part after "Z-" is kept.
String mediaFileName(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.pathSegments.isEmpty) return 'file';
  final last = Uri.decodeComponent(uri.pathSegments.last);
  final i = last.indexOf('Z-');
  final name = (i != -1 && i + 2 < last.length) ? last.substring(i + 2) : last;
  return name.isEmpty ? 'file' : name;
}

/// Downloads [url] into the temp directory, once per URL.
Future<File> _cacheFile(String url, String name) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/chat_media');
  if (!await dir.exists()) await dir.create(recursive: true);
  final file = File('${dir.path}/${md5.convert(url.codeUnits)}_${_safeName(name)}');
  if (await file.exists() && await file.length() > 0) return file;
  final res = await http.get(Uri.parse(url));
  if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
  await file.writeAsBytes(res.bodyBytes, flush: true);
  return file;
}

String _safeName(String name) => name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

Future<void> _openDocument(BuildContext context, String url, String name) async {
  final nav = Navigator.of(context, rootNavigator: true);
  var loading = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      // The new UI's dialog card: the title in the heading font, a spinner
      // beside the file name.
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            elevation: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Opening document…', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
                  const SizedBox(height: 12),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.evaGreen)),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2)),
                    ),
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  void closeLoading() {
    if (loading) nav.pop();
    loading = false;
  }

  try {
    final file = await _cacheFile(url, name);
    closeLoading();
    final result = await OpenFilex.open(file.path);
    if (result.type != ResultType.done && context.mounted) {
      final saved = await _saveToDevice(file, name);
      if (context.mounted) {
        appToast(context, 'No app on this phone can open this file. Saved to $saved.', isError: true);
      }
    }
  } catch (e) {
    closeLoading();
    if (context.mounted) appToast(context, 'Could not open the document. Check your connection and try again.', isError: true);
  }
}

/// Copies [file] to where the chat exports go: Downloads on Android, the
/// app's Documents folder (Files › AskEva) on iOS. Returns where, for a toast.
Future<String> _saveToDevice(File file, String name) async {
  await file.copy((await _downloadTarget(name)).path);
  return _downloadPlace;
}

/// Where a download lands, for toasts.
String get _downloadPlace => Platform.isIOS ? 'Files › AskEva' : 'Downloads';

/// A new file in Downloads (Android) or the app's Documents folder (iOS)
/// that doesn't overwrite an earlier one: photo.jpg → photo (1).jpg.
Future<File> _downloadTarget(String name) async {
  Directory? dir;
  if (Platform.isAndroid) {
    final publicDownload = Directory('/storage/emulated/0/Download');
    dir = await publicDownload.exists() ? publicDownload : await getDownloadsDirectory();
  } else if (!Platform.isIOS) {
    dir = await getDownloadsDirectory();
  }
  dir ??= await getApplicationDocumentsDirectory();

  final safe = _safeName(name);
  final dot = safe.lastIndexOf('.');
  final base = dot > 0 ? safe.substring(0, dot) : safe;
  final ext = dot > 0 ? safe.substring(dot) : '';
  var target = File('${dir.path}/$safe');
  for (var n = 1; await target.exists(); n++) {
    target = File('${dir.path}/$base ($n)$ext');
  }
  return target;
}

/// Downloads [bytes] as [name] straight to the phone, with no save dialog,
/// as a browser download does (Downloads on Android, Files › AskEva on
/// iOS). If Downloads can't be written, the app's own folder is used.
/// Returns the saved file and where it went.
Future<({File file, String place})> saveBytesToDownloads(List<int> bytes, String name) async {
  try {
    final target = await _downloadTarget(name);
    await target.writeAsBytes(bytes, flush: true);
    return (file: target, place: _downloadPlace);
  } catch (_) {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/${_safeName(name)}');
    await file.writeAsBytes(bytes, flush: true);
    return (file: file, place: Platform.isIOS ? 'Files › AskEva' : 'the app folder');
  }
}

/// Saves [csv] as [fileName] (Downloads when the phone allows it, else the
/// app's folder) and opens it as a spreadsheet. A UTF-8 mark lets Excel and
/// Sheets read names in any language. When no spreadsheet app is installed it
/// opens as plain text; when nothing can open it, the toast says where it is.
/// Returns false when saving failed.
Future<bool> saveAndOpenCsv(BuildContext context, String csv, String fileName, {String? doneMessage}) async {
  final ({File file, String place}) saved;
  try {
    final text = csv.startsWith('\uFEFF') ? csv : '\uFEFF$csv';
    saved = await saveBytesToDownloads(utf8.encode(text), fileName);
  } catch (_) {
    if (context.mounted) appToast(context, 'Export failed. Please try again.', isError: true);
    return false;
  }
  final shownName = saved.file.uri.pathSegments.last;
  if (context.mounted) appToast(context, doneMessage ?? 'Saved to ${saved.place}: $shownName', isSuccess: true);
  // The file is saved: a viewer that won't open doesn't undo that.
  try {
    var result = await OpenFilex.open(saved.file.path, type: 'text/csv');
    if (result.type == ResultType.noAppToOpen) result = await OpenFilex.open(saved.file.path, type: 'text/plain');
    if (result.type != ResultType.done && context.mounted) {
      appToast(context, 'Saved to ${saved.place}: $shownName. Install Google Sheets or Excel to open it.', isError: true);
    }
  } catch (_) {}
  return true;
}

/// The sample contacts file offered by Contacts and Leads › "Sample CSV".
const kSampleContactsCsvUrl = 'https://askeva.blr1.cdn.digitaloceanspaces.com/Samplecontact.csv';

/// Saves the file at [url] to the phone (see [_saveToDevice]), with toasts.
Future<void> downloadMedia(BuildContext context, String url, {String fileName = ''}) async {
  if (url.isEmpty) return;
  final name = fileName.isNotEmpty ? fileName : mediaFileName(url);
  appToast(context, 'Downloading…');
  try {
    final where = await _saveToDevice(await _cacheFile(url, name), name);
    if (context.mounted) appToast(context, 'Saved to $where', isSuccess: true);
  } catch (_) {
    if (context.mounted) appToast(context, 'Download failed. Please try again.', isError: true);
  }
}

/// Black full-screen frame shared by the photo and video viewers: close on
/// the left, the file name, and download on the right.
class _ViewerFrame extends StatelessWidget {
  final String url;
  final String fileName;
  final Widget child;
  final bool showBars;
  final bool showDownload;

  const _ViewerFrame({required this.url, required this.fileName, required this.child, this.showBars = true, this.showDownload = true});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(child: child),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !showBars,
                child: AnimatedOpacity(
                  opacity: showBars ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xB3000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      // The prototype's viewer row: close, the name, download.
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
                        child: Row(children: [
                          _ViewerButton(icon: Icons.close_rounded, tooltip: 'Close', onTap: () => Navigator.of(context).maybePop()),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.sans(size: 15, weight: FontWeight.w800, color: Colors.white),
                            ),
                          ),
                          if (showDownload)
                            _ViewerButton(icon: Icons.file_download_outlined, tooltip: 'Download', onTap: () => downloadMedia(context, url, fileName: fileName)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageViewer extends StatefulWidget {
  final String url;
  final String fileName;

  final bool showDownload;
  const _ImageViewer({required this.url, required this.fileName, this.showDownload = true});

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> with SingleTickerProviderStateMixin {
  final _zoom = TransformationController();
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Matrix4>? _zoomAnim;
  TapDownDetails? _doubleTap;
  bool _bars = true;
  int _attempt = 0; // bumped by Retry to refetch

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      if (_zoomAnim != null) _zoom.value = _zoomAnim!.value;
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// Double-tap zooms to 2.5x around the tapped point, or back out.
  void _toggleZoom() {
    final zoomedIn = _zoom.value.getMaxScaleOnAxis() > 1.01;
    final Matrix4 end;
    if (zoomedIn) {
      end = Matrix4.identity();
    } else {
      final p = _doubleTap?.localPosition ?? Offset.zero;
      const scale = 2.5;
      end = Matrix4.identity()
        ..translateByDouble(-p.dx * (scale - 1), -p.dy * (scale - 1), 0, 1)
        ..scaleByDouble(scale, scale, 1, 1);
    }
    _zoomAnim = Matrix4Tween(begin: _zoom.value, end: end).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return _ViewerFrame(
      url: widget.url,
      fileName: widget.fileName,
      showBars: _bars,
      showDownload: widget.showDownload,
      child: GestureDetector(
        onTap: () => setState(() => _bars = !_bars),
        onDoubleTapDown: (d) => _doubleTap = d,
        onDoubleTap: _toggleZoom,
        child: InteractiveViewer(
          transformationController: _zoom,
          minScale: 1,
          maxScale: 5,
          child: SizedBox.expand(
            child: Image.network(
              widget.url,
              key: ValueKey(_attempt),
              fit: BoxFit.contain,
              loadingBuilder: (_, child, progress) {
                if (progress == null) return child;
                final total = progress.expectedTotalBytes;
                return Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: Colors.white,
                    value: total != null && total > 0 ? progress.cumulativeBytesLoaded / total : null,
                  ),
                );
              },
              errorBuilder: (_, _, _) => _ViewerError(
                icon: Icons.broken_image_outlined,
                message: "Couldn't load this photo",
                onRetry: () => setState(() => _attempt++),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoViewer extends StatefulWidget {
  final String url;
  final String fileName;

  const _VideoViewer({required this.url, required this.fileName});

  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> {
  VideoPlayerController? _ctrl;
  bool _failed = false;
  bool _bars = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Retry, from the error state (no controller is kept after a failure).
  void _retry() {
    setState(() => _failed = false);
    _load();
  }

  Future<void> _load() async {
    final ctrl = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    try {
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      ctrl.addListener(_onTick);
      setState(() => _ctrl = ctrl);
      await ctrl.play();
    } catch (_) {
      await ctrl.dispose();
      if (mounted) setState(() => _failed = true);
    }
  }

  bool _wasPlaying = false;

  void _onTick() {
    final playing = _ctrl?.value.isPlaying ?? false;
    if (playing != _wasPlaying) {
      _wasPlaying = playing;
      // Bars stay up while paused, and fade when playback starts.
      setState(() => _bars = !playing);
    } else if (mounted) {
      setState(() {}); // position text
    }
  }

  @override
  void dispose() {
    _ctrl?.removeListener(_onTick);
    _ctrl?.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    final c = _ctrl;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      await c.play();
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(h > 0 ? 2 : 1, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final Widget body;
    if (_failed) {
      body = _ViewerError(icon: Icons.videocam_off_outlined, message: "Couldn't play this video", onRetry: _retry);
    } else if (c == null) {
      body = const Center(child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white));
    } else {
      final v = c.value;
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _bars = !_bars),
        child: Stack(
          children: [
            Center(child: AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c))),
            if (v.isBuffering && v.isPlaying)
              const Center(child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white)),
            if (_bars || !v.isPlaying)
              Center(
                child: GestureDetector(
                  onTap: _togglePlay,
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), shape: BoxShape.circle),
                    child: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_outlined, color: Colors.white, size: 34),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_bars,
                child: AnimatedOpacity(
                  opacity: _bars ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xB3000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                        child: Row(children: [
                          Text(_fmt(v.position), style: AppText.sans(size: 11, weight: FontWeight.w500, color: Colors.white)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: VideoProgressIndicator(
                              c,
                              allowScrubbing: true,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              colors: const VideoProgressColors(
                                playedColor: AppColors.evaGreen,
                                bufferedColor: Color(0x55FFFFFF),
                                backgroundColor: Color(0x40FFFFFF),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(_fmt(v.duration), style: AppText.sans(size: 11, weight: FontWeight.w500, color: Colors.white)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return _ViewerFrame(url: widget.url, fileName: widget.fileName, showBars: _bars || c == null, child: body);
  }
}

class _ViewerError extends StatelessWidget {
  final IconData icon;
  final String message;
  final VoidCallback onRetry;

  const _ViewerError({required this.icon, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 40, color: Colors.white54),
        const SizedBox(height: 10),
        Text(message, style: AppText.sans(size: 14, weight: FontWeight.w500, color: Colors.white70)),
        const SizedBox(height: 14),
        // A green pill like the new UI's primary button.
        Material(
          color: AppColors.evaGreen,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onRetry,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: Text('Retry', style: AppText.sans(size: 13, weight: FontWeight.w800, color: Colors.white)),
            ),
          ),
        ),
      ]),
    );
  }
}

/// The viewer's `.hbtn`: a 44px round tap area with a 23px white icon.
class _ViewerButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _ViewerButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(width: 44, height: 44, child: Icon(icon, color: Colors.white, size: 23)),
        ),
      ),
    );
  }
}
