import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quanlypage/api.dart';
import 'package:quanlypage/pageapi.dart';

RecentPost post(DateTime at, [List<DateTime> comments = const [], String text = '']) => (id: 'p', text: text, at: at, commentTimes: comments);

void main() {
  final now = DateTime(2026, 12, 17, 12);

  group('buildStats', () {
    test('đếm bài hẹn, chọn bài kế tiếp ở tương lai', () {
      final s = buildStats(
        scheduledAt: [now.add(const Duration(hours: 30)), now.subtract(const Duration(minutes: 5)), now.add(const Duration(hours: 2))],
        recent: const [],
        now: now,
      );
      expect(s.scheduledCount, 3);
      expect(s.nextScheduled, now.add(const Duration(hours: 2)));
      expect(s.lastPublished, isNull);
      expect(s.comments24h, 0);
    });
    test('bài gần nhất và bình luận trong 24h', () {
      final s = buildStats(
        scheduledAt: const [],
        recent: [
          post(now.subtract(const Duration(days: 2)), [now.subtract(const Duration(hours: 1)), now.subtract(const Duration(hours: 30))], 'cũ'),
          post(now.subtract(const Duration(hours: 5)), [now.subtract(const Duration(hours: 4)), now.subtract(const Duration(hours: 23))], 'mới'),
        ],
        followers: 1200,
        now: now,
      );
      expect(s.lastPublished, now.subtract(const Duration(hours: 5)));
      expect(s.lastText, 'mới');
      expect(s.comments24h, 3);
      expect(s.followers, 1200);
      expect(s.nextScheduled, isNull);
    });
  });

  group('pageAlerts', () {
    test('Page ổn: có bài hẹn trong 24h, mới đăng', () {
      final s = PageStats(scheduledCount: 1, nextScheduled: now.add(const Duration(hours: 3)), lastPublished: now.subtract(const Duration(days: 1)));
      expect(pageAlerts(s, null, now), isEmpty);
    });
    test('không có bài hẹn trong 24h tới và 3 ngày chưa đăng', () {
      final s = PageStats(scheduledCount: 1, nextScheduled: now.add(const Duration(hours: 25)), lastPublished: now.subtract(const Duration(days: 3)));
      final a = pageAlerts(s, null, now);
      expect(a.map((e) => e.kind), [AlertKind.noSchedule, AlertKind.stale]);
      expect(a.last.text, contains('3 ngày'));
      expect(a.any((e) => e.severe), isFalse);
    });
    test('bài hẹn máy chủ đăng lỗi là cảnh báo nặng', () {
      final s = PageStats(scheduledCount: 1, nextScheduled: now.add(const Duration(hours: 3)), lastPublished: now.subtract(const Duration(days: 1)), scheduleErrors: 2);
      final a = pageAlerts(s, null, now).single;
      expect(a.kind, AlertKind.error);
      expect(a.severe, isTrue);
      expect(a.text, startsWith('2 bài hẹn giờ đăng lỗi'));
    });
    test('chưa có bài nào', () {
      final a = pageAlerts(const PageStats(scheduledCount: 0), null, now);
      expect(a.map((e) => e.kind), [AlertKind.noSchedule, AlertKind.stale]);
    });
    test('lỗi token được nhận ra, che token trong lỗi khác', () {
      expect(pageAlerts(null, ApiError('Error validating access token', 190), now).single.kind, AlertKind.token);
      expect(pageAlerts(null, ApiError('Session has expired'), now).single.kind, AlertKind.token);
      final a = pageAlerts(null, Exception('bad https://x/?access_token=EAAB123&x=1'), now).single;
      expect(a.kind, AlertKind.error);
      expect(a.severe, isTrue);
      expect(a.text, isNot(contains('EAAB123')));
    });
    test('đang tải (chưa có số liệu, chưa lỗi) thì không cảnh báo', () {
      expect(pageAlerts(null, null, now), isEmpty);
    });
  });

  group('cleanErr', () {
    test('xoá access_token', () {
      expect(cleanErr(Exception('GET /me?access_token=abc.def&x=1 failed')), isNot(contains('abc.def')));
      expect(cleanErr(ApiError('access_token=SECRET')), 'access_token=***');
    });
    test('lỗi mạng thành câu dễ hiểu', () {
      expect(cleanErr(const SocketException('Failed host lookup')), 'Mất kết nối mạng, thử lại.');
      expect(cleanErr(http.ClientException('x')), 'Mất kết nối mạng, thử lại.');
      expect(cleanErr(TimeoutException('t')), 'Mất kết nối mạng, thử lại.');
    });
  });

  test('agoLabel', () {
    expect(agoLabel(now.subtract(const Duration(seconds: 20)), now), 'vừa xong');
    expect(agoLabel(now.subtract(const Duration(minutes: 25)), now), '25 phút trước');
    expect(agoLabel(now.subtract(const Duration(hours: 3)), now), '3 giờ trước');
    expect(agoLabel(now.subtract(const Duration(days: 2)), now), '2 ngày trước');
    expect(agoLabel(DateTime(2026, 11, 1), now), 'ngày 1/11');
    expect(agoLabel(DateTime(2025, 11, 1), now), 'ngày 1/11/2025');
  });

  test('parseRecentPosts đọc giờ bình luận, bỏ dữ liệu lạ', () {
    final l = parseRecentPosts({
      'data': [
        {
          'id': '1_2',
          'message': 'Xin chào',
          'created_time': '2026-12-17T03:00:00+0000',
          'comments': {
            'data': [
              {'created_time': '2026-12-17T04:00:00+0000'},
              {'created_time': 'hỏng'},
              'lạ',
            ],
          },
        },
        {'id': '1_3'},
        'lạ',
      ],
    });
    expect(l.length, 2);
    expect(l.first.commentTimes.single.toUtc(), DateTime.utc(2026, 12, 17, 4));
    expect(l.first.at.toUtc(), DateTime.utc(2026, 12, 17, 3));
    expect(l.last.commentTimes, isEmpty);
    expect(l.last.text, '');
  });

  test('runLimited không chạy quá giới hạn cùng lúc, chạy đủ mọi phần tử', () async {
    var running = 0, peak = 0;
    final done = <int>[];
    await runLimited(List.generate(10, (i) => i), 3, (i) async {
      running++;
      if (running > peak) peak = running;
      await Future<void>.delayed(Duration(milliseconds: 5 + i % 3));
      done.add(i);
      running--;
    });
    expect(peak, 3);
    expect(done..sort(), List.generate(10, (i) => i));
  });
}
