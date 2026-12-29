// Điền bài vào Business Suite: một lần bấm chỉ mở một màn; chưa rõ Business Suite ở Page nào thì hỏi, còn lại vào thẳng khung soạn bài.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/crm.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/post.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('hỏi Page một lần rồi vào thẳng khung soạn bài', (t) async {
    SharedPreferences.setMockInitialValues({'postViaBs': true, 'postDraft': 'Bài thử'});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('postbs'), old = client, calls = <String>[];
    var installed = true;
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    const native = MethodChannel('quanlypage/update');
    m.setMockMethodCallHandler(native, (c) async {
      if (c.method != 'openIn' && c.method != 'shareTo') return null;
      calls.add(c.method == 'openIn' ? 'openIn ${Uri.parse(c.arguments['url']).queryParameters['asset_id']}' : 'shareTo');
      return installed ? 'ok' : 'missing';
    });
    client = MockClient((_) async => http.Response('{}', 402));
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', ''), FbPage('222', 'Page B', 'tk', '')];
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
    expect(calls, isEmpty); // chưa rõ Business Suite ở Page nào: hỏi
    await t.tap(find.text('Đổi Page'));
    await settle();
    await t.pump(const Duration(seconds: 5));
    expect(calls, ['openIn 111']); // không tự mở thêm màn nào khi app đã ở nền

    calls.clear();
    await t.tap(fill);
    await settle();
    expect(calls, ['shareTo']); // vào thẳng khung soạn bài

    // Mở hộp thư Page khác bằng Business Suite thì phải hỏi lại.
    await t.runAsync(() => openInApp('https://business.facebook.com/latest/inbox?asset_id=222', businessSuitePackage));
    calls.clear();
    await t.tap(fill);
    await settle();
    expect(calls, isEmpty);
    installed = false;
    await t.tap(find.text('Đúng rồi, soạn bài'));
    await settle();
    expect(calls, ['shareTo']);
    expect(find.text('Chưa cài Meta Business Suite'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
