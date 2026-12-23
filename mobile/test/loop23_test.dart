import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/fbuid.dart';
import 'package:quanlypage/flows.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const head = {'content-type': 'application/json; charset=utf-8'};

  test('đơn đã tạo mà lưu lỗi mạng: giữ trên máy, lần sau tự lưu lại, không ghi đè đơn đã có', () async {
    SharedPreferences.setMockInitialValues({});
    var down = false;
    final store = <String, dynamic>{};
    client = MockClient((r) async {
      final b = jsonDecode(r.body) as Map;
      if (b['action'] == 'vault_set') {
        if (down) throw http.ClientException('mất mạng');
        applyParts(store, b['parts']);
      }
      return http.Response(jsonEncode({'data': store}), 200, headers: head);
    });
    Cloud.data = {};
    await Cloud.load('tok');
    down = true;
    await keepOrder({'id': 'o1', 'at': 5, 'providerOrderId': '77'});
    await expectLater(flushOrders(), throwsA(anything));
    down = false;
    Cloud.data = {};
    await Cloud.load('tok');
    expect(Cloud.items('orders'), isEmpty);
    await flushOrders();
    expect(((store['orders'] as Map)['value'] as Map)['items'], [containsPair('providerOrderId', '77')]);
    final p = await SharedPreferences.getInstance();
    expect(p.getKeys(), isEmpty);
    // Lưu xong mà mất phản hồi: đơn trong kho đã có trạng thái mới hơn thì giữ nguyên.
    await Cloud.saveList('orders', upsert: [{'id': 'o1', 'at': 5, 'providerOrderId': '77', 'status': 'done'}]);
    await p.setString('${orderUnsavedKey}o1', jsonEncode({'id': 'o1', 'status': 'new'}));
    await flushOrders();
    expect([Cloud.items('orders').single['status'], p.getKeys()], ['done', isEmpty]);
  });

  test('tin dài đứt giữa chừng: gửi lại chỉ gửi phần còn thiếu; gửi xong rồi gửi lần nữa thì đủ tin', () async {
    final sent = <String>[];
    var failAt = 2;
    client = MockClient((r) async {
      final t = '${((jsonDecode(r.body) as Map)['message'] as Map)['text']}';
      if (sent.length + 1 == failAt) {
        failAt = 0;
        return http.Response(jsonEncode({'error': {'message': 'mạng', 'code': 2}}), 400, headers: head);
      }
      sent.add(t);
      return http.Response(jsonEncode({'message_id': 'm${sent.length}'}), 200);
    });
    final page = FbPage('1', 'P', 't', ''), text = '${'a' * 1500}\n${'b' * 1500}\n${'c' * 1500}';
    await expectLater(sendToPsid(page, '9', text), throwsA(isA<ApiError>()));
    await sendToPsid(page, '9', text);
    expect(sent.map((s) => s[0]).join(), 'abc');
    await sendToPsid(page, '9', text);
    expect(sent, hasLength(6));
  });

  test('dán giá "20k" vào ô số ra 20000', () {
    String f(String s) => qtyInput.first.formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: s)).text;
    expect([f('20k'), f('1tr2'), f('20 nghìn'), f('1.500'), f('70000*#')], ['20000', '1200000', '20000', '1.500', '70000']);
  });

  test('hỏi trạng thái nhiều đơn: một đơn lỗi không làm hỏng đơn khác', () async {
    client = MockClient((r) async {
      final id = '${(jsonDecode(r.body) as Map)['order']}';
      return http.Response(jsonEncode(id == '3' ? {'error': 'x'} : {'status': 'Completed', 'remains': 0}), 200);
    });
    final r = await askStatuses(Baostar('K'), [for (var i = 1; i <= 7; i++) {'id': 'o$i', 'providerOrderId': '$i'}]);
    expect([r.changed.length, r.failed, r.error], [6, 1, isA<ApiError>()]);
  });

  test('khách đã xoá: gắn nhãn tay lại thì sống lại, nhãn tự gắn thì không; đơn đã xoá không quay lại', () {
    final m = mergeList(
      {
        'items': [],
        'gone': {'1|lan': 5, '1|mai': 5, 'o1': 5},
      },
      {
        'items': [
          {'id': '1|lan', 'updatedAt': 9, 'manualLabels': ['VIP']},
          {'id': '1|mai', 'updatedAt': 9, 'labels': ['Hỏi giá']},
          {'id': 'o1', 'updatedAt': 9, 'notes': ['x']},
        ],
      },
    );
    expect([for (final x in m['items'] as List) x['id']], ['1|lan']);
  });

  test('link khách dán hỏng ký tự %: không văng lỗi', () {
    const bad = 'https://www.facebook.com/%E0%A4%A?id=%FF';
    expect((linkKind(bad), linkUid(bad), uidFromThreadLink(bad, '1'), fbProfileLink(bad)), (null, '', '', ''));
    expect(linkUid('https://www.facebook.com/profile.php?id=100012345'), '100012345');
  });

  testWidgets('kịch bản: nút mới thêm chọn được "Đặt đơn"', (t) async {
    t.view.physicalSize = const Size(1200, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: FlowEditScreen({'id': 'f1', 'name': 'Thử', 'steps': [{'id': 's1', 'text': 'một'}]})));
    await t.tap(find.text('Nút').first);
    await t.pumpAndSettle();
    await t.tap(find.text('sang bước').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Đặt đơn').last);
    await t.pumpAndSettle();
    expect(find.text('Nền tảng'), findsOneWidget);
  });
}
