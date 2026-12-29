// Bấm tạo bài khi chọn "Khoá API" mà thiếu khoá: bảng cài đặt nói rõ thiếu gì; đổi sang Cloudflare rồi Lưu là đi tiếp.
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
  testWidgets('thiếu khoá OpenAI', (t) async {
    t.view
      ..physicalSize = const Size(1440, 3088)
      ..devicePixelRatio = 3.5;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'postDraft': 'Bài đang soạn', 'gptUseApi': true, 'cfImageOn': true, 'cfAccount': 'a' * 32});
    FlutterSecureStorage.setMockInitialValues({'cfToken': 'token_token_token_token'});
    final dir = Directory.systemTemp.createTempSync('gptset'), old = client;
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
    final why = find.textContaining('chưa có khoá OpenAI');
    await t.tap(find.text('Viết bài + ảnh bằng AI'));
    await settle();
    expect(find.text('Cài đặt AI'), findsOneWidget);
    expect(why.hitTestable(), findsOneWidget);
    await t.tap(find.text('Lưu')); // vẫn thiếu: không đóng bảng
    await settle();
    expect(why, findsOneWidget);

    Rect field(String l) => t.getRect(find.ancestor(of: find.text(l), matching: find.byType(TextField)));
    expect(field('Mô hình tạo ảnh').top - field('Mô hình viết bài').bottom, greaterThanOrEqualTo(12));

    await t.tap(find.text('Agnes')); // xem tab không đổi hãng đang dùng
    await settle();
    expect(find.text('Đang không dùng Agnes.'), findsOneWidget);
    expect(find.text('Account ID'), findsNothing);
    Future<void> choose(String label, String name) async {
      await t.tap(find.ancestor(of: find.text(label), matching: find.byType(DropdownButtonFormField<String>)));
      await settle();
      await t.tap(find.text(name).last);
      await settle();
    }

    await choose('Ai viết bài', 'Cloudflare'); // có mã Cloudflare: viết bài luôn, không cần ChatGPT
    await settle();
    expect(why, findsNothing);
    expect(find.text('Cloudflare đang được chọn để viết bài và vẽ ảnh.'), findsOneWidget);
    expect(find.text('Account ID'), findsOneWidget);
    await t.tap(find.text('FLUX.2 Klein 9B'));
    await settle();
    await t.tap(find.text('Leonardo Phoenix').last);
    await settle();
    expect(find.textContaining('khoảng 4 ảnh/ngày').hitTestable(), findsOneWidget);
    await choose('Ai vẽ ảnh', 'Agnes'); // chưa có mã Agnes: Lưu báo thiếu ở đúng tab
    await t.tap(find.text('Lưu'));
    await settle();
    expect(find.textContaining('cần mã API Agnes. Dán mã').hitTestable(), findsOneWidget);
    expect(find.text('Agnes đang được chọn để vẽ ảnh.'), findsOneWidget);
    await choose('Ai vẽ ảnh', 'Cloudflare');
    await t.tap(find.text('Lưu'));
    await settle();
    expect(find.text('Thay nội dung đang soạn?'), findsOneWidget); // tạo bài tiếp, không phải bấm lại
    final p = await SharedPreferences.getInstance();
    expect((p.getBool('cfTextOn'), p.getBool('gptUseApi'), p.getString('cfImageModel')), (true, false, '@cf/leonardo/phoenix-1.0'));
    await t.pumpWidget(const SizedBox());
  });
}
