import 'package:askeva_app/widgets/media_viewer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mediaFileName', () {
    test('drops the upload timestamp prefix', () {
      expect(
        mediaFileName('https://x.digitaloceanspaces.com/media/2026-10-24T09%3A12%3A33.120Z-offer%20flyer.jpg'),
        'offer flyer.jpg',
      );
    });

    test('keeps a plain file name and ignores the query', () {
      expect(mediaFileName('https://cdn.example.com/a/b/invoice.pdf?sig=abc'), 'invoice.pdf');
    });

    test('falls back when the URL has no path', () {
      expect(mediaFileName('https://cdn.example.com'), 'file');
    });
  });
}
