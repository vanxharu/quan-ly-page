import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/dashboard.dart';

void main() {
  final days = ['2026-12-11', '2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16', '2026-12-17'];
  Map page(int k) => {
    'inbound': 7 * k,
    'outbound': 14 * k,
    'customers': 3 * k,
    'daily': {'inbound': List.filled(7, k), 'outbound': List.filled(7, 2 * k), 'customers': List.filled(7, 1)},
    'hours': List.generate(24, (h) => h == 20 ? 7 * k : 0),
  };

  test('chỉ tính Page đang quản lý: tổng, cột theo ngày, giờ đông khách', () {
    final r = MsgReport.fromJson({'days': days, 'pages': {'a': page(1), 'b': page(2), 'x': page(100)}, 'hours': List.filled(24, 999)}, ['a', 'b']);
    expect(r.pages.keys, unorderedEquals(['a', 'b']));
    expect(r.total(Metric.inbound), 21);
    expect(r.total(Metric.outbound), 42);
    expect(r.hasDaily, isTrue);
    expect(r.daySum(Metric.inbound), List.filled(7, 3));
    expect(r.hours[20], 21);
    expect(r.hours.fold(0, (a, b) => a + b), 21);
  });

  test('máy chủ cũ (không theo ngày, không giờ từng Page): vẫn có tổng và giờ chung', () {
    final r = MsgReport.fromJson({
      'pages': {
        'a': {'inbound': 5, 'outbound': 2, 'customers': 1},
      },
      'hours': List.generate(24, (h) => h),
    }, ['a']);
    expect(r.total(Metric.inbound), 5);
    expect(r.hasDaily, isFalse);
    expect(r.hours[23], 23);
  });

  test('máy chủ trả giờ rỗng khi chưa có Page: đủ 24 giờ bằng 0', () {
    final r = MsgReport.fromJson({'pages': {}, 'hours': []}, ['a']);
    expect(r.hours, List.filled(24, 0));
    expect(r.total(Metric.customers), 0);
  });

  test('nhãn ngày', () {
    expect(dayLabel('2026-12-17'), ('T5', '17/12'));
    expect(dayLabel('2026-12-20'), ('CN', '20/12'));
  });

  testWidgets('vẽ biểu đồ cột chồng và đường xu hướng không lỗi (kể cả toàn số 0)', (t) async {
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            SizedBox(width: 300, height: 150, child: CustomPaint(painter: StackedBarsPainter([[1, 2], [0, 0], [5, 3]], [pageColor(0), pageColor(1)]))),
            SizedBox(width: 300, height: 150, child: CustomPaint(painter: StackedBarsPainter([[0], [0]], [pageColor(0)]))),
            SizedBox(width: 96, height: 34, child: CustomPaint(painter: SparklinePainter([0, 0, 0], pageColor(0)))),
            SizedBox(width: 96, height: 34, child: CustomPaint(painter: SparklinePainter([3, 1, 4, 1, 5, 9, 2], pageColor(1)))),
          ],
        ),
      ),
    );
    expect(t.takeException(), isNull);
  });
}
