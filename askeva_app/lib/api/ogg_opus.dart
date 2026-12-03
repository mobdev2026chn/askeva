import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

/// Rewrites a voice note from the `record` plugin as a spec-compliant Ogg Opus
/// file (RFC 7845) — the only voice-note format the backend and WhatsApp accept.
///
/// Neither platform's own recording is one:
/// - iOS (AVAudioRecorder) can only put Opus in a CAF container.
/// - Android (MediaMuxer OGG) stamps each page with its packet's *start* time,
///   so the first audio page claims granule 0 while carrying 20 ms of audio,
///   which strict Ogg Opus demuxers reject; it never sets end-of-stream either.
///
/// The Opus packets are kept byte-for-byte; only the container is rebuilt,
/// with granule positions counted from each packet's TOC byte.
Uint8List toOggOpus(Uint8List input) {
  if (_hasMagic(input, 'OggS')) return _fromOgg(input);
  if (_hasMagic(input, 'caff')) return _fromCaf(input);
  throw const FormatException('Unrecognised voice note container');
}

/// Rewraps an Ogg Opus voice note (what WhatsApp sends) as Opus-in-CAF, the
/// only Opus container iOS's AVPlayer can play. Packets are copied as-is, so
/// this is a container swap, not a re-encode.
Uint8List oggOpusToCaf(Uint8List input) {
  final packets = _oggPackets(input);
  final head = packets.firstWhere((p) => _hasMagic(p, 'OpusHead'),
      orElse: () => throw const FormatException('Missing OpusHead'));
  if (head.length < 19) throw const FormatException('Truncated OpusHead');
  final audio = packets.where((p) => p.isNotEmpty && !_hasMagic(p, 'OpusHead') && !_hasMagic(p, 'OpusTags')).toList();
  if (audio.isEmpty) throw const FormatException('Voice note is empty');

  final channels = head[9];
  final preSkip = ByteData.sublistView(head).getUint16(10, Endian.little);
  final frames = audio.map(_opusSamples).toList();
  final total = frames.fold(0, (a, b) => a + b);
  // Constant frame counts go in the desc chunk; otherwise the packet table
  // carries each packet's frame count after its size.
  final framesPerPacket = frames.every((f) => f == frames.first) ? frames.first : 0;

  final pakt = BytesBuilder(copy: false);
  void varint(int v) {
    final bytes = <int>[v & 0x7f];
    while ((v >>= 7) > 0) {
      bytes.insert(0, 0x80 | (v & 0x7f));
    }
    pakt.add(bytes);
  }

  for (var i = 0; i < audio.length; i++) {
    varint(audio[i].length);
    if (framesPerPacket == 0) varint(frames[i]);
  }
  final paktTable = pakt.takeBytes();
  final dataLength = audio.fold(0, (a, p) => a + p.length);

  final out = Uint8List(8 + (12 + 32) + (12 + 24 + paktTable.length) + (12 + 4 + dataLength));
  final d = ByteData.sublistView(out);
  var pos = 0;
  void tag(String s) {
    out.setAll(pos, s.codeUnits);
    pos += 4;
  }

  void chunk(String type, int size) {
    tag(type);
    d.setInt64(pos, size);
    pos += 8;
  }

  tag('caff');
  d.setUint16(pos, 1); // version; flags stay 0
  pos += 4;

  chunk('desc', 32);
  d.setFloat64(pos, 48000); // Opus always decodes at 48 kHz
  pos += 8;
  tag('opus');
  pos += 4; // format flags
  pos += 4; // bytes per packet: 0 = variable
  d.setUint32(pos, framesPerPacket);
  d.setUint32(pos + 4, channels);
  pos += 12; // frames per packet, channels, bits per channel (0)

  chunk('pakt', 24 + paktTable.length);
  d.setInt64(pos, audio.length);
  d.setInt64(pos + 8, max(0, total - preSkip)); // valid frames
  d.setInt32(pos + 16, preSkip); // priming frames; remainder stays 0
  pos += 24;
  out.setAll(pos, paktTable);
  pos += paktTable.length;

  chunk('data', 4 + dataLength);
  pos += 4; // edit count
  for (final p in audio) {
    out.setAll(pos, p);
    pos += p.length;
  }
  return out;
}

