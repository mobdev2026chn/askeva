import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:askeva_app/api/ogg_opus.dart';

// SILK wideband 20 ms, one frame per packet: 960 samples at 48 kHz.
const _toc20ms = 9 << 3;

List<Uint8List> _audioPackets(int count) => List.generate(count, (i) {
      // Mix in packets over 255 bytes so lacing has to span segments.
      final size = i % 7 == 0 ? 300 : 40 + i % 30;
      return Uint8List.fromList([_toc20ms, ...List.generate(size - 1, (j) => (i + j) & 0xff)]);
    });

Uint8List _opusHead({int preSkip = 312, int inputRate = 16000}) {
  final h = Uint8List(19)..setAll(0, 'OpusHead'.codeUnits);
  h[8] = 1;
  h[9] = 1;
  ByteData.sublistView(h)
    ..setUint16(10, preSkip, Endian.little)
    ..setUint32(12, inputRate, Endian.little);
  return h;
}

Uint8List _rawPage(List<int> packet, {required int granule, required int sequence, int flags = 0}) {
  final lacing = <int>[];
  var n = packet.length;
  while (n >= 255) {
    lacing.add(255);
    n -= 255;
  }
  lacing.add(n);
  final page = Uint8List(27 + lacing.length + packet.length)
    ..setAll(0, 'OggS'.codeUnits)
    ..[5] = flags
    ..[26] = lacing.length
    ..setAll(27, lacing)
    ..setAll(27 + lacing.length, packet);
  ByteData.sublistView(page)
    ..setInt64(6, granule, Endian.little)
    ..setUint32(14, 1234, Endian.little)
    ..setUint32(18, sequence, Endian.little);
  ByteData.sublistView(page).setUint32(22, oggCrc(page), Endian.little);
  return page;
}

/// What Android's MediaMuxer OGG writer produces: one packet per page, each
/// stamped with the packet's start time, and no end-of-stream flag.
Uint8List _androidOgg(Uint8List head, List<Uint8List> audio) {
  final out = BytesBuilder()
    ..add(_rawPage(head, granule: 0, sequence: 0, flags: 0x02))
    ..add(_rawPage([...'OpusTags'.codeUnits, 7, 0, 0, 0, ...'libopus'.codeUnits, 0, 0, 0, 0], granule: 0, sequence: 1));
  for (var i = 0; i < audio.length; i++) {
    out.add(_rawPage(audio[i], granule: i * 960, sequence: 2 + i));
  }
  return out.toBytes();
}

List<int> _varint(int v) {
  final out = <int>[v & 0x7f];
  for (v >>= 7; v > 0; v >>= 7) {
    out.insert(0, (v & 0x7f) | 0x80);
  }
  return out;
}

List<int> _chunk(String type, List<int> body, {int? size}) {
  final header = ByteData(12);
  header.setInt64(4, size ?? body.length);
  final bytes = header.buffer.asUint8List()..setAll(0, type.codeUnits);
  return [...bytes, ...body];
}

/// What iOS's AVAudioRecorder produces for Opus: a CAF file.
Uint8List _iosCaf(List<Uint8List> audio, {required int priming, bool unfinalised = false}) {
  final desc = ByteData(32)
    ..setFloat64(0, 16000)
    ..setUint32(16, 0) // variable bytes per packet
    ..setUint32(20, 320) // 20 ms at 16 kHz
    ..setUint32(24, 1);
  desc.buffer.asUint8List().setAll(8, 'opus'.codeUnits);

  final pakt = ByteData(24)
    ..setInt64(0, audio.length)
    ..setInt64(8, audio.length * 320 - priming)
    ..setInt32(16, priming);
  final table = [for (final p in audio) ..._varint(p.length)];

  final data = [0, 0, 0, 1, for (final p in audio) ...p]; // mEditCount, then packets
  return Uint8List.fromList([
    ...'caff'.codeUnits, 0, 1, 0, 0,
    ..._chunk('desc', desc.buffer.asUint8List()),
    ..._chunk('pakt', [...pakt.buffer.asUint8List(), ...table]),
    ..._chunk('data', data, size: unfinalised ? -1 : null),
  ]);
}

