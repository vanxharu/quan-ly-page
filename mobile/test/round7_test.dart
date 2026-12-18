import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/crm.dart';

void main() {
  test('R5-10 sửa nhãn giữ nhãn PC vừa gắn', () {
    // Mở bảng lúc có [A, B]; trong lúc đó PC gắn C. Bạn bỏ B, thêm D.
    expect(applyLabelEdit(['A', 'B', 'C'], ['A', 'B'], ['A', 'D']), ['A', 'C', 'D']);
    expect(applyLabelEdit(['A'], ['A'], ['A']), ['A']);
  });
  test('R5-10 xoá ghi chú theo chữ + giờ, giữ ghi chú PC vừa thêm', () {
    final fresh = <Map>[
      {'text': 'a', 'at': 1},
      {'text': 'pc', 'at': 2},
      {'text': 'a', 'at': 1},
    ];
    expect(withoutNote(fresh, {'text': 'a', 'at': 1}), [
      {'text': 'pc', 'at': 2},
      {'text': 'a', 'at': 1},
    ]);
    expect(withoutNote(fresh, {'text': 'x', 'at': 9}).length, 3);
  });

  test('R5-11 hai lần sửa cùng phần svc song song (bảng giá + API key) giữ cả hai', () async {
    final old = client;
    addTearDown(() => client = old);
    final store = <String, dynamic>{};
    client = MockClient((req) async {
      final b = jsonDecode(req.body) as Map;
      if (b['action'] == 'vault_set') {
        await Future.delayed(const Duration(milliseconds: 20));
        store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
      }
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    Cloud.data = {};
    await Cloud.load('tok-r511');
    await Future.wait([
      Cloud.updatePart('svc', (s) => {...s, 'packages': [{'id': 'p1'}]}),
      Cloud.updatePart('svc', (s) => {...s, 'apiKey': 'k'}),
    ]);
    final v = store['svc']['value'] as Map;
    expect((v['apiKey'], (v['packages'] as List).length), ('k', 1));
  });
}
