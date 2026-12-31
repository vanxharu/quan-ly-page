// Tạo lại riêng bài / riêng ảnh: chỉ phần đó đổi, lấy lại được bản cũ, lỗi thì giữ nguyên.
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
import 'package:quanlypage/gpt.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/pageapi.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
final _png2 = Uint8List.fromList([..._png, 0]); // ảnh khác, vẫn giải mã được

void main() {
  late Directory dir;
  late http.Client old, oldGpt;
  late List<Map> asked;
  var fail = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({'gptUseApi': true});
    FlutterSecureStorage.setMockInitialValues({'openaiKey': 'sk-test'});
    dir = Directory.systemTemp.createTempSync('redo');
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    old = client;
    oldGpt = gptClient;
    asked = [];
    fail = false;
    http.Response json(Object o, [int code = 200]) => http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});
    client = MockClient((_) async => json({'error': 'locked'}, 402));
    gptClient = MockClient((r) async {
      asked.add(jsonDecode(r.body) as Map);
      if (fail) return json({'error': {'message': 'Lỗi thử'}}, 400);
      return r.url.path.endsWith('/images/generations')
          ? json({'data': [{'b64_json': base64Encode(_png2)}]})
          : json({'choices': [{'message': {'content': 'Bài mới tinh'}}]});
    });
    session.token = 'x';
    session.allPages = session.pages = [FbPage('111', 'Page A', 'tk', ''), FbPage('222', 'Page B', 'tk', '')];
  });
  tearDown(() {
    client = old;
    gptClient = oldGpt;
    session.pages = [];
    session.token = null;
    serverLocked.value = false;
    dir.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester t, [bool Function()? until]) async {
    for (var i = 0; i < (until == null ? 12 : 300) && !(until?.call() ?? false); i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    if (until != null) expect(until(), isTrue);
  }

  bool sees(String s) => find.text(s).evaluate().isNotEmpty;
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await t.pump();
  }

  testWidgets('Tạo nhiều bài: chỉ đổi đúng bài được bấm, theo chủ đề cũ', (t) async {
    t.view.physicalSize = const Size(1800, 6000);
    addTearDown(t.view.reset);
    final draft = Directory('${dir.path}/bulk-draft');
    await t.runAsync(
      () => writeDraftDir(draft, [
        (page: '111', text: 'Bài một', image: _png, at: null, want: true, unsure: false, topic: 'giữ khách quen'),
        (page: '222', text: 'Bài hai', image: _png, at: null, want: true, unsure: false, topic: 'chốt đơn'),
      ]),
    );
    await t.pumpWidget(const MaterialApp(home: BulkPostScreen()));
    await settle(t, () => sees('Bài đã tạo (2)'));

    await tap(t, find.text('Tạo lại bài').last);
    await settle(t, () => sees('Bài mới tinh'));
    expect(jsonEncode(asked.single), allOf(contains('chốt đơn'), contains('Page B'), isNot(contains('giữ khách quen'))));
    expect(sees('Bài một'), isTrue);
    expect(sees('Bài hai'), isFalse);

    await settle(t);
    await t.tap(find.text('Lấy lại bài cũ'));
    await settle(t, () => sees('Bài hai'));

    await tap(t, find.text('Tạo lại ảnh').first);
    await settle(t, () => sees('Lấy lại ảnh cũ'));
    expect(asked.last['prompt'], contains('Bài một'));
    // Lưu nháp ghi tệp thật, nhanh chậm tuỳ máy: chờ tới khi đúng.
    Future<void> saved(List<Object> want) async {
      late List<Object> got;
      for (var i = 0; i < 100; i++) {
        await settle(t);
        got = [for (final r in (await t.runAsync(() => readDraftDir(draft)))!) (r.text, r.image!.length, r.topic)];
        if ('$got' == '$want') break;
      }
      expect(got, want);
    }

    await saved([('Bài một', _png2.length, 'giữ khách quen'), ('Bài hai', _png.length, 'chốt đơn')]);

    // Rời màn khi đang viết lại: bài mới vào nháp, không mất bài kia.
    await tap(t, find.text('Tạo lại bài').first);
    await t.pumpWidget(const SizedBox());
    await saved([('Bài mới tinh', _png2.length, 'giữ khách quen'), ('Bài hai', _png.length, 'chốt đơn')]);
  });

  testWidgets('Đăng bài: tạo lại ảnh chỉ thay ảnh đầu; lỗi thì giữ bài cũ', (t) async {
    t.view.physicalSize = const Size(1200, 5000);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'gptUseApi': true, 'postDraft': 'Bài đang soạn'});
    await t.runAsync(() => writeDraftImages(dir, [_png, _png]));
    await t.pumpWidget(const MaterialApp(home: PostScreen()));
    await settle(t, () => sees('Tạo lại ảnh đầu'));

    await tap(t, find.text('Tạo lại ảnh đầu'));
    await settle(t, () => sees('Lấy lại ảnh cũ'));
    await settle(t);
    expect([for (final b in (await t.runAsync(() => readDraftImages(dir)))!) b.length], [_png2.length, _png.length]);
    await t.tap(find.text('Lấy lại ảnh cũ'));
    await settle(t);
    expect([for (final b in (await t.runAsync(() => readDraftImages(dir)))!) b.length], [_png.length, _png.length]);

    Future<void> redoText() async {
      await tap(t, find.text('Tạo lại bài'));
      await settle(t, () => sees('Thay'));
      await t.tap(find.text('Thay'));
      await settle(t);
    }

    fail = true;
    await redoText();
    expect(sees('Bài đang soạn'), isTrue);
    expect(sees('Lấy lại bài cũ'), isFalse);
    fail = false;
    await redoText();
    expect(sees('Bài mới tinh'), isTrue);
    await t.tap(find.text('Lấy lại bài cũ'));
    await settle(t);
    expect(sees('Bài đang soạn'), isTrue);
  });
}
