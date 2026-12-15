import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/botsettings.dart';
import 'package:quanlypage/main.dart';

void main() {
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
