import 'dart:async';

import 'package:quanlypage/api.dart';
import 'package:quanlypage/gptweb.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bộ nhớ cài đặt giả cho mọi tệp test (tạo đơn giữ đơn chưa lưu được trong đó).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SharedPreferences.setMockInitialValues({});
  freshClient = () => client; // lượt thử lại cũng dùng mạng giả của bài thử, không gọi ra mạng thật
  GptWebScreenBg.grace = Duration.zero; // tắt dịch vụ nền ngay, không để hẹn giờ chờ sót lại sau bài thử
  await testMain();
}
