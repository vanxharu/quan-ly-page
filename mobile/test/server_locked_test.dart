// Máy chủ bot bị Supabase khoá (402): báo giá / đơn giữ trên máy, còn sau khi tắt app, mở lại thì đồng bộ và không tạo trùng.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart' hide main;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> store = {};
  late Directory dir;
  var echo = true; // false: vault_set chỉ trả phần khác bản máy gửi, như fb-admin
  var locked = false, offline = false, adds = 0;
  Map<String, dynamic> list(List<Map> items) => {
    'at': 5,
    'value': {'items': items, 'gone': {}},
  };
  List<Map> vault(String k) => (store[k]['value']['items'] as List).cast<Map>();
  Future<String?> waiting() async => (await SharedPreferences.getInstance()).getString(Cloud.waitKey);

  Map quote(String code, {int n = 1, String state = 'quote', int scheduleAt = 0}) => {
    'id': 'q$code',
    'payCode': code,
    'state': state,
    'at': 10,
    'updatedAt': 10,
    'sell': 1000,
    'paidAmount': 0,
    'scheduleAt': scheduleAt,
    'lines': [
      for (var i = 0; i < n; i++) {'id': 'l$i', 'serviceId': '1', 'serviceName': 'Like', 'link': 'https://fb.com/p/$code$i', 'qty': 100, 'sell': 10},
    ],
  };

  /// Tắt app rồi mở lại: bộ nhớ trống, kho chỉ còn bản sao máy chủ [had] + phần giữ trong máy.
  Future<void> restart(Map had) async {
    await Cloud.clearCache();
    Cloud.data = jsonDecode(jsonEncode(had)) as Map;
    Cloud.token = 'tok';
    await Cloud.load('tok').catchError((_) {});
  }

  /// Chờ phần gửi bù chạy nền sau khi tải kho.
  Future<void> settle() => Future.delayed(const Duration(milliseconds: 50));

  setUp(() async {
    echo = true;
    dir = Directory.systemTemp.createTempSync('khoa');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    addTearDown(() => dir.deleteSync(recursive: true));
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    SharedPreferences.setMockInitialValues({});
    locked = offline = false;
    adds = 0;
    store = {
      'quotes': list([quote('CU'), quote('HEN', state: 'paid', scheduleAt: 50)]),
      'orders': list([{'id': 'o1', 'at': 1, 'updatedAt': 1, 'payCode': 'X', 'status': 'new'}]),
    };
    client = MockClient((r) async {
      if (r.url.host == 'smm.baostar.net') return http.Response(jsonEncode({'order': 7000 + ++adds}), 200);
      if (r.url.path.endsWith('default-templates.json')) {
        return http.Response.bytes(utf8.encode(jsonEncode({'templates': [{'id': 'a', 'content': 'gốc'}, {'id': 'b', 'content': 'gốc'}, {'id': 'cu', 'content': 'PC đã xoá'}], 'categories': [], 'tags': []})), 200);
      }
      if (offline) throw http.ClientException('mất mạng');
      if (locked) return http.Response('{"message":"exceed_egress_quota"}', 402);
      final b = jsonDecode(r.body) as Map;
      if (b['action'] == 'vault_set') applyParts(store, b['parts']);
      if (b['action'] == 'vault_set' && !echo) return http.Response('{"data":{}}', 200);
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    await Cloud.clearCache();
    await Cloud.load('tok');
  });

  test('báo giá + đơn mới lúc khoá: giữ trên máy, còn sau khi tắt app, mở lại thì lên kho, không tạo lại', () async {
    final had = jsonDecode(jsonEncode(store)) as Map;
    locked = true;
    await Cloud.saveList('quotes', upsert: [quote('MOI', n: 2)]);
    expect(Cloud.items('quotes').map((q) => q['id']), contains('qMOI'));
    await restart(had);
    final q = Cloud.items('quotes').firstWhere((q) => q['id'] == 'qMOI');
    expect(await placeQuote(q), hasLength(2), reason: 'báo giá lập trên máy này: không cần hỏi máy tính');
    expect(adds, 2);
    await restart(had);
    expect(Cloud.items('orders').where((o) => o['payCode'] == 'MOI'), hasLength(2));
    expect(Cloud.items('quotes').map((q) => q['id']), isNot(contains('qMOI')));
    expect(vault('orders'), hasLength(1));

    locked = false;
    await Cloud.load('tok');
    await settle();
    expect(vault('orders').where((o) => o['payCode'] == 'MOI'), hasLength(2));
    expect(vault('quotes').map((q) => q['id']), isNot(contains('qMOI')));
    expect(store['orders']['value'].containsKey('mine'), isFalse);
    expect(await waiting(), isNull);
    expect(adds, 2);
  });

  test('báo giá có từ trước: phải xác nhận máy tính chưa tạo; máy chủ mở lại thì báo giá bị gỡ, PC không tạo lần nữa', () async {
    locked = true;
    final q = Cloud.items('quotes').firstWhere((q) => q['id'] == 'qCU');
    await expectLater(placeQuote(q), throwsA(isA<ApiError>().having((e) => e.message, 'message', lockedAsk)));
    expect(adds, 0);
    expect(await placeQuote(q, lockedOk: true), hasLength(1));
    // PC sửa báo giá này sau điện thoại rồi đẩy lên trước: vẫn phải bị gỡ.
    applyParts(store, {'quotes': list([{...quote('CU'), 'updatedAt': now() + 60000}])});
    locked = false;
    await Cloud.load('tok');
    expect(Cloud.items('quotes').map((q) => q['id']), isNot(contains('qCU')), reason: 'thấy ngay, không chờ gửi bù xong');
    await settle();
    expect(vault('quotes').map((q) => q['id']), isNot(contains('qCU')));
    expect(vault('orders').where((o) => o['payCode'] == 'CU'), hasLength(1));
  });

  test('app bị tắt giữa lúc gửi Baostar: khoá còn trên máy, dòng thành "chưa rõ", không tự tạo lại', () async {
    final had = jsonDecode(jsonEncode(store)) as Map;
    locked = true;
    placeQuote(quote('CHET'), isNew: true, place: (_, _) => Future.delayed(const Duration(days: 1), () => '1')).ignore();
    await settle();
    final w = jsonDecode((await waiting())!) as Map;
    (w['quotes']['items'] as List).single['creatingAt'] = now() - 200000;
    await (await SharedPreferences.getInstance()).setString(Cloud.waitKey, jsonEncode(w));
    await restart(had);
    final q = Cloud.items('quotes').firstWhere((q) => q['id'] == 'qCHET');
    await expectLater(placeQuote(q), throwsA(isA<PlaceError>().having((e) => e.message, 'message', contains(uncertainMsg))));
    expect(adds, 0);
  });

  test('báo giá đã thu + hẹn giờ trên máy chủ: chưa tới giờ thì khoá, tới giờ thì tạo được; không lưu giờ hẹn mới', () async {
    locked = true;
    final q = Cloud.items('quotes').firstWhere((q) => q['id'] == 'qHEN')..['scheduleAt'] = now() + 3600000;
    await expectLater(placeQuote(q, lockedOk: true), throwsA(isA<ApiError>().having((e) => e.message, 'message', serverWillPlaceMsg)));
    await expectLater(Cloud.saveList('quotes', upsert: [quote('SAU', scheduleAt: now() + 3600000)]), throwsA(isA<ApiError>()));
    expect(adds, 0);
    expect(await waiting(), isNull);
    q['scheduleAt'] = now() - 1000;
    expect(await placeQuote(q, lockedOk: true), hasLength(1));
    expect(await Cloud.flushWaiting(), isFalse, reason: 'còn đơn chưa gửi: chưa cho đăng xuất');
    locked = false;
    expect(await Cloud.flushWaiting(), isTrue);
    expect(vault('orders').where((o) => o['payCode'] == 'HEN'), hasLength(1));
  });

  test('rớt mạng (không phải khoá): vẫn dừng trước khi gửi Baostar như cũ', () async {
    offline = true;
    await expectLater(placeQuote(quote('MANG'), isNew: true), throwsA(isA<http.ClientException>()));
    await expectLater(placeQuote(Cloud.items('quotes').first, lockedOk: true), throwsA(anything));
    expect(adds, 0);
    expect(await waiting(), isNull);
  });

  test('gửi bù giữ mốc sửa: máy khác sửa đơn sau thì bản kia thắng', () async {
    locked = true;
    await Cloud.saveList('orders', upsert: [{...Cloud.items('orders').single, 'status': 'shipping'}]);
    applyParts(store, {'orders': list([{'id': 'o1', 'updatedAt': now() + 60000, 'status': 'done'}])});
    locked = false;
    await Cloud.load('tok');
    await settle();
    expect(vault('orders').single['status'], 'done');
    expect(Cloud.items('orders').single['status'], 'done');
  });

  group('tin mẫu', () {
    Map tpl() => store['tpl']['value'] as Map;
    String ids(Map v) => ((v['templates'] as List).map((t) => '${t['id']}').toList()..sort()).join(',');
    setUp(() async {
      store['tpl'] = {
        'at': 5,
        'value': {
          'templates': [{'id': 'a', 'title': 'A', 'content': '1'}, {'id': 'b', 'title': 'B', 'content': '1'}, {'id': 'c', 'title': 'C', 'content': '1'}],
          'categories': [{'id': 'g'}],
        },
      };
      await Cloud.load('tok');
    });

    test('tạo / sửa / xoá lúc khoá: dùng được ngay, còn sau khi tắt app, mở lại thì gộp với mẫu máy tính vừa thêm', () async {
      final had = jsonDecode(jsonEncode(store)) as Map;
      locked = true;
      await Cloud.saveTemplates(upsert: [{'id': 'dt', 'title': 'ĐT', 'content': 'mới', 'imageData': 'data:image/jpeg;base64,AA=='}]);
      await Cloud.saveTemplates(upsert: [{'id': 'b', 'title': 'B', 'content': 'ĐT sửa'}]);
      await Cloud.saveTemplates(remove: ['c']);
      await restart(had);
      expect(ids(Cloud.part('tpl')), 'a,b,dt');
      expect(Vault.fromData(Cloud.data).templates.map((t) => t.title), containsAll(['ĐT', 'B']));
      // Máy tính gửi bản của nó lên trước.
      store['tpl'] = {
        'at': now() + 60000,
        'value': {...tpl(), 'templates': [{'id': 'a', 'content': 'PC sửa'}, tpl()['templates'][1], tpl()['templates'][2], {'id': 'pc', 'content': 'x'}]},
      };
      locked = false;
      await Cloud.load('tok');
      await settle();
      expect(ids(tpl()), 'a,b,dt,pc');
      final by = {for (final t in tpl()['templates'] as List) t['id']: t['content']};
      expect((by['a'], by['b']), ('PC sửa', 'ĐT sửa'));
      expect(tpl()['categories'], hasLength(1));
      expect((tpl()['gone'] as Map).keys, ['c']);
      expect(tpl().containsKey('items'), isFalse);
      expect(ids(Cloud.part('tpl')), 'a,b,dt,pc');
      expect(await waiting(), isNull);
    });

    test('máy chưa từng tải được mẫu: vẫn tạo được, mở lại không đè mẫu trên máy chủ', () async {
      locked = true;
      await restart({});
      await Cloud.saveTemplates(upsert: [{'id': 'dt', 'content': 'mới'}]);
      expect(ids(Cloud.part('tpl')), 'dt');
      locked = false;
      await Cloud.load('tok');
      await settle();
      expect(ids(tpl()), 'a,b,c,dt');
    });

    test('bộ mẫu có sẵn: hiện ngay lúc khoá, sửa / xoá được; mở lại thì theo máy tính, không nhân đôi, không sống lại mẫu đã xoá', () async {
      locked = true;
      await restart({});
      await Cloud.saveTemplates(upsert: [{'id': 'dt', 'content': 'mới'}]);
      await Cloud.seedTemplates();
      expect(Cloud.seeded, isTrue);
      expect(ids(Cloud.part('tpl')), 'a,b,cu,dt');
      await Cloud.saveTemplates(upsert: [{'id': 'b', 'content': 'ĐT sửa'}]);
      expect(ids(Cloud.part('tpl')), 'a,b,cu,dt');
      locked = false;
      await Cloud.load('tok');
      expect(Cloud.seeded, isFalse);
      await settle();
      expect(ids(tpl()), 'a,b,c,dt');
      final by = {for (final t in tpl()['templates'] as List) t['id']: t['content']};
      expect((by['a'], by['b']), ('1', 'ĐT sửa'));
    });

    test('tệp mẫu từ máy tính: thay bộ có sẵn, giữ mẫu tạo trên điện thoại, còn sau khi tắt app, không đè máy tính khi mở lại', () async {
      locked = true;
      await restart({});
      await Cloud.seedTemplates();
      await Cloud.saveTemplates(upsert: [{'id': 'dt', 'content': 'mới'}]);
      for (final bad in ['x', '[]', '{"templates":[{"id":"a"}]}', '{"app":"mau-tin-may-tinh","templates":[]}']) {
        await expectLater(Cloud.importTemplates(bad), throwsA(isA<ApiError>()));
      }
      final file = jsonEncode({'app': 'mau-tin-may-tinh', 'templates': [{'id': 'a', 'content': 'giá PC'}, {'id': 'pc', 'content': 'x'}], 'vars': {'phone': '09'}});
      expect(await Cloud.importTemplates(file), 2);
      expect(ids(Cloud.part('tpl')), 'a,dt,pc');
      expect(Vault.fromData(Cloud.data).vars['phone'], '09');
      // Tắt app (không đăng xuất): tệp còn trên máy.
      final f = File('${dir.path}/vault_mau.json'), kept = f.readAsStringSync();
      await Cloud.clearCache();
      expect(f.existsSync(), isFalse, reason: 'đăng xuất thì xoá');
      f.writeAsStringSync(kept);
      await restart({});
      f.writeAsStringSync(kept);
      await Cloud.seedTemplates();
      expect(Cloud.seededFromPc, isTrue);
      expect(ids(Cloud.part('tpl')), 'a,dt,pc');
      locked = false;
      await Cloud.load('tok');
      await settle();
      expect(ids(tpl()), 'a,b,c,dt');
      expect(Cloud.seeded, isFalse);
    });

    test('máy chủ thật không gửi trả phần nhận y nguyên: bản trên máy vẫn có mục vừa lưu', () async {
      echo = false;
      await Cloud.saveTemplates(upsert: [{'id': 'dt', 'content': 'mới'}]);
      expect(ids(Cloud.part('tpl')), 'a,b,c,dt');
      await Cloud.saveList('orders', upsert: [{'id': 'o9', 'at': 2}]);
      expect(Cloud.items('orders').map((o) => o['id']), containsAll(['o1', 'o9']));
      await Cloud.saveList('orders', remove: ['o9']);
      expect(Cloud.items('orders').map((o) => o['id']), ['o1']);
    });

    test('máy chủ chạy bình thường: lưu thẳng; rớt mạng thì báo lỗi, không giữ', () async {
      await Cloud.saveTemplates(upsert: [{'id': 'dt', 'content': 'mới'}], remove: ['a']);
      expect(ids(tpl()), 'b,c,dt');
      offline = true;
      await expectLater(Cloud.saveTemplates(remove: ['b']), throwsA(anything));
      expect(await waiting(), isNull);
    });
  });

  testWidgets('khung chọn mẫu trống lúc khoá: có nút tạo, soạn xong hiện ngay trong danh sách', (t) async {
    locked = true;
    serverLocked.value = true;
    addTearDown(() => serverLocked.value = false);
    session.token = 'tok';
    session.vault = null;
    Future<void> io() async {
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10))); // tải / ghi kho chạy ngoài đồng hồ giả
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    t.view.physicalSize = const Size(1440, 3088); // cỡ máy của Văn
    t.view.devicePixelRatio = 3.5;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: TemplatePicker([], canAdd: true))));
    expect(find.textContaining('dùng được ngay'), findsOneWidget);
    await t.tap(find.text('Tạo mẫu mới'));
    await io();
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Tên mẫu'), 'Bảng giá');
    await t.enterText(find.widgetWithText(TextField, 'Nội dung'), 'Giá đây ạ');
    await t.tap(find.text('Lưu'));
    await io();
    await t.pumpAndSettle();
    expect(find.text('Bảng giá'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('Bảng giá'), findsOneWidget);
    expect(find.text('Giá đây ạ'), findsOneWidget);
  });
}
