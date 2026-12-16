import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/crm.dart';

void main() {
  test('tự gắn nhãn theo lời khách như PC', () {
    expect(detectAutoLabels(['Cho mình hỏi giá gói follow']), ['Hỏi giá']);
    expect(detectAutoLabels(['sđt em 0899 779 488 nhé']), ['Có SĐT']);
    expect(detectAutoLabels(['BẢNG GIÁ sao ạ', '0912345678']), ['Hỏi giá', 'Có SĐT']);
    expect(detectAutoLabels(['chào shop']), isEmpty);
    expect(detectAutoLabels([]), isEmpty);
  });

  test('dùng quy tắc riêng trong cài đặt Hộp thư của PC', () {
    final rules = [
      {
        'label': 'Muốn mua',
        'words': ['chốt', 'lấy gói'],
      },
    ];
    expect(detectAutoLabels(['ok chốt nhé'], rules), ['Muốn mua']);
    expect(detectAutoLabels(['giá bao nhiêu'], rules), isEmpty);
  });
}
