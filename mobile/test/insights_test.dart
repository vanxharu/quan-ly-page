import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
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

  test('weekStart là Chủ nhật 0 giờ (như Business Suite)', () {
    expect(weekStart(DateTime(2026, 12, 20, 15)), DateTime(2026, 12, 20)); // CN
    expect(weekStart(DateTime(2026, 12, 21, 9)), DateTime(2026, 12, 20)); // T2
    expect(weekStart(DateTime(2026, 12, 26, 23)), DateTime(2026, 12, 20)); // T7
  });

  test('responseRate, daysLeftInWeek, weeklyTarget', () {
    expect(responseRate([2, 0, 4], [1, 0, 3], 0, 3), closeTo(66.67, 0.01));
    expect(responseRate([0, 0], [0, 0], 0, 2), isNull);
    expect(responseRate([1, 1], [1], 0, 5), 50);
    expect(daysLeftInWeek(DateTime(2026, 12, 21)), 6); // thứ Hai: "Còn 6 ngày" như Business Suite
    expect(daysLeftInWeek(DateTime(2026, 12, 20)), 7); // Chủ nhật
    expect(daysLeftInWeek(DateTime(2026, 12, 26)), 1); // thứ Bảy
    expect(weeklyTarget(6), 4);
    expect(weeklyTarget(4), 3);
    expect(weeklyTarget(1), 1);
  });

  group('Kế hoạch hàng tuần', () {
    final page = FbPage('P', 'Shop', 't', '');
    PagePost post(DateTime t) => PagePost(page, 'P_${t.millisecondsSinceEpoch}', 'x', '', '', t, false);
    final from = DateTime(2026, 12, 20);
    test('đếm trong tuần, không tính tuần trước; số không đọc được thì known = false', () {
      final t = weekTasks(
        from: from,
        posts: [post(DateTime(2026, 12, 19, 23)), post(DateTime(2026, 12, 20, 8)), post(DateTime(2026, 12, 21, 9))],
        stories: [DateTime(2026, 12, 13)],
        instagram: false,
        reply: (known: true, rate: null),
        visited: true,
      );
      expect(t.map((x) => x.id), ['ad', 'post', 'story', 'ig', 'reply', 'visit']);
      expect(t[1].goal, 0);
      expect(t[1].note, startsWith('Đã đăng 2 bài'));
      expect([for (final x in t) (x.done, x.known, taskDone(x))], [
        (0, false, false), // quảng cáo: không đọc được
        (2, true, false), // đăng bài: mục tiêu do Facebook giao, app không đọc được nên không tính xong
        (0, true, false),
        (0, true, false),
        (1, true, true), // không có cuộc trò chuyện nào: coi như đạt
        (1, true, true),
      ]);
    });
    test('weekReply lấy đúng 7 ngày của tuần trong mảng msg_insights', () {
      final msg = {
        'days': ['2026-12-19', '2026-12-20', '2026-12-21', '2026-12-27'],
        'started': [5, 2, 2, 9],
        'replied': [0, 2, 1, 0],
      };
      expect(weekReply(msg, from).rate, 75);
      expect(weekReply(null, from).known, isFalse);
      expect(weekReply(msg, DateTime(2027, 1, 3)).known, isFalse);
    });
  });
}
