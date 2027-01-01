// Tab Đơn hàng kiểu "Theo ngày": ô tiền theo khoảng và tổng mỗi ngày.
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';

void main() {
  final now = DateTime(2027, 1, 1, 12);
  int at(DateTime d) => d.millisecondsSinceEpoch;
  final orders = <Map>[
    {'at': at(DateTime(2027, 1, 1, 9)), 'sell': 100000, 'items': [{'cost': 20, 'qty': 1000}]},
    {'at': at(DateTime(2027, 1, 1, 8)), 'sell': 50000, 'status': 'cancelled'},
    {'at': at(DateTime(2027, 1, 1, 7)), 'sell': 0, 'own': true, 'items': [{'cost': 1, 'qty': 499}]},
    {'at': at(DateTime(2026, 12, 31, 20)), 'sell': 200000, 'items': [{'cost': 80, 'qty': 1000}]},
  ];

  test('tổng mỗi ngày: đếm mọi đơn, doanh thu bỏ đơn huỷ và đơn tài sản của mình', () {
    expect(dayGroups(orders, now), {'Hôm nay': (3, 100000), 'Hôm qua': (1, 200000)});
  });

  test('ô tiền: số đơn, tiền bán, tiền gốc từ mốc', () {
    expect(orderSums(orders, at(DateTime(2027, 1, 1))), (1, 100000, 20000));
    expect(orderSums(orders, at(DateTime(2026, 12, 26))), (2, 300000, 100000));
  });
}
