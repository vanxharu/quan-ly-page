// Gói VIP like: xếp loại từng bài theo gói, nội dung gửi Baostar, và cả vòng quét với trang Facebook giả.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart' show OrderProgressCard, orderStatusMsg;
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/vipposts.dart';
import 'package:shared_preferences/shared_preferences.dart';

int ms(int day, int h, [int m = 0]) => DateTime(2026, 12, day, h, m).millisecondsSinceEpoch;

Map vip({int? at, int qty = 100, String id = '19234413', String name = 'Facebook vip like | 5 bài / ngày | VN( 1 tháng )'}) => {
  'id': 'o$id',
  'providerOrderId': id,
  'serviceId': '6818',
  'status': 'shipping',
  'svcStatus': 'In progress',
  'displayName': 'Vip like (Tăng like theo tháng)',
  'serviceName': name,
  'link': 'https://www.facebook.com/61550495772603',
  'at': at ?? ms(30, 21, 25),
  'items': [
    {'qty': qty},
  ],
};

/// Trang giả: mỗi địa chỉ trả sẵn dữ liệu bài; không có = Facebook đòi đăng nhập.
class FakeReader extends FbReader {
  final Map<String, Map> pages;
  final opened = <String>[];
  FakeReader(this.pages);
  @override
  Future<Map?> read(String url) async {
    opened.add(url);
    return pages[url];
  }

  @override
  Future<void> wait(Duration d) async {}
  @override
  Widget view() => const Text('TRANG FACEBOOK');
  @override
  void close() {}
}

