import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/bank.dart';
import 'package:quanlypage/pricelist.dart';

void main() {
  group('R5-01 bankAmount: số điện thoại +84 không phải số tiền', () {
    test('ví ghi số người gửi trước số tiền', () {
      expect(bankAmount('MoMo: Nhan tien tu +84901234567 so tien +50.000d ND DV28SGHQ'), 50000);
      expect(bankAmount('Tu +84 901 234 567: +30,000 VND DV28SGHQ'), 30000);
      expect(bankAmount('Tu +84-90-123-4567 +30,000 VND'), 30000);
    });
    test('chỉ có số điện thoại, không có số tiền có dấu + → không rõ số tiền', () {
      expect(bankAmount('Ban da chuyen 50.000d cho +84901234567 DV28SGHQ'), isNull);
      final q = <Map>[
        {'payCode': 'DV28SGHQ', 'state': 'quote', 'sell': 100000},
      ];
      expect(classifyBank('Nhan 30.000d tu +84901234567 ND DV28SGHQ', q).kind, 'out');
    });
    test('số tiền bắt đầu bằng 84 vẫn đọc đúng', () {
      expect(bankAmount('+84,000 VND'), 84000);
      expect(bankAmount('+84.000.000d'), 84000000);
      expect(bankAmount('PS:+845,000'), 845000);
      expect(bankAmount('+84.500.000 VND'), 84500000);
      expect(bankAmount('+84,000,000,000 VND'), 84000000000);
    });
  });

  test('R5-05 Dán bảng giá: giá có phần lẻ đọc như ô Sửa gói', () {
    final (l, bad) = parsePriceLines('Facebook | Like | VIP | 12,5\nFacebook | Like | thường | 60.000\nTikTok | Follow | - | 1.500.000 | 1000');
    expect(bad, isEmpty);
    expect(l[0]['unitPrice'], closeTo(0.0125, 1e-9));
    expect(l[1]['unitPrice'], 60);
    expect((l[2]['kind'], l[2]['price'], l[2]['qty']), ('fixed', 1500000, 1000));
  });
}
