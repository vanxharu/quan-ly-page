// Điền bài vào Business Suite: một lần bấm gửi bài sang luôn, kèm lời nhắc tên Page cần chọn.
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
import 'package:quanlypage/pageapi.dart' show writeDraftImages;
import 'package:quanlypage/post.dart';
import 'package:shared_preferences/shared_preferences.dart';

final px = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

void main() {
  testWidgets('gửi bài sang ngay, nhắc tên Page', (t) async {
    SharedPreferences.setMockInitialValues({'postDraft': 'Bài thử', 'postDraftMeta': '{"button":false,"viaBs":true}'});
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
    expect(calls, ['Bài thử\n\n💬 Nhắn tin cho Page: https://m.me/111\n📱 Zalo: https://zalo.me/0899779488 | Trùng tên, nhìn đúng logo. Chọn Page: Page A']);

    session.allPages = [session.pages.first];
    installed = false;
    calls.clear();
    await t.tap(fill);
    await settle();
    expect(calls, ['Bài thử\n\n💬 Nhắn tin cho Page: https://m.me/111\n📱 Zalo: https://zalo.me/0899779488 | Chọn Page: Page A']);
    expect(find.text('Chưa cài Meta Business Suite'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle();
  });

  testWidgets('bài nhiều ảnh có nút: hỏi cách đăng; bài mới không nhớ Business Suite', (t) async {
    // postViaBs: công tắc bản cũ từng nhớ, nay bỏ qua.
    SharedPreferences.setMockInitialValues({'postViaBs': true, 'postDraft': 'Bài thử', 'postDraftMeta': '{"button":true}'});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('postbs'), old = client, calls = <String>[], feeds = <String>[];
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    const native = MethodChannel('quanlypage/update');
    m.setMockMethodCallHandler(native, (c) async {
      if (c.method != 'openIn' && c.method != 'shareTo') return null;
      calls.add(c.method);
      return 'ok';
    });
    client = MockClient((r) async {
      if (r.method == 'POST' && r.url.path.endsWith('/111/feed')) feeds.add(Uri.splitQueryString(r.body)['message'] ?? '');
      return r.url.host.contains('graph') ? http.Response('{"id":"111_1"}', 200) : http.Response('{}', 402);
    });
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

    await t.runAsync(() => writeDraftImages(dir, [Uint8List.fromList(px), Uint8List.fromList(px)]));
    await t.pumpWidget(const MaterialApp(home: PostScreen()));
    await settle();
    final post = find.text('Đăng ngay');
    await t.tap(post);
    await settle();
    expect(find.text('Bài nhiều ảnh không gắn được nút'), findsOneWidget);
    await t.tap(find.text('Huỷ'));
    await settle();
    expect(feeds, isEmpty);

    await t.tap(post);
    await settle();
    await t.tap(find.text('Qua Business Suite'));
    await settle();
    expect(calls, contains('shareTo'));
    expect(feeds, isEmpty);
    expect(find.text('Điền bài vào Business Suite'), findsOneWidget);
    await t.pump(const Duration(seconds: 10)); // thông báo che nút tự tắt
    await settle();
    final bsSwitch = find.widgetWithText(SwitchListTile, 'Đăng qua Business Suite');
    await t.scrollUntilVisible(bsSwitch, 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(bsSwitch);
    await settle();
    await t.tap(bsSwitch);
    await settle();

    await t.tap(post);
    await settle();
    await t.tap(find.text('Đăng thẳng kèm link'));
    await settle();
    expect(feeds.single, 'Bài thử\n\n💬 Nhắn tin cho Page: https://m.me/111\n📱 Zalo: https://zalo.me/0899779488');
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
