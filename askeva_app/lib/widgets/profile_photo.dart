import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../api/profile_photo_cache.dart';

/// The profile photo from [ProfilePhotoCache]: shown at once when it's
/// already on the phone, otherwise [fallback] (the initial or logo) until it
/// has downloaded, and [fallback] if it can't be loaded.
class ProfilePhoto extends StatefulWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;
  final Widget fallback;

  const ProfilePhoto({
    super.key,
    required this.url,
    required this.fallback,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
  });

  @override
  State<ProfilePhoto> createState() => _ProfilePhotoState();
}

class _ProfilePhotoState extends State<ProfilePhoto> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(ProfilePhoto old) {
    super.didUpdateWidget(old);
    if (ProfilePhotoCache.keyFor(old.url) != ProfilePhotoCache.keyFor(widget.url)) _start();
  }

  void _start() {
    final url = widget.url;
    _bytes = ProfilePhotoCache.peek(url);
    if (_bytes != null) return;
    ProfilePhotoCache.load(url).then((bytes) {
      if (!mounted || widget.url != url || bytes == null) return;
      setState(() => _bytes = bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return widget.fallback;
    return Image.memory(
      bytes,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      alignment: widget.alignment,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) {
        ProfilePhotoCache.evict(widget.url);
        return widget.fallback;
      },
    );
  }
}
