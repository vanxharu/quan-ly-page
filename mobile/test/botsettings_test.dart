import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/botsettings.dart';
import 'package:quanlypage/main.dart';

void main() {
  test('sampleRules: paid beats "chuyển khoản", missing flow → text reply', () {
    expect(sampleRules([]), isNull);
    final r = sampleRules([
      {'id': 'a', 'name': 'Chào & chọn dịch vụ'},
      {'id': 'b', 'name': 'Bảng giá theo nền tảng'},
    ])!;
    expect(r.first['priority'], greaterThan(r[1]['priority']));
    expect(r.first.containsKey('flow_id'), isFalse);
    expect(r[1].containsKey('flow_id'), isFalse); // "Hướng dẫn chuyển khoản" chưa có
    expect(r.last['flow_id'], 'b');
    expect(r.every((x) => '${x['reply']}'.isNotEmpty && (x['keywords'] as List).isNotEmpty), isTrue);
  });

  test('sampleMenu links sample flows, fits Messenger limits', () {
    expect(
      sampleMenu([
        {'id': 1, 'name': 'Khác'},
      ]),
      isNull,
    );
    final m = sampleMenu([
      {'id': 1, 'name': 'Chào & chọn dịch vụ'},
      {'id': 2, 'name': 'Bảng giá theo nền tảng'},
      {'id': 3, 'name': 'Hướng dẫn chuyển khoản'},
    ])!;
    expect(m.welcome, '1');
    expect(m.greeting.length, lessThanOrEqualTo(160));
    expect(m.menu.every((x) => '${x['title']}'.length <= 20 && '${x['value']}'.isNotEmpty), isTrue);
    expect(m.ice.every((x) => '${x['question']}'.length <= 20), isTrue);
    expect(m.ice.length, 4);
    expect(m.ice.last['text'], isNotEmpty); // "Hỏi thời gian chạy" missing → plain reply
    expect(m.menu[2], {'title': '🏦 Chuyển khoản', 'type': 'flow', 'value': '3'});
  });

  testWidgets('bot settings load error: no empty form to save over real data, retry works', (t) async {
    session.token = 'T';
    var fail = true;
    client = MockClient((r) async => fail ? http.Response('down', 500) : http.Response('{"settings":[{"page_id":"1","greeting":"Chào"}],"rules":[]}', 200));
    await t.pumpWidget(MaterialApp(home: PageBotScreen(FbPage('1', 'Shop', 'pt', ''))));
    await t.pumpAndSettle();
    expect(find.text('Thử lại'), findsOneWidget);
    expect(find.text('Lưu'), findsNothing);
    fail = false;
    await t.tap(find.text('Thử lại'));
    await t.pumpAndSettle();
    expect(find.text('Thử lại'), findsNothing);
    expect(find.text('Lưu'), findsOneWidget);
  });
}