class _Page {
  _Page(this.flags, this.granule, this.serial, this.sequence, this.packets);
  final int flags, granule, serial, sequence;
  final List<Uint8List> packets;
}

List<_Page> _parse(Uint8List b) {
  final pages = <_Page>[];
  var pos = 0;
  while (pos < b.length) {
    expect(String.fromCharCodes(b, pos, pos + 4), 'OggS');
    final segments = b[pos + 26];
    var length = 27 + segments;
    for (var i = 0; i < segments; i++) {
      length += b[pos + 27 + i];
    }
    final page = Uint8List.fromList(b.sublist(pos, pos + length));
    final d = ByteData.sublistView(page);
    final stored = d.getUint32(22, Endian.little);
    page.fillRange(22, 26, 0);
    expect(oggCrc(page), stored, reason: 'checksum of page ${pages.length}');

    final packets = <Uint8List>[];
    final pending = BytesBuilder();
    var body = 27 + segments;
    for (var i = 0; i < segments; i++) {
      final len = page[27 + i];
      pending.add(page.sublist(body, body + len));
      body += len;
      if (len < 255) packets.add(pending.takeBytes());
    }
    expect(pending.isEmpty, isTrue, reason: 'no packet continues onto the next page');
    pages.add(_Page(page[5], d.getInt64(6, Endian.little), d.getUint32(14, Endian.little), d.getUint32(18, Endian.little), packets));
    pos += length;
  }
  return pages;
}

/// Checks the RFC 7845 layout and returns the parsed pages.
List<_Page> _expectValidOggOpus(Uint8List out, List<Uint8List> audio) {
  final pages = _parse(out);
  expect(pages.length, greaterThan(2));
  expect(pages.map((p) => p.serial).toSet(), hasLength(1));
  expect(pages.map((p) => p.sequence).toList(), List.generate(pages.length, (i) => i));

  expect(pages[0].flags, 0x02, reason: 'OpusHead page begins the stream');
  expect(pages[0].packets, hasLength(1));
  expect(String.fromCharCodes(pages[0].packets.single, 0, 8), 'OpusHead');
  expect(pages[1].packets, hasLength(1));
  expect(String.fromCharCodes(pages[1].packets.single, 0, 8), 'OpusTags');
  expect(pages[0].granule, 0);
  expect(pages[1].granule, 0);

  final audioPages = pages.sublist(2);
  expect([for (final p in audioPages) ...p.packets], audio, reason: 'Opus packets kept byte-for-byte');
  var decoded = 0;
  for (final p in audioPages) {
    decoded += p.packets.length * 960;
    expect(p.granule, decoded, reason: 'granule counts samples through the end of the page');
  }
  for (final p in audioPages.take(audioPages.length - 1)) {
    expect(p.flags & 0x04, 0);
  }
  expect(audioPages.last.flags & 0x04, 0x04, reason: 'last page ends the stream');
  return pages;
}

