// Lên đơn Baostar cho tài sản của mình: đơn không giá bán, không tính doanh thu; tự lên đơn bài mới theo từng Page.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/assets.dart';
import 'package:quanlypage/cloud.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final page = FbPage('111', 'Shop A', 'tok', '');
  final svc = SmmService('9', 'Like bài viết VN', 'Facebook Like bài viết', 6620, 50, 50000);

  test('ownQuote: giá bán 0, khách "Tài sản của tôi", không PSID (không nhắn ai)', () {
    final q = ownQuote([newLine(svc: svc, link: 'https://www.facebook.com/111/posts/1', qty: 100, sell: 70000)], page);
    expect(q['own'], true);
    expect(q['customerKey'], ownKey);
    expect(q['sell'], 0);
    expect((q['lines'] as List).first['sell'], 0);
    expect(q['cost'], 662);
    expect(q['customer']['name'], ownName);
    expect(q['psid'], '');
    expect(q['pageKey'], '111');
    expect(isOwnOrder(q), true);
  });

  test('orderRecord ghi own; đơn máy chủ chỉ có customerKey own vẫn nhận ra', () {
    final q = ownQuote([newLine(svc: svc, link: 'https://fb.com/x', qty: 100, sell: 0)], page);
    final o = orderRecord(providerOrderId: '5', provider: 'smm.baostar.net', line: (q['lines'] as List).first as Map, quote: q);
    expect(o['own'], true);
    expect(orderSell(o), 0);
    expect(orderCost(o), closeTo(662, 1));
    expect(isOwnOrder({'customerKey': 'own'}), true);
    expect(isOwnOrder({'customerKey': '111|Lan'}), false);
  });

  test('AutoOwn lưu / đọc theo từng Page', () async {
    SharedPreferences.setMockInitialValues({});
    await AutoOwnStore.save('111', const AutoOwn(on: true, serviceId: '9', name: 'Like', qty: 200));
    await AutoOwnStore.save('222', const AutoOwn(on: false, serviceId: '9', name: 'Like', qty: 100));
    final a = await AutoOwnStore.load();
    expect(a['111']!.on, true);
    expect(a['111']!.qty, 200);
    expect(a['222']!.on, false);
  });

  group('autoOrderNewPost', () {
    Map<String, dynamic> store = {};
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = {};
      client = MockClient((req) async {
        final b = jsonDecode(req.body) as Map;
        if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
        return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      Cloud.data = {};
      await Cloud.load('tok');
    });

    Future<List<SmmService>> svcs() async => [svc];

    test('Page chưa bật: không làm gì', () async {
      expect(await autoOrderNewPost(page, '111_1', null, services: svcs), '');
      await AutoOwnStore.save('111', const AutoOwn(on: false, serviceId: '9', name: 'Like', qty: 200));
      expect(await autoOrderNewPost(page, '111_1', null, services: svcs), '');
      expect(store['quotes'], isNull);
    });

    test('Bài hẹn giờ: lưu báo giá đã thu, máy chủ tạo đơn sau giờ đăng 3 phút', () async {
      await AutoOwnStore.save('111', const AutoOwn(on: true, serviceId: '9', name: 'Like', qty: 200));
      final at = DateTime.now().add(const Duration(hours: 2));
      final r = await autoOrderNewPost(page, '111_22', at, services: svcs);
      expect(r, startsWith('🚀 Tự lên đơn'));
      final q = (store['quotes']['value']['items'] as List).single as Map;
      expect(q['state'], 'paid');
      expect(q['own'], true);
      expect(q['customerKey'], 'own');
      expect(q['scheduleAt'], at.add(autoOrderDelay).millisecondsSinceEpoch);
      expect(q['link'], 'https://www.facebook.com/111/posts/22');
      expect(q['qty'], 200);
      expect(q['sell'], 0);
    });

    test('Số lượng ngoài giới hạn máy chủ thì kẹp lại; máy chủ đã đóng thì báo, không ném lỗi', () async {
      await AutoOwnStore.save('111', const AutoOwn(on: true, serviceId: '9', name: 'Like', qty: 10));
      await autoOrderNewPost(page, '111_3', DateTime.now().add(const Duration(hours: 1)), services: svcs);
      expect(((store['quotes']['value']['items'] as List).single as Map)['qty'], 50);
      await AutoOwnStore.save('111', const AutoOwn(on: true, serviceId: '404', name: 'Like', qty: 100));
      expect(await autoOrderNewPost(page, '111_4', null, services: svcs), startsWith('⚠️ Chưa tự lên đơn được'));
    });
  });
}
