import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bscal.dart';
import 'package:quanlypage/posts.dart';

void main() {
  final now = DateTime(2026, 12, 18, 18, 40);
  int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  test('findScheduledInJson lấy bài có giờ hẹn tương lai, bỏ bài đã qua, giờ mili giây cũng đọc được', () {
    final j = {
      'data': {
        'page': {
          'scheduled': {
            'edges': [
              {
                'node': {
                  'id': '111',
                  'scheduled_publish_time': sec(DateTime(2026, 12, 18, 19)),
                  'message': {'text': 'Bài 19h'},
                },
              },
              {
                'node': {'post_id': '222', 'scheduledPublishTime': sec(DateTime(2026, 12, 19, 20, 45)) * 1000},
              },
              {
                'node': {'id': '333', 'publish_time': sec(DateTime(2026, 12, 17, 13))},
              }, // đã đăng
              {
                'node': {'id': '444', 'created_time': sec(DateTime(2026, 12, 20))},
              }, // không phải giờ hẹn
            ],
          },
        },
      },
    };
    final r = findScheduledInJson(j, now);
    expect(r.map((p) => p.id), ['111', '222']);
    expect(r.first.text, 'Bài 19h');
    expect(r.last.at, DateTime(2026, 12, 19, 20, 45));
  });

  test('findScheduledInJson: mục không mã trùng giờ với mục có mã thì bỏ', () {
    final t = sec(DateTime(2026, 12, 18, 19));
    final r = findScheduledInJson([
      {'id': '1', 'scheduled_time': t},
      {'scheduled_time': t},
    ], now);
    expect(r.length, 1);
  });

  test('decodeFbPayload bỏ tiền tố for (;;); và đọc nhiều dòng JSON', () {
    expect(decodeFbPayload('for (;;);{"a":1}'), [
      {'a': 1},
    ]);
    expect(decodeFbPayload('{"a":1}\n{"b":2}\nrác'), [
      {'a': 1},
      {'b': 2},
    ]);
  });

  test('BsCache.upcoming chỉ lấy bài tương lai, bỏ lần đọc quá 3 ngày', () {
    final posts = <BsPost>[(id: '1', at: DateTime(2026, 12, 18, 19), text: ''), (id: '2', at: DateTime(2026, 12, 18, 10), text: '')];
    final all = {
      'p': (readAt: now.subtract(const Duration(hours: 1)), posts: posts),
      'old': (readAt: now.subtract(const Duration(days: 4)), posts: posts),
    };
    expect(BsCache.upcoming(all, 'p', now).map((p) => p.id), ['1']);
    expect(BsCache.upcoming(all, 'old', now), isEmpty);
    expect(BsCache.upcoming(all, 'x', now), isEmpty);
  });

  test('scheduleBreakdown: Page chỉ có bài Business Suite không còn bị coi là chưa có bài', () {
    final a = FbPage('1', 'A', 'tok', ''), b = FbPage('2', 'B', 'tok', '');
    final r = scheduleBreakdown([], [a, b], bs: {'2': 2});
    expect(r.map((x) => (x.page.id, x.bs)), [('1', 0), ('2', 2)]);
  });
}