/// Length of an Ogg Opus voice note, counted from its packets' TOC bytes less
/// the encoder's pre-skip — the same length iOS plays after [oggOpusToCaf].
/// Android's player instead goes by the container's granule positions, which
/// some writers (Android's own MediaMuxer among them) get wrong.
Duration oggOpusDuration(Uint8List input) {
  final packets = _oggPackets(input);
  final head = packets.firstWhere((p) => _hasMagic(p, 'OpusHead'),
      orElse: () => throw const FormatException('Missing OpusHead'));
  if (head.length < 19) throw const FormatException('Truncated OpusHead');
  final preSkip = ByteData.sublistView(head).getUint16(10, Endian.little);
  final total = packets
      .where((p) => p.isNotEmpty && !_hasMagic(p, 'OpusHead') && !_hasMagic(p, 'OpusTags'))
      .fold(0, (a, p) => a + _opusSamples(p));
  if (total == 0) throw const FormatException('Voice note is empty');
  return Duration(microseconds: max(0, total - preSkip) * 1000000 ~/ 48000);
}

Uint8List _fromOgg(Uint8List b) {
  final packets = _oggPackets(b);
  final head = packets.firstWhere((p) => _hasMagic(p, 'OpusHead'),
      orElse: () => throw const FormatException('Missing OpusHead'));
  final audio = packets.where((p) => p.isNotEmpty && !_hasMagic(p, 'OpusHead') && !_hasMagic(p, 'OpusTags')).toList();
  return _writeOggOpus(head, audio);
}

List<Uint8List> _oggPackets(Uint8List b) {
  final packets = <Uint8List>[];
  final pending = BytesBuilder(copy: false);
  var pos = 0;
  while (pos + 27 <= b.length) {
    if (!_hasMagic(b, 'OggS', pos)) throw const FormatException('Bad Ogg page');
    final segments = b[pos + 26];
    final table = pos + 27;
    var body = table + segments;
    for (var i = 0; i < segments; i++) {
      final len = b[table + i];
      if (body + len > b.length) throw const FormatException('Truncated Ogg page');
      pending.add(Uint8List.sublistView(b, body, body + len));
      body += len;
      // A lacing value under 255 ends the packet; 255 means it continues.
      if (len < 255) packets.add(pending.takeBytes());
    }
    pos = body;
  }
  return packets;
}

Uint8List _fromCaf(Uint8List b) {
  final d = ByteData.sublistView(b);
  var sampleRate = 48000.0;
  var channels = 1;
  var bytesPerPacket = 0;
  var framesPerPacket = 0;
  var priming = 0;
  List<int>? sizes;
  Uint8List? data;

  var pos = 8; // 'caff', version, flags
  while (pos + 12 <= b.length) {
    final type = String.fromCharCodes(b, pos, pos + 4);
    final start = pos + 12;
    var size = d.getInt64(pos + 4);
    // An unfinalised data chunk has size -1 and runs to the end of the file.
    if (size < 0 || start + size > b.length) size = b.length - start;

    switch (type) {
      case 'desc':
        sampleRate = d.getFloat64(start);
        if (String.fromCharCodes(b, start + 8, start + 12) != 'opus') {
          throw const FormatException('CAF recording is not Opus');
        }
        bytesPerPacket = d.getUint32(start + 16);
        framesPerPacket = d.getUint32(start + 20);
        channels = d.getUint32(start + 24);
      case 'pakt':
        final count = d.getInt64(start);
        priming = d.getInt32(start + 16);
        var p = start + 24;
        int varint() {
          var v = 0;
          int byte;
          do {
            byte = b[p++];
            v = (v << 7) | (byte & 0x7f);
          } while ((byte & 0x80) != 0);
          return v;
        }

        sizes = [];
        for (var i = 0; i < count; i++) {
          sizes.add(bytesPerPacket != 0 ? bytesPerPacket : varint());
          if (framesPerPacket == 0) varint(); // per-packet frame count; durations come from the TOC
        }
      case 'data':
        data = Uint8List.sublistView(b, start + 4, start + size); // skips mEditCount
    }
    pos = start + size;
  }

  if (data == null) throw const FormatException('CAF recording has no audio data');
  if (sizes == null) {
    if (bytesPerPacket == 0) throw const FormatException('CAF recording has no packet table');
    sizes = List.filled(data.length ~/ bytesPerPacket, bytesPerPacket);
  }

  final audio = <Uint8List>[];
  var offset = 0;
  for (final size in sizes) {
    if (offset + size > data.length) break;
    audio.add(Uint8List.sublistView(data, offset, offset + size));
    offset += size;
  }

  final head = _opusHead(
    channels: channels,
    preSkip: (priming * 48000 / sampleRate).round(),
    inputRate: sampleRate.round(),
  );
  return _writeOggOpus(head, audio);
}

