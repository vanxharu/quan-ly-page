import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/pageapi.dart';

void main() {
  final page = FbPage('1', 'Shop', 'tok', '');
  final now = DateTime(2026, 12, 18, 18, 40);
  int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  test('ScheduledMemo.prune bỏ bài qua giờ hẹn hơn 1 ngày và mục thiếu mã', () {
    final l = [
      {'page': '1', 'id': 'a', 'at': sec(now.add(const Duration(hours: 1)))},
      {'page': '1', 'id': 'b', 'at': sec(now.subtract(const Duration(days: 2)))},
      {'page': '1', 'id': '', 'at': sec(now.add(const Duration(hours: 1)))},
    ];
    expect(ScheduledMemo.prune(l, now).map((e) => e['id']), ['a']);
  });

  test('rememberedScheduledPost: bài chưa đăng, giờ hẹn tương lai → hiện là bài hẹn', () {
    final p = rememberedScheduledPost(page, {
      'id': '1_9',
      'message': 'Bài hẹn',
      'is_published': false,
      'scheduled_publish_time': sec(DateTime(2026, 12, 18, 19)),
    }, now);
    expect(p, isNotNull);
    expect(p!.scheduled, isTrue);
    expect(p.at, DateTime(2026, 12, 18, 19));
  });

  test('rememberedScheduledPost: bài đã đăng hoặc quá giờ lâu → bỏ', () {
    expect(rememberedScheduledPost(page, {'id': '1_9', 'is_published': true, 'scheduled_publish_time': sec(DateTime(2026, 12, 19))}, now), isNull);
    expect(
      rememberedScheduledPost(page, {'id': '1_9', 'is_published': false, 'scheduled_publish_time': sec(DateTime(2026, 12, 18, 10))}, now),
      isNull,
    );
    expect(rememberedScheduledPost(page, {'id': '1_9', 'is_published': false}, now), isNull);
  });

  test('parseCombinedStats cộng bài hẹn đọc theo mã vào số liệu', () {
    final s = parseCombinedStats(
      {
        'scheduled_posts': {'data': []},
      },
      now,
      extraScheduled: [DateTime(2026, 12, 18, 19), DateTime(2026, 12, 19, 20, 45)],
    );
    expect(s.scheduledCount, 2);
    expect(s.scheduled24h, 1);
    expect(s.nextScheduled, DateTime(2026, 12, 18, 19));
  });
}
