// Lên đơn like lẻ bù cho bài VIP vẫn thiếu like (tệp riêng: hàng đợi lưu của Cloud là biến tĩnh, không chung được đồng hồ giả với warranty_test).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart' show isVipOrder;
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/warranty.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  late List<Map> calls;
  final told = <String>[]; // chữ app nhắn khách
  late Map<String, dynamic> store;
  Future<void> open(WidgetTester t, List<Map> orders, http.Response Function(Map) baostar, {List<VipShort> vip = const []}) async {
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
      if (r.url.path.endsWith('/messages') && (b['message'] as Map?)?['text'] != null) told.add('${b['message']['text']}');
      if (b['action'] == 'vault_set') applyParts(store, b['parts']);
      return http.Response(jsonEncode({'data': store}), 200, headers: head);
    });
    session.token = 'tok';
    Cloud.data = {};
    await t.pumpWidget(MaterialApp(home: WarrantySheet(c, vip: vip)));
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

  testWidgets('bù bài VIP thiếu like: nhớ máy chủ, đủ mức tối thiểu, dấu riêng từng bài, đơn bù không bị coi là gói VIP', (t) async {
    SharedPreferences.setMockInitialValues({'vipBuSvc': '7'});
    const p1 = 'https://www.facebook.com/a/posts/1', p2 = 'https://www.facebook.com/a/posts/2';
    final o = order('1', name: 'Facebook vip like | 5 bài / ngày', status: 'shipping', extra: {'displayName': 'Vip like (theo tháng)', 'link': 'https://www.facebook.com/9'});
    var n = 0;
    await open(t, [o], (b) => n++ == 0 ? throw http.ClientException('rớt mạng') : http.Response('{"order": 99}', 200), vip: [
      (o: o, id: '1', link: p1, text: 'Bài một', miss: 30),
      (o: o, id: '2', link: p2, text: 'Bài hai', miss: 150),
    ]);
    expect(find.text('Baostar bù miễn phí'), findsNothing);
    await t.tap(find.textContaining('Lên gói bù 2 bài'));
    await settle(t);
    await t.tap(find.text('Đồng ý'));
    await settle(t);
    await settle(t);
    expect([for (final x in calls) (x['link'], x['quantity'])], [(p1, 100), (p2, 150)]);
    final bu = saved().singleWhere((x) => x['warrantyFor'] == 'o1');
    expect([bu['vipPost'], orderSell(bu), isVipOrder(bu), bu['psid']], ['2', 0, false, 'U']);
    final marks = saved().singleWhere((x) => x['id'] == 'o1')['buPosts'] as Map;
    expect([(marks['1'] as num) > 0, marks['2']], [true, 0], reason: 'bài 1 chưa rõ thì vẫn phải cảnh báo dù bài 2 xong');
    // Tự nhắn khách, chỉ kể bài đã lên đơn được, không nhắc bảo hành.
    expect(find.text('Gửi khách'), findsNothing);
    expect(told, [allOf(contains('Bù 150 like'), contains(p2), isNot(contains('30 like')), isNot(contains('bảo hành')))]);
  });
}
