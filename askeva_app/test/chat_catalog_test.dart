import 'dart:async';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/commerce_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers the commerce endpoints from memory and records each request.
/// Product requests wait on [gate] so a test can see them all in flight.
class _FakeClient extends ApiClient {
  _FakeClient(super.session);

  final calls = <String>[];
  Completer<void> gate = Completer<void>()..complete();
  int inFlight = 0;
  int maxInFlight = 0;
  List<Map<String, dynamic>> catalogs = [
    {'_id': 'm1', 'catalogId': 'fb1', 'name': 'Oils'},
    {'_id': 'm2', 'catalogId': 'fb2', 'name': 'Snacks'},
  ];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query, bool auth = true, bool webHeaders = false}) async {
    calls.add(path);
    if (path == '/commerce/catalogs') return {'data': catalogs};
    if (path.startsWith('/commerce/products/m')) {
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await gate.future;
      inFlight--;
      final id = path.split('/').last;
      return {
        'data': [
          {'_id': 'p-$id', 'name': 'Product $id', 'price': 100, 'retailerId': 'r-$id'},
        ],
      };
    }
    return {'data': []};
  }
}

void main() {
  late Session session;
  late _FakeClient client;
  late CommerceRepository repo;

  setUp(() {
    session = Session()..token = 'token-a';
    client = _FakeClient(session);
    repo = CommerceRepository(client, session);
  });

  test('loads every catalog at the same time', () async {
    client.gate = Completer<void>();
    final load = repo.loadChatCatalog();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(client.maxInFlight, 2);
    client.gate.complete();
    final catalog = await load;
    expect(catalog.catalogs, hasLength(2));
    expect(catalog.products.map((p) => p.catalogId), containsAll(['fb1', 'fb2']));
  });

  test('callers during a load share it, and later ones get the cache', () async {
    final a = repo.loadChatCatalog();
    final b = repo.loadChatCatalog(); // e.g. the Catalogue sheet opening mid-load
    await Future.wait([a, b]);
    await repo.loadChatCatalog();
    expect(client.calls.where((c) => c == '/commerce/catalogs'), hasLength(1));
    expect(repo.cachedChatCatalog?.products, hasLength(2));
  });

  test("only connected catalogs, like the web: no tabs for ones that can't be sent", () async {
    client.catalogs = [
      {'_id': 'm1', 'catalogId': 'fb1', 'name': 'Commerce', 'isConnected': true},
      {'_id': 'm2', 'catalogId': 'fb2', 'name': 'Car', 'isConnected': false},
    ];
    final catalog = await repo.loadChatCatalog();
    expect(catalog.catalogs.map((c) => c['name']), ['Commerce']);
    expect(catalog.products.map((p) => p.name), ['Product m1']);
    expect(client.calls, isNot(contains('/commerce/products/m2')), reason: "the other catalog's products aren't even fetched");
  });

  test('connectedCatalogs: no flag counts as connected, none connected gives none', () {
    expect(CommerceRepository.connectedCatalogs([{'name': 'A'}, {'name': 'B', 'isConnected': 'true'}]), hasLength(2));
    expect(CommerceRepository.connectedCatalogs([{'name': 'A', 'isConnected': false}]), isEmpty);
  });

  test('another account never sees the cached catalogue', () async {
    await repo.loadChatCatalog();
    session.token = 'token-b';
    expect(repo.cachedChatCatalog, isNull);
    await repo.loadChatCatalog();
    expect(client.calls.where((c) => c == '/commerce/catalogs'), hasLength(2));
  });
}
