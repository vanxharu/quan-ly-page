import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/activity.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/pageapi.dart';

void main() {
  group('attached_media', () {
    test('mỗi ảnh một attached_media[i] dạng JSON media_fbid, kèm message', () {
      final p = multiPhotoFeedParams(['11', '22', '33'], 'Chào');
      expect(p, {
        'message': 'Chào',
        'attached_media[0]': '{"media_fbid":"11"}',
        'attached_media[1]': '{"media_fbid":"22"}',
        'attached_media[2]': '{"media_fbid":"33"}',
      });
    });
    test('hẹn giờ: bài ẩn published=false, không dùng lịch hẹn Facebook', () {
      final at = DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000);
      final p = multiPhotoFeedParams(['1'], '', at: at);
      expect(p['published'], 'false');
      expect(p.containsKey('scheduled_publish_time'), isFalse);
    });
  });

  group('giới hạn 10 ảnh', () {
    test('thêm trong giới hạn: giữ hết, thứ tự cũ trước mới', () {
      final r = addLimited([1, 2], [3, 4]);
      expect(r.list, [1, 2, 3, 4]);
      expect(r.dropped, 0);
    });
    test('vượt 10: cắt còn 10, báo số ảnh bị bỏ', () {
      final r = addLimited(List.generate(8, (i) => i), List.generate(5, (i) => 100 + i));
      expect(r.list.length, maxPostImages);
      expect(r.list.last, 101);
      expect(r.dropped, 3);
    });
    test('đã đủ 10: không thêm được', () {
      final r = addLimited(List.generate(10, (i) => i), [99]);
      expect(r.list.length, 10);
      expect(r.dropped, 1);
    });
  });

  group('nháp ảnh', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('draft'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('nháp bản cũ (chỉ post-draft.img) vẫn đọc được thành 1 ảnh', () async {
      File('${dir.path}/post-draft.img').writeAsBytesSync([1, 2, 3]);
      final l = await readDraftImages(dir);
      expect(l.length, 1);
      expect(l.first, [1, 2, 3]);
    });
    test('ghi rồi đọc lại nhiều ảnh; ít ảnh hơn thì xoá tệp thừa', () async {
      await writeDraftImages(dir, [
        [1],
        [2],
        [3],
      ]);
      expect(draftImageName(0), 'post-draft.img');
      expect(File('${dir.path}/${draftImageName(2)}').existsSync(), isTrue);
      expect((await readDraftImages(dir)).map((b) => b.first), [1, 2, 3]);
      await writeDraftImages(dir, [
        [9],
      ]);
      expect(File('${dir.path}/${draftImageName(1)}').existsSync(), isFalse);
      expect((await readDraftImages(dir)).map((b) => b.first), [9]);
      await writeDraftImages(dir, []);
      expect(await readDraftImages(dir), isEmpty);
    });
    test('không có nháp: rỗng', () async => expect(await readDraftImages(dir), isEmpty));
  });

  group('đăng bài nhiều ảnh', () {
    final old = client;
    tearDown(() => client = old);

    test('tải từng ảnh published=false rồi tạo bài feed gắn các ảnh', () async {
      final calls = <String>[];
      Map<String, String>? feedBody;
      var n = 0;
      client = MockClient((r) async {
        calls.add(r.url.path);
        if (r.url.path.endsWith('/photos')) {
          expect(r.headers['content-type'], startsWith('multipart/form-data'));
          expect(r.body, contains('name="published"\r\n\r\nfalse'));
          return http.Response(jsonEncode({'id': 'm${++n}'}), 200);
        }
        feedBody = Uri.splitQueryString(r.body);
        return http.Response(jsonEncode({'id': 'P_99'}), 200);
      });
      final page = FbPage('P', 'Shop', 'tok', '');
      final imgs = [
        for (var i = 0; i < 3; i++) (bytes: Uint8List.fromList([i]), name: 'a$i.jpg'),
      ];
      final id = await publishMultiPhotoPost(page, 'Bài', imgs);
      expect(id, 'P_99');
      expect(calls, ['/v25.0/P/photos', '/v25.0/P/photos', '/v25.0/P/photos', '/v25.0/P/feed']);
      expect(feedBody!['attached_media[2]'], '{"media_fbid":"m3"}');
      expect(feedBody!['message'], 'Bài');
      expect(feedBody!.containsKey('published'), isFalse);
    });

    test('đăng tin ảnh: tải ảnh chưa đăng rồi photo_stories với photo_id', () async {
      final calls = <String>[];
      Map? story;
      client = MockClient((r) async {
        calls.add(r.url.path);
        if (r.url.path.endsWith('/photos')) return http.Response(jsonEncode({'id': 'ph1'}), 200);
        story = jsonDecode(r.body) as Map;
        return http.Response(jsonEncode({'success': true, 'post_id': 'P_7'}), 200);
      });
      expect(await publishPhotoStory(FbPage('P', 'Shop', 'tok', ''), [1, 2], 'a.jpg'), 'P_7');
      expect(calls, ['/v25.0/P/photos', '/v25.0/P/photo_stories']);
      expect(story, {'photo_id': 'ph1'});
    });

    test('hẹn giờ: ảnh tạm (temporary=true), bài published=false', () async {
      Map<String, String>? feedBody;
      client = MockClient((r) async {
        if (r.url.path.endsWith('/photos')) {
          expect(r.body, contains('name="temporary"\r\n\r\ntrue'));
          return http.Response(jsonEncode({'id': 'm'}), 200);
        }
        feedBody = Uri.splitQueryString(r.body);
        return http.Response(jsonEncode({'id': 'P_1'}), 200);
      });
      final at = DateTime.now().add(const Duration(hours: 2));
      await publishMultiPhotoPost(FbPage('P', 'Shop', 'tok', ''), 'x', [(bytes: Uint8List(1), name: 'a.jpg'), (bytes: Uint8List(1), name: 'b.jpg')], at: at);
      expect(feedBody!['published'], 'false');
      expect(feedBody!.containsKey('scheduled_publish_time'), isFalse);
    });

    test('lỗi tải ảnh: không tạo bài', () async {
      var feed = false;
      client = MockClient((r) async {
        if (r.url.path.endsWith('/feed')) feed = true;
        return http.Response(
          jsonEncode({
            'error': {'message': 'Bad photo', 'code': 100},
          }),
          400,
        );
      });
      await expectLater(publishMultiPhotoPost(FbPage('P', 'Shop', 'tok', ''), 'x', [(bytes: Uint8List(1), name: 'a.jpg')]), throwsA(isA<ApiError>()));
      expect(feed, isFalse);
    });
  });

  group('nhật ký bài', () {
    test('câu nhật ký: rút gọn chữ, số ảnh, giờ hẹn', () {
      expect(activityPostText('  Xin   chào\nbạn ', 0, null), 'Xin chào bạn');
      expect(activityPostText('', 3, null), '3 ảnh');
      expect(activityPostText('abc', 2, DateTime(2026, 12, 18, 9, 5)), 'abc · 2 ảnh · hẹn 09:05 18/12/2026');
      expect(activityPostText('x' * 100, 0, null, max: 10), '${'x' * 10}…');
    });
    test('có tên cho các loại thao tác bài', () {
      for (final k in ['post', 'schedule', 'post_edit', 'post_delete', 'post_time', 'post_now']) {
        expect(ActivityLog.kindLabel(k), isNot(k));
      }
    });
  });

  group('tổng quan', () {
    final now = DateTime(2026, 12, 17, 12);
    test('bài hẹn trong 24h tới', () {
      final s = buildStats(
        scheduledAt: [now.add(const Duration(hours: 1)), now.add(const Duration(hours: 23)), now.add(const Duration(hours: 30))],
        recent: const [],
        now: now,
      );
      expect(s.scheduled24h, 2);
    });
    test('dashTotals cộng các Page đã tải, đếm Page cần chú ý (gồm Page lỗi), bỏ Page lặp', () {
      final ok = PageStats(
        scheduledCount: 2,
        scheduled24h: 2,
        nextScheduled: now.add(const Duration(hours: 1)),
        lastPublished: now.subtract(const Duration(hours: 1)),
        comments24h: 5,
      );
      const stale = PageStats(scheduledCount: 0, comments24h: 1); // không có lịch, chưa đăng → cần chú ý
      final t = dashTotals(['a', 'b', 'c', 'a', 'd'], {'a': ok, 'b': stale}, {'c': Exception('x')}, now);
      expect(t.scheduled24h, 2);
      expect(t.comments24h, 6);
      expect(t.warnPages, 2); // b (cảnh báo) + c (lỗi); d đang tải không tính
      expect(t.loadedPages, 2);
    });
    test('đọc kết quả request gộp fields', () {
      final r = {
        'followers_count': 1234,
        'published_posts': {
          'data': [
            {
              'id': 'P_1',
              'message': 'Mới',
              'created_time': '2026-12-17T03:00:00+0000',
              'comments': {
                'data': [
                  {'created_time': '2026-12-17T04:00:00+0000'},
                  {'created_time': '2026-12-10T04:00:00+0000'},
                ],
              },
            },
          ],
        },
      };
      final s = parseCombinedStats(r, now, scheduled: [now.add(const Duration(hours: 3))]);
      expect(s.followers, 1234);
      expect(s.scheduledCount, 1);
      expect(s.scheduled24h, 1);
      expect(s.lastText, 'Mới');
      expect(s.comments24h, 1);
    });
    test('request gộp thiếu edge: không vỡ', () {
      final s = parseCombinedStats({'id': 'P'}, now);
      expect(s.scheduledCount, 0);
      expect(s.followers, isNull);
    });
  });
}