Uint8List _writeOggOpus(Uint8List head, List<Uint8List> audio) {
  if (audio.isEmpty) throw const FormatException('Recording is empty');
  final out = _OggPageWriter();
  // OpusHead alone on the first page, OpusTags on the second; audio after.
  out.page([head], granule: 0, bos: true);
  out.page([_opusTags()], granule: 0);

  // Granule position = 48 kHz samples decoded up to the end of the last packet
  // on the page (pre-skip included). Pages hold about a second of audio.
  var granule = 0;
  var batch = <Uint8List>[];
  var segments = 0;
  for (final packet in audio) {
    final n = packet.length ~/ 255 + 1;
    if (batch.isNotEmpty && (segments + n > 255 || batch.length >= 50)) {
      out.page(batch, granule: granule);
      batch = [];
      segments = 0;
    }
    batch.add(packet);
    segments += n;
    granule += _opusSamples(packet);
  }
  out.page(batch, granule: granule, eos: true);
  return out.bytes();
}

/// Duration of an Opus packet in 48 kHz samples, from its TOC byte (RFC 6716 §3.1).
int _opusSamples(Uint8List packet) {
  if (packet.isEmpty) return 0;
  final toc = packet[0];
  final config = toc >> 3;
  final int frame;
  if (config < 12) {
    frame = const [480, 960, 1920, 2880][config & 3]; // SILK: 10/20/40/60 ms
  } else if (config < 16) {
    frame = (config & 1) == 0 ? 480 : 960; // Hybrid: 10/20 ms
  } else {
    frame = const [120, 240, 480, 960][config & 3]; // CELT: 2.5/5/10/20 ms
  }
  final frames = switch (toc & 3) {
    0 => 1,
    1 || 2 => 2,
    _ => packet.length > 1 ? packet[1] & 0x3f : 0,
  };
  return frame * frames;
}

Uint8List _opusHead({required int channels, required int preSkip, required int inputRate}) {
  final h = Uint8List(19);
  h.setAll(0, 'OpusHead'.codeUnits);
  h[8] = 1; // version
  h[9] = channels;
  ByteData.sublistView(h)
    ..setUint16(10, preSkip, Endian.little)
    ..setUint32(12, inputRate, Endian.little);
  // Output gain 0 and channel mapping family 0 (mono/stereo) are already zero.
  return h;
}

Uint8List _opusTags() {
  const vendor = 'AskEva';
  final t = Uint8List(8 + 4 + vendor.length + 4); // no user comments
  t.setAll(0, 'OpusTags'.codeUnits);
  ByteData.sublistView(t).setUint32(8, vendor.length, Endian.little);
  t.setAll(12, vendor.codeUnits);
  return t;
}

class _OggPageWriter {
  final int _serial = Random().nextInt(0xFFFFFFFF);
  final _out = BytesBuilder(copy: false);
  var _sequence = 0;

  void page(List<Uint8List> packets, {required int granule, bool bos = false, bool eos = false}) {
    final lacing = <int>[];
    var bodyLength = 0;
    for (final p in packets) {
      var n = p.length;
      while (n >= 255) {
        lacing.add(255);
        n -= 255;
      }
      lacing.add(n);
      bodyLength += p.length;
    }

    final page = Uint8List(27 + lacing.length + bodyLength);
    page.setAll(0, 'OggS'.codeUnits);
    page[5] = (bos ? 0x02 : 0) | (eos ? 0x04 : 0);
    ByteData.sublistView(page)
      ..setInt64(6, granule, Endian.little)
      ..setUint32(14, _serial, Endian.little)
      ..setUint32(18, _sequence++, Endian.little);
    page[26] = lacing.length;
    page.setAll(27, lacing);
    var offset = 27 + lacing.length;
    for (final p in packets) {
      page.setAll(offset, p);
      offset += p.length;
    }
    // The checksum covers the whole page with its own field still zero.
    ByteData.sublistView(page).setUint32(22, oggCrc(page), Endian.little);
    _out.add(page);
  }

  Uint8List bytes() => _out.takeBytes();
}

final _crcTable = List<int>.generate(256, (i) {
  var r = i << 24;
  for (var k = 0; k < 8; k++) {
    r = ((r & 0x80000000) != 0 ? (r << 1) ^ 0x04c11db7 : r << 1) & 0xffffffff;
  }
  return r;
});

/// Ogg page checksum: CRC-32, polynomial 0x04c11db7, no reflection, init 0.
@visibleForTesting
int oggCrc(Uint8List bytes) {
  var crc = 0;
  for (final byte in bytes) {
    crc = ((crc << 8) ^ _crcTable[((crc >> 24) & 0xff) ^ byte]) & 0xffffffff;
  }
  return crc;
}

bool _hasMagic(Uint8List b, String magic, [int at = 0]) {
  if (b.length < at + magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (b[at + i] != magic.codeUnitAt(i)) return false;
  }
  return true;
}
