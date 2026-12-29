import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/warranty.dart';

import 'fake_vault.dart';

void main() {
  const day = 86400000, link = 'https://www.instagram.com/lan';
  final c = Conversation(FbPage('P', 'Shop', 't', ''), 't_1', '', 'U', 'Lan', DateTime.now(), 0);
  Map<String, dynamic> order(String id, {String name = 'Follow', String status = 'done', int ago = 5, Map extra = const {}}) => {
    'id': 'o$id',
    'source': 'service',
    'psid': 'U',
    'providerOrderId': id,
    'serviceId': '7',
    'serviceName': name,
    'displayName': 'Tăng theo dõi',
    'link': link,
    'status': status,
    'svcStatus': 'Completed',
    'at': now() - (ago + 1) * day,
    'completedAt': now() - ago * day,
    'items': [
      {'qty': 1000, 'price': 50, 'cost': 10},
    ],
    ...extra,
  };

  test('hạn bảo hành theo tên máy chủ, cờ refill, trạng thái', () {
    bool ok(Map o, [SmmService? s]) => warrantyState(o, s).$1;
    expect(ok(order('1', name: 'Follow BH 30 ngày')), isTrue);
    expect(ok(order('1', name: 'Follow bảo hành 3 ngày')), isFalse);
    expect(ok(order('1', name: 'Follow BH 1 tháng', ago: 20)), isTrue);
    expect(ok(order('1', name: 'Follow BH 30 ngày', ago: 0)), isFalse, reason: 'chưa đủ 24 giờ');
    expect(ok(order('1', name: 'Follow BH 30 ngày', status: 'shipping')), isFalse);
    expect(ok(order('1')), isFalse);
    expect(ok(order('1'), SmmService('7', 'Follow', '', 1, 1, 9, refill: true)), isTrue);
    expect(ok(order('1', name: 'Follow KBH'), SmmService('7', 'Follow', '', 1, 1, 9, refill: true)), isFalse);
    expect(
      ok(
        order(
          '1',
          name: 'Follow BH 30 ngày',
          extra: {
            'refills': [
              {'id': '1', 'status': 'Pending'},
            ],
          },
        ),
      ),
      isFalse,
    );
  });

  test('đơn của khách: bỏ đơn huỷ, đơn bù, quá 90 ngày, khách khác', () {
    final got = warrantyOrders(
      c,
      orders: [
        order('1'),
        order('2', status: 'cancelled'),
        order('3', extra: {'warrantyFor': 'o1'}),
        order('4', ago: 95),
        order('5', extra: {'psid': 'X'}),
      ],
    );
    expect(got.map((o) => o['id']), ['o1']);
  });

  late List<Map> calls;
  late Map<String, dynamic> store;
  Future<void> open(WidgetTester t, List<Map> orders, http.Response Function(Map) baostar) async {
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    Cloud.clearCache().ignore(); // hàng đợi lưu mới cho đồng hồ giả của test này
    calls = [];
    store = {
      'orders': {
        'at': 1,
        'value': {'items': orders, 'gone': {}},
      },
    };
    final real = client;
    addTearDown(() => client = real);
    const head = {'content-type': 'application/json; charset=utf-8'};
    client = MockClient((r) async {
      final b = r.body.isEmpty ? {} : jsonDecode(r.body) as Map;
      if (b['key'] != null) {
        if (b['action'] == 'services') {
          return http.Response(
            jsonEncode([
              {'service': 7, 'name': 'Follow A', 'rate': 10000, 'min': 100, 'max': 5000},
            ]),
            200,
            headers: head,
          );
        }
        calls.add(b);
        return baostar(b);
      }
      if (b['action'] == 'vault_set') applyParts(store, b['parts']);
      return http.Response(jsonEncode({'data': store}), 200, headers: head);
    });
    session.token = 'tok';
    Cloud.data = {};
    await t.pumpWidget(MaterialApp(home: WarrantySheet(c)));
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 400));
    }
  }

  List<Map> saved() => ((store['orders'] as Map)['value']['items'] as List).cast<Map>();

  // Một test cho cả hai cách: hàng đợi lưu của Cloud là biến tĩnh, không chạy tiếp qua đồng hồ giả của test khác.
  testWidgets('đơn bù nhớ máy chủ, link, số lượng cũ, sửa được; đơn còn hạn gửi refill miễn phí', (t) async {
    const other = 'https://www.instagram.com/hoa';
    await open(t, [
      order('1', ago: 4), // mới hơn đơn 2 hẳn một ngày: thứ tự không phụ thuộc mili giây lúc chạy
      order('2', name: 'Follow BH 30 ngày', extra: {'link': other}),
    ], (b) => http.Response(b['action'] == 'refill' ? '{"refill": 5}' : '{"order": 99}', 200));
    expect(find.text('Chọn đơn để bảo hành'), findsOneWidget);
    await t.tap(find.byType(Checkbox).last);
    await t.pump();
    expect(find.textContaining('Còn 25 ngày bảo hành'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'refill: không có gì để sửa');
    await t.tap(find.byType(Checkbox).first);
    await t.pump();
    expect(find.textContaining('Máy chủ #7'), findsOneWidget);
    expect(find.widgetWithText(TextField, link), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, '1000'), '50');
    await t.pump();
    await t.tap(find.textContaining('Bảo hành 2 đơn'));
    await t.pump();
    expect(find.textContaining('Số lượng phải từ 100'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, '50'), '300');
    await t.pump();
    await t.tap(find.textContaining('Bảo hành 2 đơn'));
    await settle(t);
    expect(calls, isEmpty, reason: 'phải hỏi trước khi trừ tiền');
    await t.tap(find.text('Đồng ý'));
    await settle(t);
    await settle(t);
    expect(calls, [
      allOf(containsPair('action', 'add'), containsPair('service', 7), containsPair('link', link), containsPair('quantity', 300)),
      allOf(containsPair('action', 'refill'), containsPair('order', 2)),
    ]);
    final o = saved().singleWhere((o) => o['warrantyFor'] == 'o1');
    expect([o['providerOrderId'], orderSell(o), orderCost(o), o['psid']], ['99', 0, 3000, 'U']);
    expect((saved().singleWhere((o) => o['id'] == 'o2')['refills'] as List).single, containsPair('id', '5'));
    await t.tap(find.text('Không nhắn'));
    await settle(t);
  });

  testWidgets('mất kết nối lúc tạo đơn bù: bỏ chọn, không tự gửi lại', (t) async {
    await open(t, [order('1')], (b) => throw http.ClientException('rớt mạng'));
    await t.tap(find.textContaining('Bảo hành 1 đơn'));
    await settle(t);
    await t.tap(find.text('Đồng ý'));
    await settle(t);
    expect(calls, hasLength(1));
    expect(find.textContaining('Chưa rõ Baostar đã nhận chưa'), findsOneWidget);
    expect(find.text('Chọn đơn để bảo hành'), findsOneWidget);
    expect(saved(), hasLength(1));
  });
}
