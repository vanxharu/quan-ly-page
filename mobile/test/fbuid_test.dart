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

  testWidgets('UidLine: hiện UID khi chọn link; không lấy được thì chạm để dán, lần tạo đơn dùng UID đó', (t) async {
    uidCache.clear();
    var hits = 0;
    client = MockClient((r) async {
      hits++;
      return http.Response(r.url.path.contains('lan.nguyen') ? nickHtml : 'login', 200);
    });
    Future<void> show(String l) => t.pumpWidget(MaterialApp(home: Scaffold(body: UidLine(l))));
    await show('https://www.facebook.com/lan'); // đang gõ dở
    await t.pump(const Duration(milliseconds: 200));
    await show(nick);
    expect(find.text('Đang lấy UID…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    expect(find.text('UID: 100012345678901'), findsOneWidget);
    expect(hits, 1);
    const kin = 'https://www.facebook.com/kin';
    await show(kin);
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Chưa lấy được UID'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '777777');
    await t.tap(find.text('Dùng UID'));
    await t.pumpAndSettle();
    expect(find.text('UID: 777777'), findsOneWidget);
    expect(await fetchUid(kin), '777777');
  });

  group('tạo đơn', () {
    late Map<String, dynamic> store;
    late List<Map> adds;
    late String page;
    var pages = 0, misses = 0;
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
      code = 'DVUID${n++}'; // mã riêng từng bài: app nhớ dòng đã tạo đơn theo mã
      adds = [];
      pages = misses = 0;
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
        if (r.url.host.endsWith('facebook.com')) return http.Response(pages++ < misses ? 'login' : page, 200);
        final b = jsonDecode(r.body) as Map;
        if (r.url.host == 'smm.baostar.net') {
          adds.add(b);
          return reject(b)
              ? http.Response(jsonEncode({'success': false, 'message': why}), 200, headers: head)
              : http.Response(jsonEncode({'order': 9000 + adds.length}), 200);
        }
        if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
        return http.Response(jsonEncode({'data': store}), 200, headers: head);
      });
      client = mock;
      Cloud.data = {};
      await http.runWithClient(() => Cloud.load('tok'), () => mock);
    });
    Map line() => ((store['quotes']['value']['items'] as List).single as Map)['lines'][0] as Map;

    test('máy chủ thường: link trang cá nhân gửi UID luôn; UID sai dạng → gửi lại link; đang có đơn → không gửi lại', () async {
      await http.runWithClient(() async {
        expect(await placeQuote(quote()), ['9001']);
        expect(adds.single['link'], '100012345678901');
        expect(store['svc']['value']['uidServers'], isNull);
        for (final (msg, n) in const [('Link không hợp lệ', 2), ('Link này đang có đơn chạy', 1)]) {
          adds.clear();
          code = 'DV${msg.length}';
          why = msg;
          reject = (b) => RegExp(r'^\d+$').hasMatch('${b['link']}');
          store['quotes']['value'] = {'items': [quote()], 'gone': {}};
          Cloud.data = {};
          await placeQuote(quote()).then<Object?>((_) => null, onError: (Object e) => e);
          expect(adds, hasLength(n), reason: msg);
        }
      }, () => mock);
    });

    testWidgets('mọi link Facebook đổi sang UID; máy chủ không bắt buộc mà không lấy được thì không hỏi, gửi link', (t) async {
      Cloud.data = {};
      client = MockClient((r) async => http.Response(r.url.path.contains('pfbid1') ? '"post_id":"5555555"' : 'login', 200));
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      Map l(String id, String link) => {'id': id, 'serviceId': '7', 'serviceName': 'Like', 'link': link};
      final f = askUids(ctx, [
        l('bai', 'https://www.facebook.com/a/posts/pfbid1'),
        l('nhom', 'https://www.facebook.com/groups/123456789'),
        l('kin', 'https://www.facebook.com/share/p/zz/'),
        l('tiktok', 'https://www.tiktok.com/@a/video/7312345678901234567'),
      ]);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(await f, {'bai': '5555555', 'nhom': '123456789'});
    });

    test('lần đầu không đọc được trang → gửi link; Baostar đòi UID → lấy lại UID, gửi lại 1 lần, nhớ máy chủ, đơn vẫn giữ link', () async {
      await http.runWithClient(() async {
        misses = 1;
        const share = 'https://www.facebook.com/share/1AbC/';
        ((store['quotes']['value']['items'] as List).single as Map)['lines'][0]['link'] = share;
        expect(await placeQuote(quote()), ['9002']);
      }, () => mock);
      expect([for (final a in adds) a['link']], ['https://www.facebook.com/share/1AbC/', '100012345678901']);
      expect(store['svc']['value']['uidServers'], {'7': true});
      expect(store['svc']['value']['apiKey'], 'k');
      expect((store['orders']['value']['items'] as List).single['link'], 'https://www.facebook.com/share/1AbC/');
    });

    test('không lấy được UID → không gửi mò, báo lỗi; nhập tay thì tạo được', () async {
      page = 'Đăng nhập Facebook';
      await http.runWithClient(() async {
        final err = await placeQuote(quote()).then<Object?>((_) => null, onError: (Object e) => e);
        expect('$err', contains('cần UID'));
        expect(adds, hasLength(1));
        expect(line()['uncertain'], isNull);
        expect(await placeQuote(quote(), uids: {'a': '100012345678901'}), ['9002']);
      }, () => mock);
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

    testWidgets('askUids: không tự lấy được thì hỏi, dán UID', (t) async {
      Cloud.data = {
        'svc': {
          'value': {
            'uidServers': {'7': true},
          },
        },
      };
      client = MockClient((_) async => http.Response('login', 200));
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      final f = askUids(ctx, linesOf(quote()));
      await t.pumpAndSettle();
      expect(find.text('Dán UID của link'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'abc');
      await t.tap(find.text('Dùng UID'));
      await t.pumpAndSettle();
      expect(find.textContaining('UID là dãy số'), findsOneWidget);
      await t.enterText(find.byType(TextField), '100012345678901');
      await t.tap(find.text('Dùng UID'));
      await t.pumpAndSettle();
      expect(await f, {'a': '100012345678901'});
    });
  });
}
