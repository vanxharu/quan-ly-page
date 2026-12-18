import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/crm.dart';

void main() {
  test('R5-10 sửa nhãn giữ nhãn PC vừa gắn', () {
    // Mở bảng lúc có [A, B]; trong lúc đó PC gắn C. Bạn bỏ B, thêm D.
    expect(applyLabelEdit(['A', 'B', 'C'], ['A', 'B'], ['A', 'D']), ['A', 'C', 'D']);
    expect(applyLabelEdit(['A'], ['A'], ['A']), ['A']);
  });
  test('R5-10 xoá ghi chú theo chữ + giờ, giữ ghi chú PC vừa thêm', () {
    final fresh = <Map>[
      {'text': 'a', 'at': 1},
      {'text': 'pc', 'at': 2},
      {'text': 'a', 'at': 1},
    ];
    expect(withoutNote(fresh, {'text': 'a', 'at': 1}), [
      {'text': 'pc', 'at': 2},
      {'text': 'a', 'at': 1},
    ]);
    expect(withoutNote(fresh, {'text': 'x', 'at': 9}).length, 3);
  });
}
