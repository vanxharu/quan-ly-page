import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/gptweb.dart';

// Dịch vụ nền tạo bài: ChatGPT viết xong rồi vẽ ảnh ngay thì dùng tiếp dịch vụ đang chạy, không tắt rồi bật lại.
void main() {
  testWidgets('tắt dịch vụ nền muộn vài giây, bước sau bật lại thì dùng tiếp', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('quanlypage/update'), (c) async {
      calls.add(c.method == 'bgStop' ? 'bgStop:${(c.arguments as Map)['done']}' : c.method);
      return true;
    });
    GptWebScreenBg.grace = const Duration(seconds: 5);
    addTearDown(() => GptWebScreenBg.grace = Duration.zero);

    await GptWebScreenBg.start('Đang viết bài…');
    await GptWebScreenBg.stop('Đã viết xong bài.');
    await tester.pump(const Duration(seconds: 1));
    await GptWebScreenBg.start('Đang tạo ảnh…'); // bước vẽ ảnh: huỷ lần tắt đang chờ
    await tester.pump(const Duration(seconds: 10));
    expect(calls, ['bgStart', 'bgStart']);

    await GptWebScreenBg.stop('Đã tạo xong ảnh.');
    await tester.pump(const Duration(seconds: 4));
    expect(calls.length, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(calls.last, 'bgStop:Đã tạo xong ảnh.');
  });
}
