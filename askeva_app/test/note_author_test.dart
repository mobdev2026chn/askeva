import 'package:askeva_app/api/notes_order.dart';
import 'package:flutter_test/flutter_test.dart';

// Ticket and appointment notes print "by <email>" the way the web does:
// createdBy, then author, else System.
void main() {
  test('uses createdBy, then author, then System', () {
    expect(noteAuthor({'createdBy': 'productmanager@tunepath.com'}), 'productmanager@tunepath.com');
    expect(noteAuthor({'author': 'eshan@x.com'}), 'eshan@x.com');
    expect(noteAuthor({}), 'System');
  });

  test('skips blank values and reads an author object', () {
    expect(noteAuthor({'createdBy': '', 'author': 'eshan@x.com'}), 'eshan@x.com');
    expect(noteAuthor({'createdBy': {'email': 'a@b.com', 'name': 'A'}}), 'a@b.com');
    expect(noteAuthor({'createdBy': '  '}), 'System');
  });
}
