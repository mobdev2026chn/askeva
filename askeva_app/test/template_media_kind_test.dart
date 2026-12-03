import 'package:askeva_app/screens/conversation_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('templateMediaKind', () {
    test('reads headerType from /templates/approved', () {
      expect(templateMediaKind({'headerType': 'image', 'message': 'testing template'}), 'image');
      expect(templateMediaKind({'headerType': 'VIDEO'}), 'video');
      expect(templateMediaKind({'headerType': 'file'}), 'file');
      expect(templateMediaKind({'headerType': 'document'}), 'file');
    });

    test('text and missing headers need no upload', () {
      expect(templateMediaKind({'headerType': 'text', 'message': 'Hi'}), '');
      expect(templateMediaKind({'message': 'Hi'}), '');
    });

    test('falls back to the HEADER component format', () {
      expect(
        templateMediaKind({
          'components': [
            {'type': 'HEADER', 'format': 'IMAGE'},
            {'type': 'BODY', 'text': 'Hello'},
          ],
        }),
        'image',
      );
    });

    test('a body that merely mentions "image" is not a media template', () {
      expect(templateMediaKind({'headerType': 'text', 'message': 'See the image on our site'}), '');
    });
  });
}