const uid = '61550495772603', home = 'https://www.facebook.com/profile.php?id=$uid', reels = '$home&sk=reels_tab';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('xếp loại bài: trước ngày mua, đủ, thiếu, mới đăng, quá 5 bài / ngày', () {
    final packs = [vip()], n = ms(31, 23);
    final posts = [
      VipPost('cu', '', ms(30, 8), likes: 3),
      VipPost('du', '', ms(30, 22), likes: 104),
      for (var i = 1; i <= 6; i++) VipPost('b$i', '', ms(31, i), likes: 0),
      VipPost('moi', '', ms(30, 23), likes: 0),
      VipPost('chuadoc', '', ms(30, 22, 30)),
    ];
    final s = {for (final e in vipStates(posts, packs, n).entries) e.key.id: e.value};
    expect(s['cu'], VipState.outside);
    expect(s['du'], VipState.enough);
    expect(s['b5'], VipState.short);
    expect(s['b6'], VipState.over);
    expect(s['chuadoc'], VipState.unread);
    expect(vipStates([posts[8]], packs, ms(31, 1)).values.single, VipState.fresh);
    expect(vipSummary(vipStates(posts, packs, n)), '9 bài: 1 đủ · 6 thiếu · 1 chưa đọc được · 1 quá giới hạn ngày');
  });

  test('gói tách cảm xúc: cộng các đơn cùng link; gói khác link và gói bình luận không tính', () {
    final a = vip(qty: 60, id: '1');
    final packs = vipPackages(a, [a, vip(qty: 40, id: '2'), vip(id: '3')..['link'] = 'https://www.facebook.com/9', vip(id: '4')..['displayName'] = 'Vip bình luận']);
    expect(vipNeed(packs, ms(31, 1)), 100);
    expect(vipNeed(packs, ms(1, 1)), 0);
    expect(isVipLike(vip()..['displayName'] = 'Vip comment'), isFalse);
  });

  test('tin báo khách: số bài đủ like, số like và link từng bài, hạn gói; bài trước ngày mua không kể', () {
    final o = vip(at: DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch);
    int ago(int h) => DateTime.now().subtract(Duration(hours: h)).millisecondsSinceEpoch;
    final posts = [VipPost('a', 'LA', ago(30), likes: 102), VipPost('b', 'LB', ago(10), likes: 40), VipPost('c', 'LC', ago(1), likes: 5), VipPost('d', 'LD', ago(90), likes: 1)];
    final t = orderStatusMsg(o, vipPosts: vipReport(posts, [o]));
    expect(t, allOf(contains('đang chạy'), contains('3 bài mới, 1 bài đã đủ like'), contains('✅ 102 like'), contains('40/100 like, shop đang xử lý'), contains('5/100 like, đang lên')));
    expect(t, allOf(contains(RegExp(r'Hạn gói: đến \d+/\d+ \(còn \d+ ngày\)')), contains('LA'), isNot(contains('LD')), isNot(contains('bảo hành'))));
    expect(t.indexOf('LC'), lessThan(t.indexOf('LA')));
    expect(vipReport([], [o]), '');
  });

  test('nội dung gửi Baostar có mã đơn, link từng bài và số like', () {
    final t = vipSupportText([vip()], [VipPost('1', 'https://www.facebook.com/a/posts/1', ms(30, 22, 10), likes: 12)]);
    expect(t, contains('#19234413 · máy chủ 6818'));
    expect(t, contains('1. https://www.facebook.com/a/posts/1 · 12/100 like · đăng 30/12 22:10'));
  });

  test('quét không đăng nhập: gộp bài mới nhất + reel, bài thấy lần trước thì mở riêng để đo', () async {
    final o = vip(at: DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch);
    int s(int hours) => DateTime.now().subtract(Duration(hours: hours)).millisecondsSinceEpoch ~/ 1000;
    final posts = [VipPost('4', 'L4', s(20) * 1000, likes: 9), VipPost('5', 'L5', s(21) * 1000, likes: 130)];
    final r = FakeReader({
      home: {
        '1': {'at': s(5), 'link': 'L1', 'text': 'bài đủ', 'likes': 102},
      },
      reels: {
        '1': {'at': s(5), 'link': 'L1', 'likes': 103},
        '2': {'at': s(9), 'link': '', 'text': 'thiếu', 'likes': 0},
        '3': {'at': s(200), 'link': 'L3', 'likes': 1},
      },
      'L4': {
        '4': {'at': s(20), 'likes': 12},
        '8': {'at': s(1), 'likes': 50}, // bài gợi ý của trang khác
      },
    });
    expect(await scanVipPosts(r, uid, [o], posts, (_) {}, () => false), 0);
    expect(r.opened, [home, reels, 'L4']);
    expect({for (final p in posts) p.id: p.likes}, {'4': 12, '5': 130, '1': 103, '2': 0, '3': 1});
    expect(posts.firstWhere((p) => p.id == '2').link, 'https://www.facebook.com/$uid/posts/2');
    final st = {for (final e in vipStates(posts, [o]).entries) e.key.id: e.value};
    expect(st, {'4': VipState.short, '5': VipState.enough, '1': VipState.enough, '2': VipState.short, '3': VipState.outside});
    // Mở riêng mà Facebook không cho xem: không dùng số cũ để kết luận thiếu.
    final old = [VipPost('4', 'L4', s(20) * 1000, likes: 9)];
    await scanVipPosts(FakeReader({home: {}}), uid, [o], old, (_) {}, () => false);
    expect(vipStates(old, [o]).values.single, VipState.unread);
  });

  test('tự quét 22:00: chỉ gói đang chạy tới lượt, mỗi trang một lần, báo bài thiếu chưa gửi, không quét lại trong cùng lượt', () async {
    expect(lastTen(DateTime(2027, 1, 1, 9)), DateTime(2026, 12, 31, 22));
    expect(lastTen(DateTime(2026, 12, 31, 22)), DateTime(2026, 12, 31, 22));
    final n = DateTime(2026, 12, 31, 22, 1);
    final o = vip();
    expect(vipDue([o, vip(at: ms(31, 22, 1)), vip()..['status'] = 'cancelled', vip(at: DateTime(2026, 10, 1).millisecondsSinceEpoch)], {}, n), [o]);
    expect(vipDue([o], {o['id']: ms(31, 22)}, n), isEmpty);
    expect(vipDue([o], {o['id']: ms(30, 22, 5)}, n), [o]);

    final old = DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch;
    final a = vip(at: old, qty: 60, id: '1'), b = vip(at: old, qty: 40, id: '2');
    Cloud.data = {
      'orders': {'at': 1, 'value': {'items': [a, b]}},
    };
    addTearDown(() => Cloud.data = {});
    final r = FakeReader({
      home: {
        '1': {'at': DateTime.now().subtract(const Duration(hours: 10)).millisecondsSinceEpoch ~/ 1000, 'link': 'L1', 'likes': 60},
      },
      reels: {},
    });
    final told = <String>[];
    Future<void> tell(Map o, int short) async => told.add('${o['id']}:$short');
    await vipNight(reader: r, alert: tell);
    expect(r.opened, [home, reels]);
    expect(told, ['o1:1']);
    expect((await savedVipPosts(b)).single.likes, 60);
    await vipNight(reader: r, alert: tell);
    expect(told.length, 1);
    expect(r.opened.length, 2);
  });

  test('mở hội thoại thì quét, vừa quét xong thì thôi, bấm tải lại thì quét nữa', () async {
    final o = vip(at: DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch);
    final r = FakeReader({
      home: {
        '1': {'at': DateTime.now().subtract(const Duration(hours: 10)).millisecondsSinceEpoch ~/ 1000, 'link': 'L1', 'likes': 100},
      },
      reels: {},
    });
    await refreshVip([o], () => false, reader: r);
    await refreshVip([o], () => false, reader: r);
    expect(r.opened, [home, reels]);
    await refreshVip([o], () => false, force: true, reader: r);
    expect(r.opened.length, 4);
    await refreshVip([o], () => true, force: true, reader: r);
    expect(r.opened.length, 4, reason: 'đã rời hội thoại');
    expect((await savedVipPosts(o)).single.likes, 100);
    expect(vipScanning.value, isEmpty);
  });

  testWidgets('màn thống kê: chọn sẵn bài thiếu; Facebook chặn thì báo, không đòi đăng nhập', (t) async {
    final o = vip(at: DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch);
    final r = FakeReader({
      home: {
        '1': {'at': DateTime.now().subtract(const Duration(hours: 10)).millisecondsSinceEpoch ~/ 1000, 'link': 'https://www.facebook.com/a/posts/1', 'text': 'Bài chưa lên', 'likes': 4},
      },
    });
    await t.pumpWidget(MaterialApp(home: VipPostsScreen(o, reader: r)));
    await t.pumpAndSettle();
    expect(find.text('1 bài: 0 đủ · 1 thiếu'), findsOneWidget);
    expect(find.textContaining('4/100 like · Thiếu'), findsOneWidget);
    expect(find.text('Gửi Baostar bảo hành 1 bài'), findsOneWidget);
    expect(find.text('Lên gói lẻ bù 1 bài cho khách'), findsOneWidget);
    // Kết quả vừa đo hiện trên thẻ đơn trong khung chat.
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 340, child: OrderProgressCard(o)))));
    await t.pumpAndSettle();
    expect(find.text('1 thiếu · 0/1 đủ'), findsOneWidget);
    expect(t.takeException(), isNull);

    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(MaterialApp(home: VipPostsScreen(o, key: UniqueKey(), reader: FakeReader({}))));
    await t.pumpAndSettle();
    expect(find.textContaining('không cho xem trang này khi chưa đăng nhập'), findsOneWidget);
    expect(find.text('Chọn bài thiếu để gửi Baostar'), findsOneWidget);
  });
}
