import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/automation.dart';

void main() {
  test('autoLogLine: nhật ký máy chủ viết thành câu dễ đọc', () {
    expect(autoLogLine({'kind': 'keyword', 'detail': {'rule': 'giá', 'text': 'giá sao shop'}}).$3, 'Bot trả lời từ khoá "giá"');
    final c = autoLogLine({
      'kind': 'comment',
      'detail': {'name': 'Lan', 'text': 'inbox', 'done': ['ẩn', 'thích', 'trả lời lỗi: hết hạn']},
    });
    expect(c.$3, 'Ẩn, thích bình luận của Lan');
    expect(c.$4, 'inbox\ntrả lời lỗi: hết hạn');
    expect(autoLogLine({'kind': 'comment', 'detail': {'done': []}}).$3, 'Xử lý bình luận');
    expect(autoLogLine({'kind': 'order', 'detail': {'name': 'An', 'phone': '09'}}).$4, 'An · 09');
    expect(autoLogLine({'kind': 'error', 'detail': {'message': 'x'}}).$3, 'Lỗi tự động');
  });
}
