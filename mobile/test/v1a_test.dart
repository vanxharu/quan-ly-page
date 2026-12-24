// Vòng 1 đội A: tiền và đơn (chưa rõ Baostar nhận chưa, bấm 2 lần, ghi bản cũ đè bản mới, đơn giữ trên máy).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bank.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/main.dart' show session;
import 'package:quanlypage/orderdetail.dart';
import 'package:quanlypage/warranty.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> store = {};
  var locked = false, adds = 0, refills = 0;
  final ids = <String, String>{}; // token → uid Facebook; không có = Facebook lỗi
  Object? addReply; // null = trả mã đơn
  Completer<void>? holdServices, holdAdd;
  final sets = <(Object?, String)>[]; // (token, nội dung) mỗi lần ghi kho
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
    ids.clear();
    sets.clear();
    holdAdd = null;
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
      if (r.url.host == 'graph.facebook.com') {
        final id = ids[r.url.queryParameters['access_token']];
        return http.Response(id == null ? '{}' : '{"id":"$id"}', id == null ? 500 : 200);
      }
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
        await holdAdd?.future;
        return http.Response(jsonEncode(addReply ?? {'order': 7000 + adds}), addReply == null ? 200 : 500);
      }
      if (b['action'] == 'vault_set') sets.add((b['userToken'], jsonEncode(b['parts'])));
      if (locked) return http.Response('{}', 402);
      if (b['action'] == 'vault_set') {
        await onSet?.call();
        applyParts(store, b['parts']);
      }
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    Cloud.clearCache().ignore(); // không chờ: lần ghi file của testWidgets trước nằm ở đồng hồ giả đã dừng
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

  test('mã đơn: nhận cùng các khoá như PC / máy chủ bot; trống, 0 = chưa rõ', () async {
    final s = SmmService('1', 'Like', '', 0, 0, 0), b = Baostar('k');
    for (final k in ['order', 'order_id', 'orderId', 'id']) {
      addReply = {k: 55};
      expect(await b.add(s, 'https://fb.com/p/1', 100), '55');
    }
    for (final v in [0, '', '0']) {
      addReply = {'order': v};
      await expectLater(b.add(s, 'https://fb.com/p/1', 100), throwsA(predicate(placeUnsure)));
    }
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

  group('đăng nhập tài khoản Facebook khác', () {
    Map<String, dynamic> empty() => {'quotes': list([]), 'orders': list([])};
    Future<void> login(String token, Map<String, dynamic> kho) async {
      await Cloud.clearCache();
      store = kho;
      await Cloud.load(token).catchError((_) {});
      await flushOrders().catchError((_) {});
      await Cloud.flushWaiting();
    }

    test('phần giữ trên máy của người cũ không vào kho người mới, không mất; đúng chủ đăng nhập lại (token mới) thì gửi', () async {
      ids.addAll({'a1': 'A', 'a2': 'A', 'b': 'B'});
      locked = true;
      await login('a1', empty());
      await Cloud.saveList('orders', upsert: [{'id': 'oA', 'at': 1, 'status': 'new'}]);
      await keepOrder({'id': 'oA2', 'at': 1, 'status': 'new'});
      await login('b', empty());
      expect(Cloud.items('orders'), isEmpty);
      expect(waitingText(), '');
      expect(await ordersUnsaved(), isFalse, reason: 'người mới đăng xuất được');
      await Cloud.saveList('orders', upsert: [{'id': 'oB', 'at': 1, 'status': 'new'}]);
      locked = false;
      await login('b', empty());
      expect(vault('orders').map((o) => o['id']), ['oB']);
      await login('a2', empty());
      expect(vault('orders').map((o) => o['id']), unorderedEquals(['oA', 'oA2']));
      expect(vault('orders').any((o) => o.containsKey('_uid')), isFalse);
      expect((await SharedPreferences.getInstance()).getKeys(), {'vaultUid'});
    });

    test('lần lưu đang xếp hàng lúc đăng xuất: không ghi vào kho người mới, đơn còn giữ cho đúng chủ', () async {
      ids.addAll({'a1': 'A', 'a2': 'A', 'b': 'B'});
      await login('a1', empty());
      final hold = Completer<void>();
      onSet = () => hold.future;
      final first = Cloud.saveList('orders', upsert: [{'id': 'oA', 'at': 1}]);
      await Future.delayed(const Duration(milliseconds: 20));
      await keepOrder({'id': 'oA2', 'at': 1});
      final second = flushOrders().then((_) => 'ghi', onError: (_) => 'lỗi');
      final part = Cloud.savePart('tpl', {'a': 1}).then((_) => 'ghi', onError: (_) => 'lỗi');
      await Future.delayed(const Duration(milliseconds: 20));
      await Cloud.clearCache();
      onSet = null;
      store = empty();
      await Cloud.load('b');
      hold.complete();
      await first;
      expect([await second, await part], ['lỗi', 'lỗi']);
      expect(sets.where((s) => s.$1 == 'b'), isEmpty);
      await login('a2', empty());
      expect(vault('orders').map((o) => o['id']), ['oA2']);
    });

    test('đăng xuất lúc Baostar chưa trả lời: đơn ghi đúng chủ, báo giá không sang kho người mới, dòng sau không tạo nữa', () async {
      ids.addAll({'a1': 'A', 'a2': 'A', 'b': 'B'});
      final q = quote(pkg: 'LEFT');
      q['lines'] = [...q['lines'] as List, {...(q['lines'] as List).first as Map, 'id': 'l2'}];
      await login('a1', {...empty(), 'quotes': list([q])});
      holdAdd = Completer();
      final r = expectLater(placeQuote(q), throwsA(isA<PlaceError>()));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(adds, 1);
      await Cloud.clearCache();
      store = empty();
      await Cloud.load('b');
      holdAdd!.complete();
      await r;
      expect(adds, 1);
      expect(sets.where((s) => s.$1 == 'b'), isEmpty);
      await login('a2', empty());
      expect(vault('orders').single['providerOrderId'], '7001');
    });

    test('chưa hỏi được Facebook mà máy còn đơn đã ghi chủ: báo rõ, không tạo đơn; hỏi được rồi thì tạo', () async {
      final p = await SharedPreferences.getInstance();
      final kho = {...empty(), 'quotes': list([quote(pkg: 'OWN')])};
      for (final (k, v) in [
        ('${Cloud.waitKey}:A', jsonEncode({'orders': {'items': [{'id': 'o1', 'updatedAt': 9}], 'gone': {}}})),
        ('${orderUnsavedKey}o2', jsonEncode({'id': 'o2', '_uid': 'A'})),
      ]) {
        await p.setString(k, v);
        await login('b', kho);
        expect(waitingText(), Cloud.ownerMsg);
        for (final isNew in [false, true]) {
          await expectLater(placeQuote(quote(pkg: 'OWN'), isNew: isNew), throwsA(isA<ApiError>().having((e) => e.message, 'message', Cloud.ownerMsg)));
        }
        await expectLater(placeLine({}, {}), throwsA(isA<ApiError>()));
        await p.remove(k);
      }
      expect(adds, 0);
      await p.setString('${Cloud.waitKey}:A', '{"orders":{"items":[],"gone":{}}}');
      await login('b', kho);
      ids['b'] = 'B';
      expect(await placeQuote(quote(pkg: 'OWN')), hasLength(1));
      expect(waitingText(), '');
    });

    test('dữ liệu bản cũ chưa ghi chủ, hoặc Facebook lỗi lúc hỏi: vẫn gửi được', () async {
      final p = await SharedPreferences.getInstance();
      Future<void> old() async {
        await p.setString(Cloud.waitKey, jsonEncode({'orders': {'items': [{'id': 'o1', 'updatedAt': 9}], 'gone': {}, 'mine': ['o1']}}));
        await p.setString('${orderUnsavedKey}o2', jsonEncode({'id': 'o2', 'at': 1}));
      }

      for (final known in [false, true]) {
        if (known) ids['a1'] = 'A';
        await old();
        await login('a1', empty());
        expect(vault('orders').map((o) => o['id']), unorderedEquals(['o1', 'o2']), reason: 'biết uid: $known');
        expect(p.getKeys().where((k) => k != 'vaultUid'), isEmpty);
      }
    });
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

  testWidgets('gán tay khoản tiền cho báo giá máy khác vừa ghi đã thu: báo và không gán', (t) async {
    store['quotes'] = list([{...quote(), 'state': 'quote', 'paidAmount': 0}])..['at'] = 9;
    Future<void> wait() async {
      for (var i = 0; i < 15; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      }
    }

    await saveBankLog([{'at': now(), 'pkg': 'x', 'kind': 'nocode', 'label': 'Không có mã', 'amount': 1000, 'text': 'CK 1000'}]);
    await t.pumpWidget(const MaterialApp(home: BankLogScreen()));
    await wait();
    await t.tap(find.textContaining('Gán cho báo giá'));
    await wait();
    await t.tap(find.textContaining('khách · DV1'));
    await wait();
    store['quotes'] = list([{...quote(), 'updatedAt': 20}])..['at'] = 10;
    await t.tap(find.text('Đồng ý'));
    await wait();
    expect((await readBankLog()).single['kind'], 'nocode');
    expect(sets, isEmpty);
    expect(find.textContaining('CHƯA gán'), findsOneWidget);
  });

  testWidgets('đơn bù bảo hành chưa rõ Baostar nhận: dấu nằm ở đơn gốc, mở lại màn không tích sẵn; xong hoặc bị từ chối thì về 0', (t) async {
    session.token = 'tok';
    addTearDown(() => session.token = null);
    t.view.physicalSize = const Size(1200, 3000);
    addTearDown(t.view.reset);
    final page = FbPage('P', 'Shop', 'pt', '');
    store['orders'] = list([
      {'id': 'g', 'at': now() - 86400000, 'updatedAt': 1, 'source': 'service', 'providerOrderId': '5', 'serviceId': '1', 'serviceName': 'Like', 'link': 'https://fb.com/p/1', //
        'status': 'done', 'svcStatus': 'Completed', 'psid': 'K', 'items': [{'qty': 100}]},
    ])..['at'] = 9;
    Map goc() => vault('orders').firstWhere((o) => o['id'] == 'g');
    Future<void> wait() async {
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      }
    }

    Future<void> open() async {
      await t.pumpWidget(MaterialApp(home: WarrantySheet(key: UniqueKey(), Conversation(page, '', '', 'K', 'Lan', DateTime.now(), 0))));
      await wait();
    }

    Future<void> go() async {
      await t.tap(find.textContaining('Bảo hành 1 đơn'));
      await wait();
      await t.tap(find.text('Đồng ý'));
      await wait();
    }

    addReply = {'message': 'Server Error'};
    await open();
    await go();
    expect(adds, 1);
    expect(goc()['buUnsure'], greaterThan(0));

    await open();
    expect(find.textContaining('chưa rõ Baostar đã nhận chưa'), findsOneWidget);
    expect(find.text('Chọn đơn để bảo hành'), findsOneWidget, reason: 'không tích sẵn');
    addReply = {'error': 'Not enough funds'};
    await t.tap(find.byType(Checkbox));
    await wait();
    await t.tap(find.textContaining('Bảo hành 1 đơn'));
    await wait();
    expect(find.textContaining('Lần trước mất kết nối'), findsOneWidget);
    await t.tap(find.text('Đồng ý'));
    await wait();
    expect([adds, goc()['buUnsure']], [2, 0]);

    addReply = {'message': 'Server Error'};
    await open();
    await go();
    expect(goc()['buUnsure'], greaterThan(0));
    await open();
    await t.tap(find.text('Đã có đơn, bỏ cảnh báo'));
    await wait();
    expect([adds, goc()['buUnsure']], [3, 0]);
    expect(goc()['buSeenAt'], greaterThan(0));
    expect(find.textContaining('chưa rõ Baostar'), findsNothing);
    await open();
    expect(find.text('Chọn đơn để bảo hành'), findsOneWidget, reason: 'đã xác nhận có đơn bù: không tích sẵn');

    addReply = null;
    await t.tap(find.byType(Checkbox));
    await wait();
    await go();
    expect([adds, goc()['buUnsure']], [4, 0]);
    expect(vault('orders').where((o) => o['warrantyFor'] == 'g'), hasLength(1));

  });
}
