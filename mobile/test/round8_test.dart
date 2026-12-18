import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';

void main() {
  test('R5-12 parseAsk đọc trọn số có nhiều nhóm nghìn', () {
    expect(parseAsk(['2.500.000 view']).$2, 2500000);
    expect(parseAsk(['1.000.000 view']).$2, 1000000);
    expect(parseAsk(['view 1.200.000']).$2, 1200000);
    expect(parseAsk(['1.000 like']).$2, 1000);
    expect(parseAsk(['70k 1k follow']).$2, 1000);
    expect(parseAsk(['1,5k follow']).$2, 1500);
    expect(parseAsk(['10k like']).$2, 10000);
  });
}
