import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/botsettings.dart';
import 'package:quanlypage/main.dart';

void main() {
  testWidgets('thẻ Bình luận: điền mẫu gửi quy tắc kind=comment, thử bình luận khớp mẫu hỏi giá trước mẫu mọi bình luận', (t) async {
    session.token = 'T';
    final sent = <Map>[];
    var comment = <Map>[];
    client = MockClient((r) async {
      final body = jsonDecode(r.body) as Map;
      sent.add(body);
      for (final u in (body['rules']?['upsert'] as List? ?? [])) {
        comment.add({...u as Map, 'id': 'id${comment.length}', 'page_id': '1'});
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'settings': [
              {'page_id': '1', 'bot_enabled': false},
            ],
            'rules': [],
            'comment_rules': comment,
            'flows': [],
          }),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    await t.pumpWidget(MaterialApp(home: PageBotScreen(FbPage('1', 'Shop', 'pt', ''))));
    await t.pumpAndSettle();
    await t.tap(find.text('Bình luận'));
    await t.pumpAndSettle();
    expect(find.text('Bot đang tắt nên chưa trả lời bình luận'), findsOneWidget);

    await t.tap(find.text('Điền mẫu trả lời bình luận'));
    await t.pumpAndSettle();
    final up = (sent.last['rules']['upsert'] as List).cast<Map>();
    expect(up.length, 2);
    expect(up.every((r) => r['kind'] == 'comment' && '${r['public_reply']}'.split('\n').length == 3), isTrue);
    expect(up.last['keywords'], isEmpty);
    expect(find.text('Khách hỏi giá dưới bài'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Thử bình luận'), 'giá sao shop');
    await t.pumpAndSettle();
    expect(find.text('✅ Khách hỏi giá dưới bài'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Thử bình luận'), 'đẹp quá');
    await t.pumpAndSettle();
    expect(find.text('✅ Mọi bình luận khác'), findsOneWidget);
    expect(find.textContaining('Cảm ơn Lan'), findsOneWidget);
  });
}
