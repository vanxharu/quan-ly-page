// Chọn bài để lên đơn Baostar: nhận ra bài đã lên đơn, lọc bài chưa lên đơn / ít tương tác, Đồng ý trên thông báo bài mới.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/assets.dart';
import 'package:quanlypage/cloud.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  final page = FbPage('111', 'Shop A', 'tok', '');
  final svc = SmmService('9', 'Like bài viết VN', 'Facebook Like bài viết', 6620, 50, 50000);
  PagePost post(String id, {int r = 0, int c = 0, int s = 0, int daysAgo = 0}) =>
      PagePost(page, id, 'x', '', 'https://www.facebook.com/shopa/posts/pfbid0abc', DateTime(2026, 12, 27).subtract(Duration(days: daysAgo)), false, reactions: r, comments: c, shares: s);

  test('linkIsPost: link dựng từ mã bài, permalink, link có mã số bài', () {
    expect(linkIsPost('https://www.facebook.com/111/posts/123456789', '111_123456789', ''), true);
    expect(linkIsPost('https://m.facebook.com/111/posts/123456789/', '111_123456789', ''), true);
    expect(linkIsPost('https://www.facebook.com/shopa/posts/pfbid0abc', '111_123456789', 'https://www.facebook.com/shopa/posts/pfbid0abc'), true);
    expect(linkIsPost('https://www.facebook.com/photo.php?fbid=123456789', '111_123456789', ''), true);
    expect(linkIsPost('https://www.facebook.com/111/posts/1234567890', '111_123456789', ''), false, reason: 'mã số dài hơn là bài khác');
    expect(linkIsPost('', '111_123456789', ''), false);
  });

  test('ownOrderCount: chỉ đơn tài sản, không tính đơn huỷ', () {
    final orders = [
      {'own': true, 'link': 'https://www.facebook.com/111/posts/123456789'},
      {'customerKey': 'own', 'link': 'https://facebook.com/111/posts/123456789'},
      {'own': true, 'link': 'https://www.facebook.com/111/posts/123456789', 'status': 'cancelled'},
      {'customerKey': '111|Lan', 'link': 'https://www.facebook.com/111/posts/123456789'},
    ];
    expect(ownOrderCount('111_123456789', '', orders), 2);
    expect(ownOrderCount('111_987654321', '', orders), 0);
  });

  test('hasOwnOrder: có đơn, báo giá hẹn giờ chưa lên, hoặc máy này vừa tự lên đơn', () {
    const id = '111_123456789';
    expect(hasOwnOrder(id, const [], const [], const []), false);
    expect(hasOwnOrder(id, const [], const [], const [id]), true);
    expect(hasOwnOrder(id, [{'own': true, 'link': 'https://www.facebook.com/111/posts/123456789'}], const [], const []), true);
    final q = {'own': true, 'scheduleAt': 5, 'lines': [{'link': 'https://www.facebook.com/111/posts/123456789'}]};
    expect(hasOwnOrder(id, const [], [q], const []), true);
    expect(hasOwnOrder(id, const [], [{...q, 'scheduleAt': 0}], const []), false, reason: 'báo giá đã xong thì đơn nằm ở danh sách đơn');
  });

  test('filterPosts: Tất cả giữ nguyên, Chưa lên đơn bỏ bài đã có đơn, Ít tương tác xếp ít trước (cùng thì bài mới trước)', () {
    final l = [post('a', r: 1, daysAgo: 0), post('b', r: 50, daysAgo: 1), post('c', r: 3, daysAgo: 2), post('d', r: 3, daysAgo: 3)];
    int ordered(PagePost p) => p.id == 'a' ? 1 : 0;
    expect(filterPosts(l, 'all', ordered).map((p) => p.id).toList(), ['a', 'b', 'c', 'd']);
    expect(filterPosts(l, 'unordered', ordered).map((p) => p.id).toList(), ['b', 'c', 'd']);
    expect(filterPosts(l, 'low', ordered).map((p) => p.id).toList(), ['a', 'c', 'd', 'b']);
  });

  test('AutoOwn lưu cả công tắc Hỏi lên đơn bài mới', () async {
    SharedPreferences.setMockInitialValues({});
    await AutoOwnStore.save('111', const AutoOwn(ask: true, serviceId: '9', name: 'Like', qty: 200));
    final a = (await AutoOwnStore.load())['111']!;
    expect(a.ask, true);
    expect(a.on, false);
    expect(a.copy(on: true).ask, true);
  });

  group('Đồng ý trên thông báo bài mới', () {
    Map<String, dynamic> store = {};
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = {};
      client = MockClient((req) async {
        final b = jsonDecode(req.body) as Map;
        if (b['action'] == 'vault_set') applyParts(store, b['parts']);
        return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      Cloud.data = {};
      await Cloud.load('tok');
    });
    Future<List<SmmService>> svcs() async => [svc];

    test('asked dùng công tắc Hỏi lên đơn, không dùng Tự lên đơn; bài đã lên được ghi nhớ', () async {
      await AutoOwnStore.save('111', const AutoOwn(on: true, serviceId: '9', name: 'Like', qty: 200));
      expect(await autoOrderNewPost(page, '111_5', DateTime.now().add(const Duration(hours: 1)), services: svcs, asked: true), '');
      await AutoOwnStore.save('111', const AutoOwn(ask: true, serviceId: '9', name: 'Like', qty: 200));
      expect(await autoOrderNewPost(page, '111_5', null, services: svcs), '', reason: 'Tự lên đơn đang tắt');
      final r = await autoOrderNewPost(page, '111_5', DateTime.now().add(const Duration(hours: 1)), services: svcs, asked: true);
      expect(r, startsWith('🚀 Tự lên đơn'));
      expect((await SharedPreferences.getInstance()).getStringList(ownOrderedKey), ['111_5']);
    });
  });
}
