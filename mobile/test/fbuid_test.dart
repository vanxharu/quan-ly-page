import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/fbuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

const nick = 'https://www.facebook.com/lan.nguyen';
const nickHtml = '<meta property="og:url" content="https://www.facebook.com/lan.nguyen" />{"USER_ID":"0"}'
    '{"userID":"100099999999999"}{"userVanity":"lan.nguyen","userID":"100012345678901"}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('linkUid: UID có sẵn trong link; link bài không lấy nhầm người đăng', () {
    for (final (l, id) in const [
      ('100012345678901', '100012345678901'),
      ('https://www.facebook.com/profile.php?id=100012345678901&mibextid=x', '100012345678901'),
      ('https://www.facebook.com/people/Lan-Nguyen/100012345678901/', '100012345678901'),
      ('m.facebook.com/groups/123456789', '123456789'),
      ('https://www.facebook.com/shop.a/posts/chao-ca-nha/987654321', '987654321'),
      ('https://www.facebook.com/11111111/posts/22222222', '22222222'),
      ('https://www.facebook.com/permalink.php?story_fbid=123456789&id=100012345678901', '123456789'),
      ('https://www.facebook.com/permalink.php?story_fbid=pfbid02abc&id=100012345678901', ''),
      ('https://www.facebook.com/lan.nguyen', ''),
      ('https://www.facebook.com/share/1234567/', ''),
      ('https://www.facebook.com/11111111/posts/22222222?comment_id=33333333', ''),
      ('https://www.tiktok.com/@a/video/7312345678901234567', ''),
    ]) {
      expect(linkUid(l), id, reason: l);
    }
  });

  test('uidFromHtml: chỉ nhận UID gắn đúng trang', () {
    expect(uidFromHtml(nickHtml, nick), '100012345678901');
    expect(uidFromHtml(nickHtml, 'https://www.facebook.com/share/1AbC/'), '100012345678901'); // link chia sẻ → og:url
    expect(uidFromHtml('<meta property="al:android:url" content="fb://profile/100012345678901" />', nick), '100012345678901');
    expect(uidFromHtml('{"userID":"100099999999999"}', nick), ''); // không chắc của ai
    expect(uidFromHtml('<meta property="og:url" content="https://www.facebook.com/a/posts/pfbid0x"><meta content="fb://profile/100012345678901"/>', nick), '');
    expect(uidFromHtml('<meta property="og:url" content="https://www.facebook.com/a/posts/pfbid0x">"post_id":"5555555"', nick), '5555555');
  });

  testWidgets('fetchUid: hỏi trùng thì tải một lần; trang thường chậm / không có UID thì lấy ở bản điện thoại', (t) async {
    uidCache.clear();
    final hosts = <String>[];
    client = MockClient((r) async {
      hosts.add(r.url.host);
      if (r.url.host == 'www.facebook.com') await Future<void>.delayed(const Duration(seconds: 8));
      return http.Response(r.url.host == 'm.facebook.com' ? nickHtml : 'login', 200);
    });
    var got = <String>[];
    Future.wait([fetchUid(nick), fetchUid(nick)]).then((v) => got = v);
    await t.pump(const Duration(milliseconds: 2100));
    await t.pump();
    expect(got, ['100012345678901', '100012345678901']);
    expect(hosts, ['www.facebook.com', 'm.facebook.com']);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('UidLine: tự lấy UID khi chọn link, đang gõ dở thì chưa hỏi', (t) async {
    uidCache.clear();
    var hits = 0;
    client = MockClient((r) async {
      hits++;
      return http.Response(r.url.path.contains('lan.nguyen') ? nickHtml : 'login', 200);
    });
    Future<void> show(String l) => t.pumpWidget(MaterialApp(home: Scaffold(body: UidLine(l))));
    await show('https://www.facebook.com/lan');
    await t.pump(const Duration(milliseconds: 200));
    await show(nick);
    expect(find.text('Đang lấy UID…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    expect(find.text('UID: 100012345678901 ↗'), findsOneWidget);
    expect(hits, 1); // bản đầu có UID thì không hỏi thêm
  });

  testWidgets('UidLine: app không lấy được UID thì tự điền, số đã điền được dùng để tạo đơn', (t) async {
    uidCache.clear();
    uidPicked.clear();
    client = MockClient((r) async => http.Response('login', 200));
    const l = 'https://www.facebook.com/khong.lay.duoc';
    var picked = 0;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: UidLine(l, onPicked: () => picked++))));
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    expect(find.text('Chưa lấy được UID của link này'), findsOneWidget);
    expect(sureUid(l), '');
    await t.tap(find.text('Tự điền UID'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '61597732722103');
    await t.pump();
    await t.tap(find.text('Dùng UID này'));
    await t.pumpAndSettle();
    expect((picked, sureUid(l)), (1, '61597732722103'));
    expect(find.text('UID: 61597732722103 ↗'), findsOneWidget);
    expect(find.text('Sửa'), findsOneWidget);
  });

  test('tin báo giá / đơn đang chạy có UID bấm được; UID chỉ để hiện không thành UID gửi Baostar', () async {
    uidCache.clear();
    Cloud.data = {};
    client = MockClient((r) async => http.Response(r.url.path.contains('lan') ? nickHtml : 'login', 200));
    Map l(String id, String link) => {'id': id, 'displayName': 'Follow', 'qty': 100, 'sell': 1000, 'link': link};
    final q = {'payCode': 'DVX', 'sell': 3000, 'qty': 100, 'paidAmount': 0, 'lines': [l('a', nick), l('b', nick), l('c', 'https://www.facebook.com/kin')]};
    const row = '🆔 UID: 100012345678901\n👉 Mở: https://www.facebook.com/100012345678901';
    expect(quoteText(q), isNot(contains('UID')));
    final done = await orderDoneMsg(q, ['1', '2', '3']);
    expect('🆔'.allMatches(done), hasLength(1));
    expect(done, contains('\n$row\n'));
    expect(quoteText(q), contains('\n$row\n💰'));
    expect(linesOf(q).first['uid'], isNull);
    expect(orderStatusMsg({...l('a', 'https://www.facebook.com/profile.php?id=100012345678901'), 'status': 'shipping'}), endsWith('\n$row'));
  });

  group('tạo đơn', () {
    late Map<String, dynamic> store;
    late List<Map> adds;
    late String page;
    late bool Function(Map b) reject;
    late http.Client mock;
    var why = 'Vui lòng nhập UID', code = '', n = 0;
    Map quote() => {
      'id': 'q1', 'payCode': code, 'state': 'quote', 'at': now(), 'sell': 1000, 'pageKey': '', //
      'lines': [
        {'id': 'a', 'serviceId': '7', 'serviceName': 'Follow', 'link': nick, 'qty': 100, 'sell': 1000},
      ],
    };
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
      uidCache.clear();
      uidPicked.clear();
      code = 'DVUID${n++}'; // mã riêng từng bài: app nhớ dòng đã tạo đơn theo mã
      adds = [];
      why = 'Vui lòng nhập UID';
      page = nickHtml;
      reject = (b) => !RegExp(r'^\d+$').hasMatch('${b['link']}');
      store = {
        'svc': {'at': 1, 'value': <String, dynamic>{'apiKey': 'k'}},
        'quotes': {'at': 1, 'value': {'items': [quote()], 'gone': {}}},
        'orders': {'at': 1, 'value': {'items': [], 'gone': {}}},
      };
      store = jsonDecode(jsonEncode(store)) as Map<String, dynamic>;
      mock = MockClient((r) async {
        const head = {'content-type': 'application/json; charset=utf-8'};
        if (r.url.host.endsWith('facebook.com')) return http.Response(page, 200);
        final b = jsonDecode(r.body) as Map;
        if (r.url.host == 'smm.baostar.net') {
          adds.add(b);
          return reject(b)
              ? http.Response(jsonEncode({'success': false, 'message': why}), 200, headers: head)
              : http.Response(jsonEncode({'order': 9000 + adds.length}), 200);
        }
        if (b['action'] == 'vault_set') applyParts(store, b['parts']);
        return http.Response(jsonEncode({'data': store}), 200, headers: head);
      });
      client = mock;
      Cloud.data = {};
      Cloud.uidWait = {};
      SharedPreferences.setMockInitialValues({});
      await http.runWithClient(() => Cloud.load('tok'), () => mock);
    });
    Map line() => ((store['quotes']['value']['items'] as List).single as Map)['lines'][0] as Map;

    test('máy chủ thường gửi link, kể cả dòng đã lưu UID; máy chủ cần UID không gửi khi chưa có UID', () async {
      reject = (_) => false;
      final q = quote();
      (q['lines'][0] as Map)['uid'] = '777777';
      await http.runWithClient(() async {
        store['quotes']['value']['items'] = [q];
        expect(await placeQuote(q), ['9001']);
        expect(adds.single['link'], nick);
        code = 'DVMUST';
        store['quotes']['value'] = {'items': [quote()], 'gone': {}};
        store['svc']['value']['uidServers'] = {'7': true};
        Cloud.data = {};
        final err = await placeQuote(quote()).then<Object?>((_) => null, onError: (Object e) => e);
        expect('$err', contains('cần UID'));
        expect(adds, hasLength(1));
      }, () => mock);
    });

    test('Baostar đòi UID → không tự gửi UID, báo lỗi, nhớ máy chủ; nhập UID thì tạo được, đơn vẫn giữ link', () async {
      await http.runWithClient(() async {
        final err = await placeQuote(quote()).then<Object?>((_) => null, onError: (Object e) => e);
        expect('$err', contains('UID'));
        expect(adds.single['link'], nick);
        expect(store['svc']['value'], {'apiKey': 'k', 'uidServers': {'7': true}});
        expect(line()['uncertain'], isNull);
        expect(uidLines([line()]), hasLength(1));
        expect(await placeQuote(quote(), uids: {'a': '100012345678901'}), ['9002']);
      }, () => mock);
      expect(adds.last['link'], '100012345678901');
      expect((store['orders']['value']['items'] as List).single['link'], nick);
    });

    test('lỗi khác (không nhắc UID) → giữ nguyên, không gửi lại', () async {
      await http.runWithClient(() async {
        mock = client = MockClient((r) async {
          final b = jsonDecode(r.body) as Map;
          if (r.url.host == 'smm.baostar.net') {
            adds.add(b);
            return http.Response(jsonEncode({'error': 'Not enough funds'}), 200);
          }
          return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        });
        await placeQuote(quote()).then<Object?>((_) => null, onError: (Object e) => e);
      }, () => mock);
      expect(adds, hasLength(1));
    });

    test('sureUid: chỉ số của trang cá nhân / Page trong link, không lấy mã bài', () {
      expect(sureUid('https://www.facebook.com/profile.php?id=61597732722103'), '61597732722103');
      expect(sureUid('https://www.facebook.com/11111111/posts/22222222'), '');
      expect(sureUid(nick), '');
    });

    test('máy chủ bot khoá: vẫn đánh dấu cần UID, mở lại thì gửi lên', () async {
      var locked = true;
      final base = mock;
      mock = client = MockClient((r) async => locked && r.url.host != 'smm.baostar.net' && !r.url.host.endsWith('facebook.com')
          ? http.Response('{"message":"exceed_egress_quota"}', 402)
          : http.Response.fromStream(await base.send(http.Request(r.method, r.url)..headers.addAll(r.headers)..bodyBytes = r.bodyBytes)));
      await http.runWithClient(() async {
        await setNeedsUid(['7'], true);
        expect(needsUid('7', ''), isTrue);
        expect(store['svc']['value']['uidServers'], isNull);
        Cloud.uidWait = {}; // mở lại app: đọc từ bộ nhớ máy
        await Cloud.load('tok').catchError((_) {});
        expect(needsUid('7', ''), isTrue);
        locked = false;
        await Cloud.load('tok');
        for (var i = 0; i < 50 && Cloud.uidWait.isNotEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(store['svc']['value']['uidServers'], {'7': true});
        expect(store['svc']['value']['apiKey'], 'k');
        expect(Cloud.uidWait, isEmpty);
        expect(needsUid('7', ''), isTrue);
      }, () => mock);
      Cloud.uidWait = {};
    });

    testWidgets('hộp UID: Lấy UID điền số, chưa có số thì không Mở thử / Dùng được; không lấy được thì dán tay', (t) async {
      Cloud.data = {
        'svc': {
          'value': {
            'uidServers': {'7': true},
          },
        },
      };
      client = MockClient((r) async => http.Response(r.url.path.contains('lan') ? nickHtml : 'login', 200));
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      Map l(String id, String link, [Map more = const {}]) => {'id': id, 'serviceId': '7', 'serviceName': 'F', 'link': link, ...more};
      final f = askUids(ctx, [
        l('a', nick),
        l('kin', 'https://www.facebook.com/kin'),
        l('so', 'https://www.facebook.com/123456789'),
        l('co', nick, {'uid': '777777'}),
        l('xong', nick, {'providerOrderId': '1'}),
      ]);
      await t.pumpAndSettle();
      bool on(String s) => t.widget<ButtonStyleButton>(find.ancestor(of: find.text(s), matching: find.bySubtype<ButtonStyleButton>())).onPressed != null;
      expect(find.text('100012345678901'), findsOneWidget);
      expect((on('Mở thử'), on('Dùng UID này')), (true, true));
      await t.tap(find.text('Dùng UID này'));
      await t.pumpAndSettle();
      expect((on('Mở thử'), on('Dùng UID này')), (false, false));
      expect(find.textContaining('Chưa tự lấy được'), findsOneWidget);
      await t.enterText(find.byType(TextField), '555555');
      await t.pump();
      await t.tap(find.text('Dùng UID này'));
      await t.pumpAndSettle();
      expect(await f, {'a': '100012345678901', 'kin': '555555'});
    });

    testWidgets('bảng tạo đơn: Baostar báo cần UID → nút Lấy UID ngay tại lỗi → tạo lại thành công', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      await http.runWithClient(() async {
        List<String>? ids;
        placeWithProgress(ctx, quote()).then((v) => ids = v);
        Future<void> settle() async {
          for (var i = 0; i < 40; i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
            await t.pump(const Duration(milliseconds: 100));
          }
        }

        await settle();
        expect(adds.single['link'], nick);
        await t.tap(find.text('Lấy UID rồi tạo lại'));
        await settle();
        await t.tap(find.text('Dùng UID này'));
        await settle();
        expect(ids, ['9002']);
        expect(adds.last['link'], '100012345678901');
      }, () => mock);
    });

  });
}
