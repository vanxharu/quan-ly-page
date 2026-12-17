import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/bulkpost.dart';
import 'package:quanlypage/goldtime.dart';

void main() {
  final now = DateTime(2026, 12, 17, 18, 0);
  test('nextGoldenSlots skips past and too-close hours, rolls to next day', () {
    final s = nextGoldenSlots([7 * 60, 11 * 60 + 30, 19 * 60 + 30, 21 * 60], 4, now: now);
    expect(s, [DateTime(2026, 12, 17, 19, 30), DateTime(2026, 12, 17, 21), DateTime(2026, 12, 18, 7), DateTime(2026, 12, 18, 11, 30)]);
    // 19:30 còn dưới 15 phút: bỏ qua.
    expect(nextGoldenSlots([19 * 60 + 30], 1, now: DateTime(2026, 12, 17, 19, 20)).first, DateTime(2026, 12, 18, 19, 30));
  });
  test('normalizeHours sorts and dedupes', () {
    expect(normalizeHours([1260, 420, 1260, -5, 1500]), [420, 1260]);
    expect(hhmm(7 * 60 + 5), '07:05');
  });
  test('slotLabel', () {
    expect(slotLabel(DateTime(2026, 12, 17, 19, 30), now), 'Hôm nay 19:30');
    expect(slotLabel(DateTime(2026, 12, 18, 7), now), 'Mai 07:00');
    expect(slotLabel(DateTime(2026, 12, 20, 11, 30), now), 'CN 20/12 11:30');
  });
  test('goldenTimesFor: n-th post of each Page goes to n-th golden slot', () {
    final t = goldenTimesFor(['a', 'b', 'a', 'b', 'a'], [7 * 60, 19 * 60 + 30, 21 * 60], now: now);
    expect(t, [
      DateTime(2026, 12, 17, 19, 30),
      DateTime(2026, 12, 17, 19, 30),
      DateTime(2026, 12, 17, 21),
      DateTime(2026, 12, 17, 21),
      DateTime(2026, 12, 18, 7),
    ]);
  });
  test('bulkTopic cycles topics and asks for variety', () {
    expect(bulkTopic([], 0, 0, 1), '');
    expect(bulkTopic(['A', 'B'], 3, 0, 1), 'B');
    expect(bulkTopic(['A'], 1, 1, 2), startsWith('A. Đây là bài 2/2'));
    expect(bulkTopic([], 0, 0, 3), startsWith('Đây là bài 1/3'));
  });
}
