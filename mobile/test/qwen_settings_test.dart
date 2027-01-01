// Chọn Qwen viết bài trong Cài đặt AI: Qwen vẽ ảnh luôn (giống ChatGPT), lưu lại và hiện dưới ô ý tưởng.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/gpt.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/post.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('chọn Qwen viết bài và vẽ ảnh', (t) async {
    t.view
      ..physicalSize = const Size(1440, 3088)
      ..devicePixelRatio = 3.5;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('qwenset'), old = client;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    client = MockClient((_) async => http.Response('{"data":[]}', 200));
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', '')];
    addTearDown(() {
      client = old;
      session.pages = [];
      session.token = null;
      dir.deleteSync(recursive: true);
    });
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(const MaterialApp(home: PostScreen()));
    await settle();
    await t.tap(find.byTooltip('Cài đặt AI').first);
    await settle();
    await t.tap(find.ancestor(of: find.text('Ai viết bài'), matching: find.byType(DropdownButtonFormField<String>)));
    await settle();
    await t.tap(find.text('Qwen').last);
    await settle();
    expect(find.text('Qwen đang được chọn để viết bài và vẽ ảnh.'), findsOneWidget);
    expect(find.text('Mở Qwen để đăng nhập (không bắt buộc)'), findsOneWidget);
    await t.tap(find.text('Lưu'));
    await settle();
    final p = await SharedPreferences.getInstance();
    expect((p.getBool('qwenOn'), p.getBool('gptUseApi'), p.getBool('cfTextOn'), p.getBool('cfImageOn')), (true, false, false, false));
    expect(find.text('Qwen viết bài · Qwen vẽ ảnh'), findsOneWidget);
    final g = await GptSettings.load();
    expect((g.qwen, g.webName), (true, 'Qwen'));
    await t.pumpWidget(const SizedBox());
  });
}
