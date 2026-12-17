// QA vòng 3 (QA-5xx): test QA-501 đỏ trên mã cũ; nay xanh. Thêm 2 ca Debugger viết sau khi sửa.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // QA-501: Baostar nhận lệnh 'add' (đơn đã chạy, đã trừ tiền) nhưng kết nối rớt trước khi app nhận phản hồi
  // → placeQuote coi là "dòng lỗi", báo "thử lại" → bấm Tạo đơn lần 2 tạo đơn Baostar thứ hai cho cùng dòng.
  test('QA-501: dropped connection after Baostar accepted add → retry creates a 2nd paid order', () async {
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    var baostarOrders = 0, dropNext = true;
    final mock = MockClient((req) async {
      final b = jsonDecode(req.body) as Map;
      if (req.url.host == 'smm.baostar.net') {
        if (b['action'] == 'add') {
          baostarOrders++; // máy chủ Baostar đã tạo đơn
          if (dropNext) {
            dropNext = false;
            throw http.ClientException('Connection reset by peer', req.url);
          }
          return http.Response(jsonEncode({'order': 7000 + baostarOrders}), 200);
        }
        return http.Response('{}', 200);
      }
      if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    client = mock;
    await http.runWithClient(() async {
      final q = {
        'id': 'q_DV501',
        'payCode': 'DV501',
        'state': 'quote',
        'at': now(),
        'sell': 100000,
        'pageKey': '',
        'lines': [
          {'id': 'a', 'serviceId': '1', 'serviceName': 'Like', 'link': 'https://fb.com/p/1', 'qty': 100, 'sell': 100000},
        ],
      };
      store = jsonDecode(jsonEncode({'quotes': part([q]), 'orders': part([])})) as Map<String, dynamic>;
      Cloud.data = {};
      await Cloud.load('tok');

      final err = await placeQuote(q).then<Object?>((_) => null, onError: (Object e) => e);
      expect(err, isA<PlaceError>(), reason: 'app reports the line as failed, "thử lại"');
      expect(baostarOrders, 1, reason: 'but Baostar already created (and charged) the order');

      final saved = ((store['quotes']['value']['items'] as List).single as Map);
      await placeQuote(saved).then<Object?>((_) => null, onError: (Object e) => e);
      expect(baostarOrders, 1, reason: 'BUG QA-501: retry placed a SECOND Baostar order for the same quote line');
      final again = ((store['quotes']['value']['items'] as List).single as Map);
      expect(uncertainLines(again), hasLength(1));
      // Văn đã kiểm Baostar, chắc chắn chưa có đơn → bấm "Vẫn tạo lại".
      expect(await placeQuote(again, retryUncertain: true), ['7002']);
      expect(baostarOrders, 2);
    }, () => mock);
  });

  test('QA-501: Baostar trả lỗi rõ ràng (thiếu số dư) → không coi là "chưa rõ", bấm lại tạo được', () async {
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    var adds = 0;
    final mock = MockClient((req) async {
      final b = jsonDecode(req.body) as Map;
      if (req.url.host == 'smm.baostar.net') {
        if (b['action'] == 'add') {
          adds++;
          if (adds == 1) return http.Response(jsonEncode({'error': 'Not enough funds on balance'}), 200);
          return http.Response(jsonEncode({'order': 8000 + adds}), 200);
        }
        return http.Response('{}', 200);
      }
      if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    client = mock;
    await http.runWithClient(() async {
      final q = {
        'id': 'q_DV502',
        'payCode': 'DV502',
        'state': 'quote',
        'at': now(),
        'sell': 100000,
        'pageKey': '',
        'lines': [
          {'id': 'a', 'serviceId': '1', 'serviceName': 'Like', 'link': 'https://fb.com/p/2', 'qty': 100, 'sell': 100000},
        ],
      };
      store = jsonDecode(jsonEncode({'quotes': part([q]), 'orders': part([])})) as Map<String, dynamic>;
      Cloud.data = {};
      await Cloud.load('tok');
      await placeQuote(q).then<Object?>((_) => null, onError: (Object e) => e);
      final saved = ((store['quotes']['value']['items'] as List).single as Map);
      expect(uncertainLines(saved), isEmpty);
      expect(await placeQuote(saved), ['8002']);
    }, () => mock);
  });
}
