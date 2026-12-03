import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/screens/conversation_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('orderItemImage', () {
    test('reads image.link like the web order card', () {
      expect(
        orderItemImage({
          'retailer_id': 'groundnut-oil-1l',
          'name': 'test image',
          'quantity': 1,
          'amount': {'value': 120000, 'offset': 100},
          'image': {'link': 'https://cdn.example.com/oil.png'},
        }),
        'https://cdn.example.com/oil.png',
      );
    });

    test('accepts image.url and a plain image string', () {
      expect(orderItemImage({'image': {'url': 'https://cdn.example.com/a.jpg'}}), 'https://cdn.example.com/a.jpg');
      expect(orderItemImage({'image': 'https://cdn.example.com/b.jpg'}), 'https://cdn.example.com/b.jpg');
      expect(orderItemImage({'image_url': 'https://cdn.example.com/c.jpg'}), 'https://cdn.example.com/c.jpg');
    });

    test('empty when the item has no image', () {
      expect(orderItemImage({'name': 'test image', 'quantity': 1}), '');
    });

    test('a blank image falls through to image_url', () {
      expect(orderItemImage({'image': '', 'image_url': 'https://cdn.example.com/d.jpg'}), 'https://cdn.example.com/d.jpg');
      expect(orderItemImage({'image': {'link': ''}, 'imageUrl': 'https://cdn.example.com/e.jpg'}), 'https://cdn.example.com/e.jpg');
    });
  });

  group('ProductDto image (Catalogs panel, catalogue, product lookups)', () {
    test("uses productImage, the web's field", () {
      final p = ProductDto.fromJson({
        'name': 'Dell Inspiron 9232',
        'price': 1,
        'currency': 'INR',
        'productImage': 'https://cdn.example.com/dell.jpg',
      });
      expect(p.image, 'https://cdn.example.com/dell.jpg');
    });

    test('a blank image field no longer hides productImage', () {
      expect(ProductDto.fromJson({'image': '', 'productImage': 'https://cdn.example.com/x.jpg'}).image, 'https://cdn.example.com/x.jpg');
      expect(ProductDto.fromJson({'image': null, 'productImage': 'https://cdn.example.com/y.jpg'}).image, 'https://cdn.example.com/y.jpg');
    });

    test('other spellings still work', () {
      expect(ProductDto.fromJson({'image': 'https://cdn.example.com/a.jpg'}).image, 'https://cdn.example.com/a.jpg');
      expect(ProductDto.fromJson({'image_url': 'https://cdn.example.com/b.jpg'}).image, 'https://cdn.example.com/b.jpg');
      expect(ProductDto.fromJson({'images': [{'url': 'https://cdn.example.com/c.jpg'}]}).image, 'https://cdn.example.com/c.jpg');
      expect(ProductDto.fromJson({'name': 'No picture'}).image, '');
    });
  });
}
