import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/botsettings.dart';
import 'package:quanlypage/main.dart';

void main() {
  test('previewFill: tên mẫu Lan như fill() máy chủ, sđt/địa chỉ trống', () {
    expect(previewFill('Chào {tên} ({{user_first_name}}, {tên_khách}) sđt {sdt}.'), 'Chào Lan (Lan, Lan) sđt .');
    expect(previewFill(null), '');
  });

  test('matchRule = server matchRule (fb-webhook.ts): case, priority tie, page, exact, disabled', () {
    Map<String, dynamic> r(String id, List<String> keywords, int priority, [Map<String, dynamic> extra = const {}]) => {
      'id': id,
      'name': id,
      'keywords': keywords,
      'priority': priority,
      'enabled': true,
      'page_id': 'P1',
      ...extra,
    };
    final a = r('a', ['GIÁ'], 5), b = r('b', ['đã chuyển khoản'], 10), c = r('c', ['chuyển khoản'], 10);
    final d = r('d', ['bảo hành'], 20, {'enabled': false}), e = r('e', ['hi'], 1, {'match': 'exact'});
    final f = r('f', ['giá'], 99, {'page_id': 'P2'}), g = r('g', [], 0), h = r('h', ['giá'], 5, {'page_id': null});
    final rules = [h, a, b, c, d, e, f];
    String? m(List<Map> rs, String t, [String page = 'P1']) => matchRule(rs, t, pageId: page)?['id'];
    // Kết quả chạy cùng dữ liệu qua matchRule của server: a,null,b,c,c,null,null,e,f,g,null
    expect(m(rules, 'Cho mình hỏi GIÁ   like'), 'a'); // chữ hoa có dấu; quy tắc riêng Page thắng quy tắc chung cùng ưu tiên
    expect(m(rules, 'gia like'), isNull); // không bỏ dấu
    expect(m(rules, 'Mình ĐÃ chuyển khoản rồi'), 'b'); // hoà ưu tiên 10 → giữ thứ tự danh sách
    expect(m(rules, 'chuyển khoản'), 'c');
    expect(m([h, a, c, b], 'đã chuyển khoản'), 'c');
    expect(m(rules, 'bảo hành'), isNull); // đang tắt
    expect(m(rules, 'hi shop'), isNull); // khớp chính xác
    expect(m(rules, '  Hi  '), 'e');
    expect(m(rules, 'giá', 'P2'), 'f');
    expect(m([...rules, g], 'xyz'), 'g'); // không từ khoá = mọi tin
    expect(m(rules, ''), isNull);
    expect(
      m([
        r('z', ['giá'], 5, {'page_id': ''}),
      ], 'giá'),
      'z',
    ); // page_id rỗng = mọi Page như máy chủ
  });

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
