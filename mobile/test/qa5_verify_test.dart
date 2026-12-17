// QA vòng 3 — kiểm lại độc lập bản sửa 03154a1 (QA-501).
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';

Map<String, dynamic> store = {};
Map<String, dynamic> part(List<Map> items) => {
  'at': now(),
  'value': {'items': items, 'gone': {}},
};
Map storedQuote() => ((store['quotes']['value']['items'] as List).single as Map);
List storedQuotes() => store['quotes']['value']['items'] as List;

/// addResp(lineLink, n) → response or throw.
MockClient mk(http.Response Function(Map body, int n) add, List<Map> log) => MockClient((req) async {
  final b = jsonDecode(req.body) as Map;
  if (req.url.host == 'smm.baostar.net') {
    if (b['action'] == 'add') {
      log.add(b);
      return add(b, log.length);
    }
    return http.Response('{}', 200);
  }
  if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
  return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
});

Map mkQuote(String code, List<Map> lines) => {'id': 'q_$code', 'payCode': code, 'state': 'quote', 'at': now(), 'sell': 100000, 'pageKey': '', 'lines': lines};
Map line(String id, String link) => {'id': id, 'serviceId': '1', 'serviceName': 'Like $id', 'link': link, 'qty': 100, 'sell': 50000};

Future<void> seed(Map q) async {
  store = jsonDecode(jsonEncode({'quotes': part([q]), 'orders': part([])})) as Map<String, dynamic>;
  Cloud.data = {};
  await Cloud.load('tok');
}

Future<Object?> tryPlace(Map q, {bool retry = false}) => placeQuote(q, retryUncertain: retry).then<Object?>((v) => v, onError: (Object e) => e);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'}));

  test('V1: ClientException → uncertain persisted to Cloud (PC sees field); no auto re-add; retry=true places & quote removed', () async {
    final log = <Map>[];
    var drop = true;
    final mock = mk((b, n) {
      if (drop) {
        drop = false;
        throw http.ClientException('reset');
      }
      return http.Response(jsonEncode({'order': 9000 + n}), 200);
    }, log);
    client = mock;
    await http.runWithClient(() async {
      final q = mkQuote('V1', [line('a', 'https://fb.com/1')]);
      await seed(q);
      final e = await tryPlace(q);
      expect(e, isA<PlaceError>());
      expect('$e', contains(uncertainMsg), reason: 'bank auto path string-matches this');
      expect(storedQuote()['lines'][0]['uncertain'], isNotNull, reason: 'uncertain synced to vault');
      expect(storedQuote()['creatingAt'], 0);
      // Second + third attempt without confirm: never calls add.
      for (var i = 0; i < 2; i++) {
        final e2 = await tryPlace(storedQuote());
        expect('$e2', contains(uncertainMsg));
      }
      expect(log, hasLength(1));
      expect(await tryPlace(storedQuote(), retry: true), ['9002']);
      expect(log, hasLength(2));
      expect(storedQuotes(), isEmpty, reason: 'quote removed on success');
    }, () => mock);
  });

  test('V2: stale caller object → uncertainLines() empty → placeWithProgress would skip dialog and placeQuote refuses', () async {
    final log = <Map>[];
    final mock = mk((b, n) => throw http.ClientException('reset'), log);
    client = mock;
    await http.runWithClient(() async {
      final q = mkQuote('V2', [line('a', 'https://fb.com/2')]);
      await seed(q);
      await tryPlace(q);
      // The UI's map object (q) is not the one placeQuote mutated (it re-reads Cloud):
      expect(uncertainLines(q), isEmpty, reason: 'dialog gate uses caller object');
      final e = await tryPlace(q); // what placeWithProgress does when no dialog (retryUncertain=false)
      expect('$e', contains(uncertainMsg));
      expect(log, hasLength(1));
    }, () => mock);
  });

  test('V3: HTML (non-JSON) response → uncertain; JSON error → sure (retryable)', () async {
    final log = <Map>[];
    final mock = mk((b, n) {
      if (b['link'] == 'https://fb.com/html') return http.Response('<html>502</html>', 502);
      return http.Response(jsonEncode({'error': 'Not enough funds'}), 200);
    }, log);
    client = mock;
    await http.runWithClient(() async {
      final q = mkQuote('V3', [line('a', 'https://fb.com/html'), line('b', 'https://fb.com/json')]);
      await seed(q);
      final e = await tryPlace(q);
      expect(e, isA<PlaceError>());
      final ls = storedQuote()['lines'] as List;
      expect(ls[0]['uncertain'], isNotNull);
      expect(ls[1]['uncertain'], isNull);
      expect(uncertainLines(storedQuote()).map((l) => l['id']), ['a']);
      // "Bỏ qua dòng này" = retry false: line b retried, line a not.
      await tryPlace(storedQuote());
      expect(log.map((b) => b['link']), ['https://fb.com/html', 'https://fb.com/json', 'https://fb.com/json']);
    }, () => mock);
  });

  test('V4: "Bỏ qua dòng này": other line placed, uncertain line kept, quote kept with error', () async {
    final log = <Map>[];
    var n0 = 0;
    final mock = mk((b, n) {
      n0++;
      if (n0 == 1) throw http.ClientException('reset');
      return http.Response(jsonEncode({'order': 9100 + n}), 200);
    }, log);
    client = mock;
    await http.runWithClient(() async {
      final q = mkQuote('V4', [line('a', 'https://fb.com/a'), line('b', 'https://fb.com/b')]);
      await seed(q);
      final e = await tryPlace(q);
      expect((e as PlaceError).ids, ['9102']);
      final e2 = await tryPlace(storedQuote());
      expect((e2 as PlaceError).ids, ['9102'], reason: 'b already done; a skipped');
      expect(log, hasLength(2));
      expect(storedQuotes(), hasLength(1));
      expect(storedQuote()['lines'][1]['uncertain'], isNull);
    }, () => mock);
  });
}
