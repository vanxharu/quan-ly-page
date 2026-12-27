// Bài đăng qua Business Suite vẫn nhận ra để bỏ nháp.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/post.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('aidraft');
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
  });

  test('bsPostMatch: bài đăng qua Business Suite (thêm dòng nhắn tin, sửa cuối bài) vẫn nhận ra', () {
    final since = DateTime.utc(2026, 12, 27, 10);
    const draft = '🚀 ĐĂNG BÀI ĐỀU ĐẶN NHƯNG FANPAGE VẪN ÍT TƯƠNG TÁC? CÓ THỂ BẠN ĐANG THIẾU MỘT ĐIỀU!\n\nNhiều người nghĩ rằng…';
    final posted = {'message': '🚀 ĐĂNG BÀI ĐỀU ĐẶN NHƯNG  FANPAGE VẪN ÍT TƯƠNG TÁC? CÓ THỂ BẠN ĐANG THIẾU MỘT ĐIỀU! (đã sửa)\nNhắn tin: m.me/1', 'created_time': '2026-12-27T10:05:00+0000'};
    expect(bsPostMatch([posted], draft, since), isTrue);
    expect(bsPostMatch([{...posted, 'created_time': '2026-12-26T10:05:00+0000'}], draft, since), isFalse); // bài cũ trùng chữ
    expect(bsPostMatch([{'message': 'Bài khác', 'created_time': '2026-12-27T10:05:00+0000'}], draft, since), isFalse);
    expect(bsPostMatch([posted], '', since), isFalse);
  });
}
