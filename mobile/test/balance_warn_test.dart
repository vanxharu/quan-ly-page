import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';

void main() {
  test('shortBalanceNote: chỉ cảnh báo khi số dư thiếu, vẫn ghi rõ là đặt được', () {
    expect(shortBalanceNote(null, 12960), isNull); // chưa biết số dư
    expect(shortBalanceNote(50000, 12960), isNull);
    expect(shortBalanceNote(5000, 0), isNull);
    final w = shortBalanceNote(5000, 12960)!;
    expect(w, contains('thiếu'));
    expect(w, contains('Vẫn đặt được'));
    expect(balanceVnd(5000, 'VND'), 5000);
  });
}
