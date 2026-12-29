// Điền bài vào Business Suite: một lần bấm gửi bài sang luôn, kèm lời nhắc tên Page cần chọn.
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
  testWidgets('gửi bài sang ngay, nhắc tên Page', (t) async {
    SharedPreferences.setMockInitialValues({'postViaBs': true, 'postDraft': 'Bài thử', 'postDraftMeta': '{"button":false}'});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('postbs'), old = client, calls = <String>[];
    var installed = true;
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    const native = MethodChannel('quanlypage/update');
    m.setMockMethodCallHandler(native, (c) async {
      if (c.method != 'openIn' && c.method != 'shareTo') return null;
      calls.add(c.method == 'shareTo' ? '${c.arguments['text']} | ${c.arguments['hint']}' : c.method);
      return installed ? 'ok' : 'missing';
    });
    client = MockClient((_) async => http.Response('{}', 402));
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', ''), FbPage('222', 'Page A', 'tk2', '')];
    addTearDown(() {
      m.setMockMethodCallHandler(native, null);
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

    final fill = find.text('Điền bài vào Business Suite');
    await t.pumpWidget(const MaterialApp(home: PostScreen()));
    await settle();

    await t.tap(fill);
    await settle();
    expect(calls, ['Bài thử | Trùng tên, nhìn đúng logo. Chọn Page: Page A']);

    session.allPages = [session.pages.first];
    installed = false;
    calls.clear();
    await t.tap(fill);
    await settle();
    expect(calls, ['Bài thử | Chọn Page: Page A']);
    expect(find.text('Chưa cài Meta Business Suite'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
