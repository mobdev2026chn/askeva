import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/chat_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingClient extends ApiClient {
  _RecordingClient(super.session);
  final posts = <(String, Object?)>[];

  @override
  Future<dynamic> post(String path, {Object? body, bool auth = true, Map<String, String>? extraHeaders, bool webHeaders = false}) async {
    posts.add((path, body));
    return {'success': true};
  }
}

void main() {
  test('markRead sends the same request as the web chat list', () async {
    final session = Session()..token = 't';
    final client = _RecordingClient(session);
    await ChatRepository(client, session).markRead('919944446953');
    expect(client.posts, hasLength(1));
    expect(client.posts.single.$1, '/chat/markread');
    expect(client.posts.single.$2, {'number': '919944446953'});
  });
}
