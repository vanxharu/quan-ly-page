import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/posts.dart';

void main() {
  final page = FbPage('1', 'Shop', 'tok', '');
  test('PagePost reads published post with engagement', () {
    final p = PagePost.fromJson(page, {
      'id': '1_2',
      'message': 'Xin chào',
      'created_time': '2026-12-17T03:00:00+0000',
      'full_picture': 'https://x/img.jpg',
      'permalink_url': 'https://www.facebook.com/shop/posts/2',
      'reactions': {
        'data': [],
        'summary': {'total_count': 12},
      },
      'comments': {
        'data': [],
        'summary': {'total_count': 3},
      },
      'shares': {'count': 2},
    }, scheduled: false);
    expect(p.message, 'Xin chào');
    expect(p.reactions, 12);
    expect(p.comments, 3);
    expect(p.shares, 2);
    expect(p.link, 'https://www.facebook.com/shop/posts/2');
    expect(p.at.toUtc(), DateTime.utc(2026, 12, 17, 3));
  });
  test('PagePost reads scheduled time and falls back to post link', () {
    final p = PagePost.fromJson(page, {'id': '1_9', 'scheduled_publish_time': 1797483600}, scheduled: true);
    expect(p.at, DateTime.fromMillisecondsSinceEpoch(1797483600 * 1000));
    expect(p.link, 'https://www.facebook.com/1_9');
    expect(p.reactions, 0);
    expect(unixSeconds(p.at), 1797483600);
  });
  test('scheduleTimeError enforces Facebook window', () {
    final now = DateTime(2026, 12, 17, 10);
    expect(scheduleTimeError(now.add(const Duration(minutes: 5)), now), isNotNull);
    expect(scheduleTimeError(now.add(const Duration(hours: 1)), now), isNull);
    expect(scheduleTimeError(now.add(const Duration(days: 80)), now), isNotNull);
  });
  test('fmtWhen and untilLabel', () {
    final now = DateTime(2026, 12, 17, 10);
    expect(fmtWhen(DateTime(2026, 12, 18, 9, 5), now), 'T6 18/12 09:05');
    expect(fmtWhen(DateTime(2027, 1, 4, 20, 0), now), 'T2 4/1/2027 20:00');
    expect(untilLabel(now.add(const Duration(minutes: 25)), now), 'còn 25 phút');
    expect(untilLabel(now.add(const Duration(hours: 3)), now), 'còn 3 giờ');
    expect(untilLabel(now.add(const Duration(days: 2)), now), 'còn 2 ngày');
    expect(untilLabel(now.subtract(const Duration(minutes: 1)), now), 'quá giờ');
  });
  test('duplicates: same id is dropped, same text twice is flagged', () {
    final t = DateTime(2026, 12, 17, 13, 25);
    final other = FbPage('2', 'Shop', 'tok', '');
    final a = PagePost(page, '1_100', 'Bài A', '', '', t, false);
    final a2 = PagePost(page, '1_100', 'Bài A', '', '', t, false);
    final b = PagePost(page, '1_200', 'Bài A', '', '', t.add(const Duration(minutes: 1)), false);
    final c = PagePost(other, '2_300', 'Bài A', '', '', t, false);
    expect(uniquePosts([a, a2, b, c]).map((p) => p.id), ['1_100', '1_200', '2_300']);
    expect(likelyDuplicates([a, b, c]), {'1_100', '1_200'});
    expect(pageLabel(page, [page, other]), 'Shop · …1');
    expect(pageLabel(page, [page]), 'Shop');
    expect(shortPostId('123_9876543210'), '543210');
  });
  test('scheduleBreakdown splits Facebook schedule and bot-held posts per Page', () {
    final other = FbPage('2', 'VN Media', 'tok', '');
    final t = DateTime(2026, 12, 18, 7);
    final a = PagePost(page, '1_1', 'A', '', '', t, true);
    final b = PagePost(page, '1_2', 'B', '', '', t, true)..viaServer = true;
    final c = PagePost(other, '2_3', 'C', '', '', t, true);
    final r = scheduleBreakdown([a, b, c], [page, other]);
    expect(r.map((x) => (x.page.id, x.facebook, x.server)), [('1', 1, 1), ('2', 1, 0)]);
    // Page chưa có bài hẹn vẫn hiện, lên đầu.
    expect(scheduleBreakdown([c], [page, other]).map((x) => (x.page.id, x.facebook + x.server)), [('1', 0), ('2', 1)]);
  });

  test('compactCount and post insights', () {
    expect([compactCount(950), compactCount(1234), compactCount(25000), compactCount(2500000)], ['950', '1,2K', '25K', '2,5Tr']);
    final p = PagePost.fromJson(page, {
      'id': '1_9',
      'created_time': '2026-12-17T01:00:00+0000',
      'insights': {
        'data': [
          {
            'name': 'post_media_view',
            'values': [
              {'value': 1500},
            ],
          },
          {
            'name': 'post_total_media_view_unique',
            'values': [
              {'value': 900},
            ],
          },
        ],
      },
    }, scheduled: false);
    expect((p.views, p.reach), (1500, 900));
    expect(PagePost.fromJson(page, {'id': '1_8'}, scheduled: false).views, -1);
  });
}