void main() {
  test('oggCrc matches the Ogg checksum', () {
    // libogg's lookup table starts 0x00000000, 0x04c11db7, 0x09823b6e, 0x0d4326d9.
    expect(oggCrc(Uint8List.fromList([1])), 0x04c11db7);
    expect(oggCrc(Uint8List.fromList([2])), 0x09823b6e);
    expect(oggCrc(Uint8List.fromList([3])), 0x0d4326d9);
    // CRC-32/POSIX check value 0x765e7680, without its final inversion.
    expect(oggCrc(Uint8List.fromList('123456789'.codeUnits)), 0x89a1897f);
  });

  test('rebuilds Android MediaMuxer Ogg with end-based granules', () {
    final head = _opusHead();
    final audio = _audioPackets(120);
    final pages = _expectValidOggOpus(toOggOpus(_androidOgg(head, audio)), audio);
    expect(pages[0].packets.single, head, reason: "Android's OpusHead is kept");
    expect(pages.length, 2 + 3, reason: '120 packets of 20 ms pack into 1 s pages');
  });

  test('converts iOS CAF Opus to Ogg Opus', () {
    final audio = _audioPackets(37);
    final pages = _expectValidOggOpus(toOggOpus(_iosCaf(audio, priming: 104)), audio);
    final head = ByteData.sublistView(pages[0].packets.single);
    expect(head.getUint8(9), 1, reason: 'mono');
    expect(head.getUint16(10, Endian.little), 312, reason: 'pre-skip scaled from 16 kHz to 48 kHz');
    expect(head.getUint32(12, Endian.little), 16000);
  });

  test('reads a CAF data chunk left at unknown size', () {
    final audio = _audioPackets(5);
    _expectValidOggOpus(toOggOpus(_iosCaf(audio, priming: 0, unfinalised: true)), audio);
  });

  test('rejects other containers', () {
    expect(() => toOggOpus(Uint8List.fromList('ftypM4A '.codeUnits)), throwsFormatException);
  });

  test('rewraps Ogg Opus as CAF for iOS playback', () {
    final audio = _audioPackets(37);
    final caf = oggOpusToCaf(_androidOgg(_opusHead(), audio));
    expect(String.fromCharCodes(caf, 0, 4), 'caff');
    // Reading the CAF back must give the same packets and pre-skip.
    final pages = _expectValidOggOpus(toOggOpus(caf), audio);
    final head = ByteData.sublistView(pages[0].packets.single);
    expect(head.getUint16(10, Endian.little), 312);
    expect(head.getUint32(12, Endian.little), 48000);
  });

  test('writes per-packet frame counts when packet durations vary', () {
    // Every third packet is 60 ms instead of 20 ms.
    final audio = [
      for (final (i, p) in _audioPackets(30).indexed)
        if (i % 3 == 0) Uint8List.fromList([11 << 3, ...p.skip(1)]) else p,
    ];
    final caf = oggOpusToCaf(_androidOgg(_opusHead(), audio));
    expect(ByteData.sublistView(caf).getUint32(8 + 12 + 20), 0, reason: 'variable frames per packet');
    final pages = _parse(toOggOpus(caf));
    expect([for (final p in pages.skip(2)) ...p.packets], audio);
    expect(pages.last.granule, 20 * 960 + 10 * 2880);
  });

  test('rejects non-Ogg input when rewrapping for iOS', () {
    expect(() => oggOpusToCaf(Uint8List.fromList('ftypM4A and then some bytes'.codeUnits)), throwsFormatException);
  });

  test('measures a voice note from its packets, not its granules', () {
    // 250 packets of 20 ms = 5 s, less the 312-sample pre-skip. Android's
    // writer stamps the last page with 249 * 960, i.e. 20 ms too short.
    final android = _androidOgg(_opusHead(), _audioPackets(250));
    const expected = Duration(microseconds: (250 * 960 - 312) * 1000000 ~/ 48000);
    expect(oggOpusDuration(android), expected);
    expect(oggOpusDuration(toOggOpus(android)), expected, reason: 'same length after the upload remux');
  });

  test('measures packets of mixed lengths', () {
    final audio = [
      for (final (i, p) in _audioPackets(30).indexed)
        if (i % 3 == 0) Uint8List.fromList([11 << 3, ...p.skip(1)]) else p,
    ];
    final length = oggOpusDuration(_androidOgg(_opusHead(preSkip: 0), audio));
    expect(length, const Duration(milliseconds: 20 * 20 + 10 * 60));
  });

  test('rejects non-Ogg input when measuring', () {
    expect(() => oggOpusDuration(Uint8List.fromList('ftypM4A and then some bytes'.codeUnits)), throwsFormatException);
    expect(() => oggOpusDuration(_androidOgg(_opusHead(), const [])), throwsFormatException);
  });
}
