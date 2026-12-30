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
    
    const prof = 'https://www.facebook.com/profile.php?id=61597732722103', convErr = 'Không thể chuyển đổi sang id. Vui lòng nhập thủ công';
    Future<BuildContext> host(WidgetTester t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      return ctx;
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 40; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    // Một bài cho cả hai: hàng chờ lưu đơn (static) không dùng chung được giữa các testWidgets.
    testWidgets('"Không thể chuyển đổi sang id": một nút Dùng UID có sẵn trong link, lên lại vẫn mã cũ, nhớ máy chủ', (t) async {
      why = convErr;
      final ctx = await host(t);
      await http.runWithClient(() async {
        final q = quote();
        (q['lines'][0] as Map)['link'] = prof;
        store['quotes']['value']['items'] = [jsonDecode(jsonEncode(q))];
        List<String>? ids;
        placeWithProgress(ctx, q).then((v) => ids = v);
        await settle(t);
        expect(adds.single['link'], prof);
        await t.tap(find.text('Dùng UID 61597732722103 rồi lên lại'));
        await settle(t);
        expect(ids, ['9002']);
        expect(adds.last['link'], '61597732722103');
        expect(store['svc']['value']['uidServers'], {'7': true});
        final o = (store['orders']['value']['items'] as List).single as Map;
        expect((o['payCode'], o['link']), (code, prof));
      }, () => mock);

      // Sửa link + máy chủ ngay tại đơn lỗi: giữ mã, tiền khách; đã có đơn thì không sửa để lên lại.
      code = '${code}B';
      store['quotes']['value'] = {'items': [jsonDecode(jsonEncode(quote()))], 'gone': {}};
      store['orders']['value'] = {'items': [], 'gone': {}};
      Cloud.data = {};
      adds.clear();

      why = 'Máy chủ đang bảo trì';
      reject = (b) => b['action'] == 'add' && '${b['service']}' == '7';
      final base = mock;
      mock = client = MockClient((r) async {
        if (r.url.host == 'smm.baostar.net' && (jsonDecode(r.body) as Map)['action'] == 'services') {
          Map s(int id, String cat, num rate) => {'service': id, 'name': 'Follow MC$id', 'category': cat, 'rate': rate, 'min': 10, 'max': 5000};
          return http.Response(jsonEncode([s(7, 'Follow', 5000), s(8, 'Follow', 9000), s(9, 'Follow', 6000), s(10, 'Like', 5000)]), 200);
        }
        return base.send(http.Request(r.method, r.url)..headers.addAll(r.headers)..bodyBytes = r.bodyBytes).then(http.Response.fromStream);
      });
      t.view.physicalSize = const Size(1200, 3000);
      addTearDown(t.view.reset);
      await http.runWithClient(() async {
        final q = quote();
        List<String>? ids;
        placeWithProgress(ctx, q).then((v) => ids = v);
        await settle(t);
        await t.tap(find.text('Sửa link, UID, máy chủ rồi lên lại'));
        await settle(t);
        expect(find.text('Follow MC10'), findsNothing);
        expect(t.getTopLeft(find.text('Follow MC9')).dy, lessThan(t.getTopLeft(find.text('Follow MC8')).dy)); // giá gần nhất trước
        await t.tap(find.text('Follow MC9'));
        await t.enterText(find.byType(TextField).first, 'https://www.facebook.com/lan.moi');
        await t.pump();
        await t.tap(find.text('Lưu và lên lại'));
        await settle(t);
        expect(ids, hasLength(1));
        expect((adds.last['link'], '${adds.last['service']}'), ('https://www.facebook.com/lan.moi', '9'));
        final o = (store['orders']['value']['items'] as List).single as Map;
        expect((o['payCode'], o['quoteLineId'], o['serviceId']), (code, 'a', '9'));
        expect((o['items'] as List).single['price'], 10); // tiền khách giữ nguyên
        expect((o['items'] as List).single['cost'], 6);
        expect(orderDoneText(q, ids!), allOf(contains('lan.moi'), contains(code)));
        // Đã có đơn: không sửa để lên lại lần nữa, dù báo giá còn sót.
        store['quotes']['value'] = {'items': [quote()], 'gone': {}};
        Cloud.data = {};
        Object? err;
        saveLineEdit(quote(), 'a', link: nick, qty: 100).catchError((Object e) => err = e);
        await settle(t);
        expect('$err', contains('đã có đơn'));
      }, () => mock);
    });

  });
}
