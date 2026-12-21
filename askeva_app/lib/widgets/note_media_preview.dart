import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'media_viewer.dart' show MediaKind, mediaFileName, openMedia;

/// A note's image, video or document. Tapping it opens it inside the app
/// (zoomable photo, video player, or the phone's file preview) instead of
/// sending the user to the storage link in a browser.
class NoteMediaPreview extends StatelessWidget {
  /// 'image', 'video' or anything else for a document.
  final String type;
  final String url;
  final String name;
  /// A video plays right here in the note, as on the web, instead of in a
  /// full-screen player.
  final bool inline;

  const NoteMediaPreview({super.key, required this.type, required this.url, this.name = '', this.inline = false});

  /// Every file of a note (its whole `mediaData`), as the web lists them.
  static Widget allFromNote(Map<String, dynamic> note, {bool inline = false}) {
    final type = (note['type'] ?? '').toString().toLowerCase();
    final media = note['mediaData'] is List ? (note['mediaData'] as List).whereType<Map>().toList() : const <Map>[];
    if (media.length <= 1) {
      final first = media.isEmpty ? const {} : media.first;
      return NoteMediaPreview(type: type, url: '${first['url'] ?? first['thumbUrl'] ?? ''}'.trim(), name: '${first['name'] ?? ''}'.trim(), inline: inline);
    }
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final m in media)
        NoteMediaPreview(type: type, url: '${m['url'] ?? m['thumbUrl'] ?? ''}'.trim(), name: '${m['name'] ?? ''}'.trim(), inline: inline),
    ]);
  }

  /// Reads `mediaData[0]` of a note, as the web stores it.
  factory NoteMediaPreview.fromNote(Map<String, dynamic> note, {Key? key}) {
    final type = (note['type'] ?? '').toString().toLowerCase();
    final media = note['mediaData'] is List ? note['mediaData'] as List : const [];
    final first = media.isNotEmpty && media.first is Map ? media.first as Map : const {};
    return NoteMediaPreview(key: key, type: type, url: '${first['url'] ?? ''}'.trim(), name: '${first['name'] ?? ''}'.trim());
  }

  MediaKind get _kind => switch (type) {
        'image' => MediaKind.image,
        'video' => MediaKind.video,
        _ => MediaKind.document,
      };

  String get _label => name.isNotEmpty ? name : (url.isEmpty ? '' : mediaFileName(url));

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) {
      final what = switch (_kind) { MediaKind.image => 'image', MediaKind.video => 'video', _ => 'document' };
      return Text('No $what attached', style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink3));
    }
    if (inline && _kind == MediaKind.video) return _InlineNoteVideo(url: url, name: _label);
    void open() => openMedia(context, url, kind: _kind, fileName: _label);
    final child = switch (_kind) {
      MediaKind.image => ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            url,
            width: 180,
            height: 120,
            fit: BoxFit.cover,
            loadingBuilder: (_, img, p) => p == null ? img : _box(const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))),
            errorBuilder: (_, _, _) => _box(const Icon(Icons.image_not_supported_outlined, size: 28, color: AppColors.ink4)),
          ),
        ),
      MediaKind.video => Container(
          width: 180,
          height: 110,
          decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(12)),
          child: Stack(children: [
            Center(
              child: Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(color: Color(0x33FFFFFF), shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow_rounded, size: 28, color: Colors.white),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 8,
              child: Text(_label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w600, color: Colors.white)),
            ),
          ]),
        ),
      MediaKind.document => Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line2)),
          child: Row(children: [
            const Icon(Icons.description_outlined, size: 20, color: AppColors.evaGreenDark),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                Text('Tap to preview', style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
              ]),
            ),
            const Icon(Icons.visibility_outlined, size: 18, color: AppColors.evaGreenDark),
          ]),
        ),
    };
    return GestureDetector(
      key: ValueKey('note-media-$type'),
      behavior: HitTestBehavior.opaque,
      onTap: open,
      child: Align(alignment: Alignment.centerLeft, child: child),
    );
  }

  static Widget _box(Widget child) => Container(width: 180, height: 120, color: AppColors.surface2, alignment: Alignment.center, child: child);
}

/// A note's video, played inside the note: tap ▶ to start, tap the picture
/// to pause, drag the bar to seek; the corner button opens it full screen.
class _InlineNoteVideo extends StatefulWidget {
  final String url;
  final String name;
  const _InlineNoteVideo({required this.url, required this.name});

  @override
  State<_InlineNoteVideo> createState() => _InlineNoteVideoState();
}

class _InlineNoteVideoState extends State<_InlineNoteVideo> {
  VideoPlayerController? _c;
  bool _loading = false;
  bool _failed = false;

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_loading) return;
    setState(() => _loading = true);
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      c.addListener(() {
        if (mounted) setState(() {});
      });
      await c.play();
      setState(() {
        _c = c;
        _loading = false;
      });
    } catch (_) {
      await c.dispose();
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) {
      return GestureDetector(
        key: const ValueKey('note-media-video'),
        behavior: HitTestBehavior.opaque,
        onTap: _failed ? () => openMedia(context, widget.url, kind: MediaKind.video, fileName: widget.name) : _start,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 220,
            height: 130,
            decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(12)),
            child: Stack(children: [
              Center(
                child: _loading
                    ? const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : Container(
                        width: 44,
                        height: 44,
                        decoration: const BoxDecoration(color: Color(0x33FFFFFF), shape: BoxShape.circle),
                        child: Icon(_failed ? Icons.open_in_full_rounded : Icons.play_arrow_rounded, size: 28, color: Colors.white),
                      ),
              ),
              Positioned(
                left: 10,
                right: 10,
                bottom: 8,
                child: Text(_failed ? "Couldn't play here. Tap to open" : widget.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w600, color: Colors.white)),
              ),
            ]),
          ),
        ),
      );
    }
    final ratio = c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            color: Colors.black,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              GestureDetector(
                onTap: () => c.value.isPlaying ? c.pause() : c.play(),
                child: Stack(alignment: Alignment.center, children: [
                  AspectRatio(aspectRatio: ratio, child: VideoPlayer(c)),
                  if (!c.value.isPlaying)
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
                      child: const Icon(Icons.play_arrow_rounded, size: 28, color: Colors.white),
                    ),
                  Positioned(
                    right: 4,
                    top: 4,
                    child: IconButton(
                      tooltip: 'Full screen',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.fullscreen_rounded, color: Colors.white),
                      onPressed: () {
                        c.pause();
                        openMedia(context, widget.url, kind: MediaKind.video, fileName: widget.name);
                      },
                    ),
                  ),
                ]),
              ),
              VideoProgressIndicator(
                c,
                allowScrubbing: true,
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                colors: const VideoProgressColors(playedColor: AppColors.evaGreen, bufferedColor: Color(0x55FFFFFF), backgroundColor: Color(0x33FFFFFF)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
