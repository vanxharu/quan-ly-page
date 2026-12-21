import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Hộp thư: tìm không dấu, không khớp thì báo bộ lọc và Bỏ lọc', (t) async {
    final p = FbPage('P', 'Shop', 't', '');
    SharedPreferences.setMockInitialValues({
      'convCache': jsonEncode([
        {'page_id': 'P', 'id': 'c1', 'psid': 'u1', 'name': 'Lân Đặng', 'pic': '', 'last_text': 'chào shop', 'last_at': DateTime.now().toUtc().toIso8601String(), 'unread': 0},
      ]),
    });
    session.token = 'x';
    session.allPages = [p];
    session.vault = Vault([], {}, '', '');
    await t.pumpWidget(const MaterialApp(home: InboxScreen()));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Lân Đặng'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'lan dang');
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Lân Đặng'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'zzz');
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Không có hội thoại khớp bộ lọc.'), findsOneWidget);
    await t.tap(find.text('Bỏ lọc'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Lân Đặng'), findsOneWidget);
  });
}
