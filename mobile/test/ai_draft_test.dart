// Bài AI viết / ảnh AI tạo không mất khi thoát màn trước lúc đăng: Đăng 3 nền tảng giữ nháp (chữ, bình luận, ảnh, nơi đăng…).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/social.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('aidraft');
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
  });

  test('nháp Đăng 3 nền tảng: ghi / đọc lại cả ảnh, nháp rỗng thì xoá', () async {
    final img = Uint8List.fromList([0xFF, 0xD8, 0xFF, 1, 2]);
    await writeSocialDraft({'text': 'Bài AI', 'comments': ['c1'], 'images': true}, [img]);
    final d = await readSocialDraft();
    expect(d['text'], 'Bài AI');
    expect(d['comments'], ['c1']);
    expect(await File('${(await socialDraftDir()).path}/post-draft.img').readAsBytes(), img);
    expect(socialDraftEmpty({'comments': ['bình luận mặc định']}), isTrue);
    await writeSocialDraft({}, null);
    expect(await readSocialDraft(), isEmpty);
    expect(await (await socialDraftDir()).exists(), isFalse);
  });

  testWidgets('thoát Đăng 3 nền tảng rồi mở lại: bài vẫn còn', (t) async {
    // Lưu / đọc nháp đụng tệp thật: để thời gian thật trôi rồi chạy tiếp phần còn lại, vài lượt.
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await t.pump(const Duration(milliseconds: 700));
      }
    }

    Widget app() => const MaterialApp(home: SocialScreen());
    await t.pumpWidget(app());
    await settle();
    await t.enterText(find.widgetWithText(TextField, 'Nội dung bài (AI điền vào đây, sửa thoải mái)'), 'Bài ChatGPT vừa viết');
    await t.pumpWidget(const MaterialApp(home: SizedBox())); // rời màn (dispose lưu nháp)
    await settle();
    expect((await t.runAsync(readSocialDraft))!['text'], 'Bài ChatGPT vừa viết');
    await t.pumpWidget(app());
    await settle();
    expect(find.text('Bài ChatGPT vừa viết'), findsOneWidget);
  });
}
