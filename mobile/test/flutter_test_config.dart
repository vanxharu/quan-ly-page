import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Bộ nhớ cài đặt giả cho mọi tệp test (tạo đơn giữ đơn chưa lưu được trong đó).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SharedPreferences.setMockInitialValues({});
  await testMain();
}
