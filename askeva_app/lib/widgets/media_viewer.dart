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
Future<void> openMedia(BuildContext context, String url, {required MediaKind kind, String fileName = ''}) async {
  if (url.isEmpty) return;
  final name = fileName.isNotEmpty ? fileName : mediaFileName(url);
  switch (kind) {
    case MediaKind.image:
    case MediaKind.video:
      await Navigator.of(context).push(PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, _, _) => kind == MediaKind.image
            ? _ImageViewer(url: url, fileName: name)
            : _VideoViewer(url: url, fileName: name),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      ));
    case MediaKind.document:
      await _openDocument(context, url, name);
  }
}

/// The file name in a media URL. Uploads are stored as
/// `<ISO timestamp>Z-<original name>`, so the part after "Z-" is kept.
@visibleForTesting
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
      child: Center(
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6, color: AppColors.evaGreen)),
              const SizedBox(height: 14),
              Text('Opening document…', style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink)),
            ]),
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
  Directory? dir;
  if (Platform.isAndroid) {
    final publicDownload = Directory('/storage/emulated/0/Download');
    dir = await publicDownload.exists() ? publicDownload : await getDownloadsDirectory();
  } else if (!Platform.isIOS) {
    dir = await getDownloadsDirectory();
  }
  dir ??= await getApplicationDocumentsDirectory();

  // Don't overwrite an earlier file with the same name: photo.jpg → photo (1).jpg
  final safe = _safeName(name);
  final dot = safe.lastIndexOf('.');
  final base = dot > 0 ? safe.substring(0, dot) : safe;
  final ext = dot > 0 ? safe.substring(dot) : '';
  var target = File('${dir.path}/$safe');
  for (var n = 1; await target.exists(); n++) {
    target = File('${dir.path}/$base ($n)$ext');
  }
  await file.copy(target.path);
  return Platform.isIOS ? 'Files › AskEva' : 'Downloads';
}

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

  const _ViewerFrame({required this.url, required this.fileName, required this.child, this.showBars = true});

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
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
                        child: Row(children: [
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          Expanded(
                            child: Text(
                              fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.poppins(size: 14, weight: FontWeight.w600, color: Colors.white),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Download',
                            icon: const Icon(Icons.download_rounded, color: Colors.white, size: 24),
                            onPressed: () => downloadMedia(context, url, fileName: fileName),
                          ),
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

  const _ImageViewer({required this.url, required this.fileName});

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
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), shape: BoxShape.circle),
                    child: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 40),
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
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                        child: Row(children: [
                          Text(_fmt(v.position), style: AppText.poppins(size: 12, weight: FontWeight.w600, color: Colors.white)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: VideoProgressIndicator(
                              c,
                              allowScrubbing: true,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              colors: const VideoProgressColors(
                                playedColor: AppColors.evaGreen,
                                bufferedColor: Color(0x66FFFFFF),
                                backgroundColor: Color(0x33FFFFFF),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(_fmt(v.duration), style: AppText.poppins(size: 12, weight: FontWeight.w600, color: Colors.white)),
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
        Icon(icon, size: 48, color: Colors.white54),
        const SizedBox(height: 12),
        Text(message, style: AppText.poppins(size: 14, weight: FontWeight.w600, color: Colors.white70)),
        const SizedBox(height: 12),
        TextButton(
          onPressed: onRetry,
          child: Text('Retry', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.evaGreen)),
        ),
      ]),
    );
  }
}
