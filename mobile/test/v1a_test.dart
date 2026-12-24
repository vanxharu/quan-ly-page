// Vòng 1 đội A: tiền và đơn (chưa rõ Baostar nhận chưa, bấm 2 lần, ghi bản cũ đè bản mới, đơn giữ trên máy).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/orderdetail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> store = {};
  var locked = false, adds = 0, refills = 0;
  Object? addReply; // null = trả mã đơn
  Completer<void>? holdServices;
  Future<void> Function()? onSet;
  Map<String, dynamic> list(List<Map> items) => {
    'at': 5,
    'value': {'items': items, 'gone': {}},
  };
  List<Map> vault(String k) => (store[k]['value']['items'] as List).cast<Map>();
  Map quote({String pkg = ''}) => {
    'id': 'q1', 'payCode': 'DV1$pkg', 'state': 'paid', 'at': 10, 'updatedAt': 10, 'sell': 1000, 'paidAmount': 1000, //
    'lines': [
      {'id': 'l1', 'packageId': pkg, 'serviceId': '1', 'serviceName': 'Like', 'link': 'https://fb.com/p/1', 'qty': 100, 'sell': 1000},
    ],
  };

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    SharedPreferences.setMockInitialValues({});
    locked = false;
    adds = refills = 0;
    addReply = holdServices = onSet = null;
    store = {
      'quotes': list([quote()]),
      'orders': list([]),
      'svc': {
        'at': 1,
        'value': {
          'packages': [
            {'id': 'vip', 'name': 'Facebook · Like · VIP', 'kind': 'unit', 'serviceId': '1'},
          ],
        },
      },
    };
    client = MockClient((r) async {
      final b = jsonDecode(r.body) as Map;
      if (r.url.host == 'smm.baostar.net') {
        switch (b['action']) {
          case 'services':
            await holdServices?.future;
            return http.Response(jsonEncode([{'service': 1, 'name': 'Like', 'rate': 5000, 'min': 1, 'max': 9999}]), 200);
          case 'refill':
            refills++;
            return http.Response('{"refill": 9}', 200);
        }
        adds++;
        return http.Response(jsonEncode(addReply ?? {'order': 7000 + adds}), addReply == null ? 200 : 500);
      }
      if (locked) return http.Response('{}', 402);
      if (b['action'] == 'vault_set') {
        await onSet?.call();
        applyParts(store, b['parts']);
      }
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    await Cloud.clearCache();
    await Cloud.load('tok');
  });

  test('Baostar trả lời thiếu mã đơn (web lỗi giữa chừng): chưa rõ, chạy lại không tự gửi lần 2', () async {
    addReply = {'message': 'Server Error'};
    await expectLater(placeQuote(quote()), throwsA(isA<PlaceError>()));
    addReply = null;
    await expectLater(placeQuote(quote()), throwsA(isA<PlaceError>().having((e) => e.message, 'message', contains(uncertainMsg))));
    expect(adds, 1);
    expect(await placeQuote(quote(), retryUncertain: true), ['7002']);
  });

  test('bấm tạo đơn 2 lần lúc còn tải máy chủ (gói VIP), báo giá đổi ở máy chủ giữa chừng: chỉ một loạt đơn', () async {
    store['quotes'] = list([quote(pkg: 'vip')])..['at'] = 6;
    await Cloud.load('tok');
    holdServices = Completer();
    final a = placeQuote(quote(pkg: 'vip'));
    await Future.delayed(const Duration(milliseconds: 20));
    final second = expectLater(placeQuote(quote(pkg: 'vip')), throwsA(isA<ApiError>()));
    await Future.delayed(const Duration(milliseconds: 20));
    holdServices!.complete();
    expect(await a, hasLength(1));
    await second;
    expect(adds, 1);
  });

  test('sửa báo giá trên bản mới nhất: máy khác đã ghi thu / đang tạo đơn / đã tạo xong', () async {
    final old = {...quote(), 'state': 'quote', 'paidAmount': 0};
    expect((await freshQuote(old))['state'], 'paid');
    store['quotes'] = list([{...quote(), 'creatingAt': now()}])..['at'] = 7;
    await expectLater(freshQuote(old), throwsA(isA<ApiError>()));
    store['quotes'] = list([])..['at'] = 8;
    await expectLater(freshQuote(old), throwsA(isA<ApiError>()));
  });

  test('đang gửi bù mà luồng nhận chuyển khoản vừa giữ thêm đơn: không xoá mất đơn đó', () async {
    locked = true;
    await Cloud.saveList('orders', upsert: [{'id': 'o1', 'at': 1, 'status': 'new'}]);
    expect(waitingText(), contains('1 đơn'));
    locked = false;
    onSet = () async {
      onSet = null;
      final p = await SharedPreferences.getInstance(), w = jsonDecode(p.getString(Cloud.waitKey)!) as Map;
      (w['orders']['items'] as List).add({'id': 'o2', 'at': 2, 'updatedAt': now(), 'status': 'new'});
      await p.setString(Cloud.waitKey, jsonEncode(w));
    };
    await Cloud.flushWaiting();
    await Cloud.flushWaiting();
    expect(vault('orders').map((o) => o['id']), unorderedEquals(['o1', 'o2']));
    expect(waitingText(), '');
  });

  testWidgets('chi tiết đơn mở lâu rồi gửi bảo hành: không xoá dấu "đã báo khách" máy chủ vừa ghi', (t) async {
    final old = <String, dynamic>{'id': 'o1', 'at': 1, 'updatedAt': 1, 'providerOrderId': '5', 'status': 'done', 'svcStatus': 'Completed', 'refillable': true, 'items': []};
    store['orders'] = list([{...old, 'updatedAt': 2, 'doneSentAt': 99}])..['at'] = 9;
    t.view.physicalSize = const Size(1200, 3000);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: OrderDetailScreen(old, '')));
    await t.tap(find.text('Bảo hành (refill)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Đồng ý'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
    }
    expect(refills, 1);
    expect(vault('orders').single['doneSentAt'], 99);
    expect((vault('orders').single['refills'] as List).single['id'], '9');
  });
}

