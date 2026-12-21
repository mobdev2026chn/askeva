import 'dart:convert';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/leads_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<Object?> edit(String listedTitle) async {
    final session = Session();
    final repo = LeadsRepository(ApiClient(session), session);
    return http.runWithClient(() async {
      try {
        await repo.updateQuickReply('q1', 'new title', 'new msg');
        return null;
      } catch (e) {
        return e;
      }
    }, () => MockClient((req) async {
          if (req.method == 'PUT') {
            return http.Response(jsonEncode({'success': false, 'message': 'Quick reply not found'}), 404);
          }
          return http.Response(jsonEncode({
            'success': true,
            'data': [
              {'_id': 'q1', 'title': listedTitle, 'message': 'new msg'},
            ],
          }), 200);
        }));
  }

  test('server saved the edit but answered 404: counts as updated', () async {
    expect(await edit('new title'), isNull);
  });

  test('server really did not save it: the error still shows', () async {
    expect(await edit('old title'), isNotNull);
  });
}
