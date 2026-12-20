import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/insights.dart';

void main() {
  test('periodChange cộng kỳ này và kỳ trước, tính %', () {
    final c = periodChange([1, 2, 3, 4, 5, 6], 3);
    expect((c.cur, c.prev), (15, 6));
    expect(c.pct, closeTo(150, 0.01));
    expect(periodChange([0, 0, 5], 1).pct, isNull); // kỳ trước = 0
    expect(periodChange([7], 3).cur, 7); // thiếu ngày không lỗi
  });

  test('người theo dõi là tổng tích luỹ: lấy chênh lệch', () {
    final c = periodChange([100, 101, 103, 103, 106, 110], 3, total: true);
    expect((c.cur, c.prev), (7, 3));
  });

  test('uniqueChange lấy giá trị cuối và n ngày trước', () {
    final c = uniqueChange([40, 30, 34, 25], 3);
    expect((c.cur, c.prev), (25, 40));
    expect(c.pct, closeTo(-37.5, 0.01));
  });

  test('insightSeries đọc số và bảng click liên kết', () {
    final r = {
      'data': [
        {
          'values': [
            {'value': 3},
            {
              'value': {'link clicks': 2, 'other clicks': 9},
            },
          ],
        },
      ],
    };
    expect(insightSeries('page_consumptions_by_consumption_type', r), [3, 2]);
    expect(insightSeries('page_media_view', r), [3, 11]);
    expect(insightSeries('page_media_view', {}), isEmpty);
  });

  test('weekStart là thứ Hai 0 giờ', () {
    expect(weekStart(DateTime(2026, 12, 20, 15)), DateTime(2026, 12, 14)); // CN
    expect(weekStart(DateTime(2026, 12, 14, 1)), DateTime(2026, 12, 14));
  });

  test('responseRate, daysLeftInWeek, weeklyTarget', () {
    expect(responseRate([2, 0, 4], [1, 0, 3], 0, 3), closeTo(66.67, 0.01));
    expect(responseRate([0, 0], [0, 0], 0, 2), isNull);
    expect(responseRate([1, 1], [1], 0, 5), 50);
    expect(daysLeftInWeek(DateTime(2026, 12, 21)), 7); // thứ Hai
    expect(daysLeftInWeek(DateTime(2026, 12, 20)), 1); // Chủ nhật
    expect(weeklyTarget(6), 4);
    expect(weeklyTarget(4), 3);
    expect(weeklyTarget(1), 1);
  });
}
