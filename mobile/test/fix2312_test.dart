// Tối 23/12: app bị tắt đúng lúc đang tạo đơn thì lần sau phải hỏi lại, không tự tạo đơn lần 2 trên Baostar.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('khoá tạo đơn còn sót quá 3 phút = chưa rõ: hỏi trước, đồng ý mới tạo lại', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    var adds = 0;
    final q = {
      'id': 'q1',
      'payCode': 'DV1',
      'state': 'paid',
      'at': now(),
      'sell': 1000,
      'creatingAt': now() - 200000,
      'lines': [
        for (final id in ['a', 'b'])
          {
            'id': id,
            'serviceId': '1',
            'serviceName': 'Like',
            'link': 'https://fb.com/p/$id',
            'qty': 100,
            'sell': 500,
            if (id == 'a') 'done': {'orderId': 'o', 'providerOrderId': '5'},
          },
      ],
    };
    Map<String, dynamic> part(List items) => {
      'at': 1,
      'value': {'items': items, 'gone': {}},
    };
    var store = jsonDecode(jsonEncode({'quotes': part([q]), 'orders': part([])})) as Map<String, dynamic>;
    client = MockClient((req) async {
      final b = jsonDecode(req.body) as Map;
      if (req.url.host == 'smm.baostar.net') return http.Response(b['action'] == 'add' ? jsonEncode({'order': 7000 + ++adds}) : '{}', 200);
      if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    Cloud.data = {};
    await Cloud.load('tok');
    expect(uncertainLines(q).map((l) => l['id']), ['b']);
    await expectLater(placeQuote(q), throwsA(isA<PlaceError>()));
    expect(adds, 0);
    final saved = (store['quotes']['value']['items'] as List).single as Map;
    expect(uncertainLines(saved).map((l) => l['id']), ['b'], reason: 'mở khoá xong vẫn nhớ dòng chưa rõ');
    expect(await placeQuote(saved, retryUncertain: true), ['5', '7001']);
  });
}
