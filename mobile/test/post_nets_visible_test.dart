// Threads / Instagram luôn hiện ở Đăng bài: máy chủ khoá thì báo lý do và giữ Business Suite; đọc được thì chuyển sang đăng từ app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/post.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('đang bật Business Suite vẫn chọn được Threads', (t) async {
    SharedPreferences.setMockInitialValues({'postDraft': 'Bài thử', 'postDraftMeta': '{"viaBs":true}', 'postExtraNets': ['instagram']});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('postnets'), old = client;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    var locked = true;
    client = MockClient(
      (r) async => locked
          ? http.Response('{}', 402)
          : http.Response(jsonEncode({'accounts': [{'provider': 'threads'}, {'provider': 'instagram'}], 'data': []}), 200),
    );
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', '')];
    addTearDown(() {
      client = old;
      session.pages = [];
      session.token = null;
      serverLocked.value = false;
      dir.deleteSync(recursive: true);
    });
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    bool on(String n) => t.widget<FilterChip>(find.widgetWithText(FilterChip, n)).selected;
    await t.pumpWidget(const MaterialApp(home: PostScreen()));
    await settle();
    expect(on('Threads'), false);
    await t.ensureVisible(find.text('Threads'));
    await t.tap(find.text('Threads'));
    await settle();
    expect(find.textContaining('Chưa đăng được lên Threads'), findsOneWidget);
    expect(find.text('Điền bài vào Business Suite'), findsOneWidget);

    locked = false;
    await t.ensureVisible(find.text('Threads'));
    await t.tap(find.text('Threads'));
    await settle();
    expect(on('Threads'), true);
    expect(on('Instagram'), false); // chỉ bật nơi vừa chạm
    expect(find.text('Đăng ngay · 2 nơi'), findsOneWidget);
    expect(find.text('Điền bài vào Business Suite'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
