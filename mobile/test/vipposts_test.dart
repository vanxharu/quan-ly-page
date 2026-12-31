// Gói VIP like: xếp loại từng bài theo gói, nội dung gửi Baostar, và cả vòng quét với trang Facebook giả.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';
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

/// Trang giả: dòng thời gian trả [feed], mỗi link trả số like + giờ đăng.
class FakeReader extends FbReader {
  final List<Map> feed;
  final Map<String, Map> one;
  final bool login;
  String at = '';
  final opened = <String>[];
  FakeReader(this.feed, this.one, {this.login = false});
  @override
  Future<void> open(String url) async => opened.add(at = url);
  @override
  Future<void> wait(Duration d) async {}
  @override
  Widget view() => const Text('TRANG FACEBOOK');
  @override
  void close() {}
  @override
  Future<dynamic> js(String e) async => switch (e) {
    pageStateJs => {'url': at, 'login': login, 'posts': feed.length, 'like': one.containsKey(at), 'gone': false},
    postsJs => feed,
    onePostJs => one[at],
    _ => 0,
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('số và giờ kiểu Facebook', () {
    expect([fbNum('1.234'), fbNum('1,2K'), fbNum('3 N'), fbNum('2,5 Tr'), fbNum('46'), fbNum('12 người'), fbNum('')], [1234, 1200, 3000, 2500000, 46, 12, null]);
    final n = DateTime(2026, 12, 31, 14, 35);
    DateTime t(String s) => DateTime.fromMillisecondsSinceEpoch(fbTime(s, n));
    expect(t('3 giờ'), DateTime(2026, 12, 31, 11, 35));
    expect(t('2 ngày'), DateTime(2026, 12, 29, 14, 35));
    expect(t('Hôm qua lúc 21:25'), DateTime(2026, 12, 30, 21, 25));
    expect(t('29 Tháng 12 lúc 8:05'), DateTime(2026, 12, 29, 8, 5));
    expect(DateTime.fromMillisecondsSinceEpoch(fbTime('30 tháng 12', DateTime(2027, 1, 5))).year, 2026);
    expect(fbTime('t o S r e p s d o n 3 giờ', n), 0);
  });

  test('xếp loại bài: trước ngày mua, đủ, thiếu, mới đăng, quá 5 bài / ngày', () {
    final packs = [vip()], n = ms(31, 23);
    final posts = [
      VipPost('cu', likes: 3, at: ms(30, 8)),
      VipPost('du', likes: 104, at: ms(30, 22)),
      for (var i = 1; i <= 6; i++) VipPost('b$i', likes: 0, at: ms(31, i)),
      VipPost('moi', likes: 0, at: ms(30, 23)),
      VipPost('khongro', likes: 5),
      VipPost('chuadoc', at: ms(30, 22, 30)),
    ];
    final s = {for (final e in vipStates(posts, packs, n).entries) e.key.link: e.value};
    expect(s['cu'], VipState.outside);
    expect(s['du'], VipState.enough);
    expect(s['b5'], VipState.short);
    expect(s['b6'], VipState.over);
    expect(s['khongro'], VipState.noTime);
    expect(s['chuadoc'], VipState.unread);
    expect(vipStates([posts[8]], packs, ms(31, 1)).values.single, VipState.fresh);
    expect(vipSummary(vipStates(posts, packs, n)), '10 bài: 1 đủ · 6 thiếu · 2 chưa rõ · 1 quá giới hạn ngày');
  });

  test('gói tách cảm xúc: cộng các đơn cùng link; gói khác link và gói bình luận không tính', () {
    final a = vip(qty: 60, id: '1');
    final packs = vipPackages(a, [a, vip(qty: 40, id: '2'), vip(id: '3')..['link'] = 'https://www.facebook.com/9', vip(id: '4')..['displayName'] = 'Vip bình luận']);
    expect(vipNeed(packs, ms(31, 1)), 100);
    expect(vipNeed(packs, ms(1, 1)), 0);
    expect(isVipLike(vip()..['displayName'] = 'Vip comment'), isFalse);
  });

  test('nội dung gửi Baostar có mã đơn, link từng bài và số like', () {
    final t = vipSupportText([vip()], [VipPost('https://www.facebook.com/a/posts/1', likes: 12, at: ms(30, 22, 10))]);
    expect(t, contains('#19234413 · máy chủ 6818'));
    expect(t, contains('1. https://www.facebook.com/a/posts/1 · 12/100 like · đăng 30/12 22:10'));
  });

  test('quét: mở đo bài chưa đủ, bài đã đủ trên dòng thời gian thì khỏi, gặp bài cũ thì dừng', () async {
    final day = DateTime.now().subtract(const Duration(days: 3)), o = vip(at: day.millisecondsSinceEpoch);
    int s(Duration ago) => DateTime.now().subtract(ago).millisecondsSinceEpoch ~/ 1000;
    final r = FakeReader(
      [
        {'link': 'L/du', 'time': '5 giờ', 'text': 'bài đủ', 'likes': '120'},
        {'link': 'L/thieu', 'time': '', 'text': 'bài thiếu', 'likes': '7'},
        {'link': 'L/cu1', 'time': '', 'text': '', 'likes': ''},
        {'link': 'L/cu2', 'time': '', 'text': '', 'likes': ''},
        {'link': 'L/cu3', 'time': '', 'text': '', 'likes': ''},
      ],
      {
        'L/thieu': {'likes': '0', 'at': s(const Duration(hours: 9))},
        for (final k in ['L/cu1', 'L/cu2', 'L/cu3']) k: {'likes': '3', 'at': s(const Duration(days: 9))},
      },
    );
    final posts = <VipPost>[];
    expect(await scanVipPosts(r, '${o['link']}', [o], posts, (_) {}, () => false), 0);
    expect(r.opened, [o['link'], 'L/thieu', 'L/cu1', 'L/cu2']);
    final st = vipStates(posts, [o]);
    expect([for (final p in posts.take(3)) st[p]], [VipState.enough, VipState.short, VipState.outside]);
    expect(scanVipPosts(FakeReader(const [], const {}, login: true), 'x', [o], [], (_) {}, () => false), throwsA(isA<FbLoginNeeded>()));
  });

  testWidgets('màn thống kê: chọn sẵn bài thiếu; cần đăng nhập thì hiện trang Facebook', (t) async {
    final o = vip(at: DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch);
    final r = FakeReader(
      [
        {'link': 'https://www.facebook.com/a/posts/1', 'time': '', 'text': 'Bài chưa lên', 'likes': ''},
      ],
      {
        'https://www.facebook.com/a/posts/1': {'likes': '4', 'at': DateTime.now().subtract(const Duration(hours: 10)).millisecondsSinceEpoch ~/ 1000},
      },
    );
    await t.pumpWidget(MaterialApp(home: VipPostsScreen(o, reader: r)));
    await t.pumpAndSettle();
    expect(find.text('1 bài: 0 đủ · 1 thiếu'), findsOneWidget);
    expect(find.textContaining('4/100 like · Thiếu'), findsOneWidget);
    expect(find.text('Gửi Baostar bảo hành 1 bài'), findsOneWidget);
    expect((await savedVipPosts(o)).single.likes, 4);

    await t.pumpWidget(MaterialApp(home: VipPostsScreen(o, key: UniqueKey(), reader: FakeReader(const [], const {}, login: true))));
    await t.pumpAndSettle();
    expect(find.text('Đã đăng nhập, quét tiếp'), findsOneWidget);
    expect(find.text('Xem kết quả'), findsOneWidget);
  });
}
