// Tạo nhiều bài › Đăng ngay: bài lên luôn dù máy chủ bot khoá và chưa có giờ hẹn; bài lỗi ở lại, bấm lại không đăng trùng bài đã lên.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bulkpost.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/taskbar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('đăng ngay cả loạt, bài lỗi đăng lại được', (t) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('bulk');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final old = client, posts = <String>[], servers = <String>[];
    var failB = true;
    http.Response json(Object o, [int code = 200]) => http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});
    client = MockClient((r) async {
      if (r.url.host.contains('supabase')) {
        servers.add(r.body);
        return json({'error': 'locked'}, 402);
      }
      if (r.method == 'POST' && r.url.path.endsWith('/feed')) {
        final page = r.url.path.contains('111') ? 'A' : 'B';
        if (page == 'B' && failB) {
          return json({
            'error': {'message': 'Lỗi thử', 'code': 1},
          }, 400);
        }
        expect(r.body, isNot(contains('published')));
        posts.add(page);
        return json({'id': '${page}_1'});
      }
      return json({'data': []});
    });
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', ''), FbPage('222', 'Page B', 'tk', '')];
    serverLocked.value = true;
    addTearDown(() {
      client = old;
      session.pages = [];
      session.token = null;
      serverLocked.value = false;
      AppTask.list.value = const [];
      dir.deleteSync(recursive: true);
    });
    // Lưu nháp là ghi tệp thật, nhanh chậm tuỳ máy: chờ tới khi thấy [until].
    Future<void> settle([Finder? until]) async {
      for (var i = 0; i < (until == null ? 12 : 600) && !(until?.evaluate().isNotEmpty ?? false); i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.runAsync(
      () => writeDraftDir(Directory('${dir.path}/bulk-draft'), [
        (page: '111', text: 'Bài một', image: null, at: null, want: false, unsure: false, topic: ''),
        (page: '222', text: 'Bài hai', image: null, at: null, want: false, unsure: false, topic: ''),
      ]),
    );
    var instant = false;
    await t.pumpWidget(MaterialApp(home: BulkPostScreen(onInstant: () => instant = true)));
    await settle(find.text('Bài đã tạo (2)'));

    Future<void> send(int n, String title) async {
      final b = find.text('Đăng ngay ($n bài)');
      await t.scrollUntilVisible(b, 300, scrollable: find.byType(Scrollable).first);
      await t.pump();
      await t.tap(b);
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Đăng ngay'));
      await settle(find.text(title));
      await settle();
    }

    await t.scrollUntilVisible(find.byType(SwitchListTile).last, 300, scrollable: find.byType(Scrollable).first);
    await t.scrollUntilVisible(find.text('Đăng ngay (2 bài)'), 300, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('Gắn nút "Gửi tin nhắn"'));
    await t.pump();
    await send(2, 'Đăng được 1/2 bài');
    expect(instant, isTrue);
    expect(posts, ['A']);
    expect(find.text('Đăng được 1/2 bài'), findsOneWidget);
    await t.tap(find.text('Đóng'));
    await settle();

    failB = false;
    await send(1, 'Đã đăng 1 bài');
    expect(posts, ['A', 'B']);
    expect(find.text('Đã đăng 1 bài'), findsOneWidget);
    expect(servers.where((b) => b.contains('post_schedule') && b.contains('"add"')), isEmpty);
    await t.tap(find.text('Đóng'));
    await settle();
    expect(find.text('Bài đã tạo (0)'), findsOneWidget);
  });
}
