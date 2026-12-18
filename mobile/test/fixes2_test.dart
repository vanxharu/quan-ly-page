import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/goldtime.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

http.Response _ok(Object j) => http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final page = FbPage('P1', 'Shop', 'tok', '');

  // ── QA-012: bình luận phân trang có giới hạn ──
  group('loadComments paging', () {
    final now = DateTime.utc(2026, 12, 17, 12);
    Map cm(String id) => {'id': id, 'message': 'm$id', 'from': {'id': 'U$id', 'name': 'K'}, 'created_time': '2026-12-17T10:00:00+0000'};
    Map feed(Map<String, String?> next) => {
      'data': [
        {
          'id': 'post_new',
          'created_time': '2026-12-16T10:00:00+0000',
          'comments': {
            'data': [cm('a1')],
            'paging': {if (next['new'] != null) 'next': next['new']},
          },
        },
        {
          'id': 'post_old',
          'created_time': '2026-11-01T10:00:00+0000',
          'comments': {
            'data': [cm('b1')],
            'paging': {'next': 'https://graph.facebook.com/old2'},
          },
        },
        {
          'id': 'post_new2',
          'created_time': '2026-12-15T10:00:00+0000',
          'comments': {
            'data': [cm('c1')],
            'paging': {'next': 'https://graph.facebook.com/c2'},
          },
        },
      ],
    };

    test('đọc thêm tối đa 3 trang cho bài 7 ngày gần đây, bài cũ không đọc thêm', () async {
      final asked = <String>[];
      client = MockClient((r) async {
        asked.add(r.url.path);
        if (r.url.path.endsWith('/P1/feed')) return _ok(feed({'new': 'https://graph.facebook.com/a2'}));
        switch (r.url.path) {
          case '/a2':
            return _ok({
              'data': [cm('a2')],
              'paging': {'next': 'https://graph.facebook.com/a3'},
            });
          case '/a3':
            return _ok({
              'data': [cm('a3')],
              'paging': {'next': 'https://graph.facebook.com/a4'},
            });
          case '/c2':
            return _ok({'data': [cm('c2')]});
        }
        return _ok({'data': [cm('zz')]});
      });
      final out = await loadComments(page, now: now);
      expect(out.map((c) => c.id), ['a1', 'a2', 'a3', 'b1', 'c1', 'c2']);
      expect(asked.where((p) => !p.endsWith('/feed')), ['/a2', '/a3', '/c2']); // không /a4 (quá 3 trang), không /old2
    });

    test('gặp lỗi giới hạn tần suất thì ngừng đọc thêm, giữ phần đã có', () async {
      final asked = <String>[];
      client = MockClient((r) async {
        asked.add(r.url.path);
        if (r.url.path.endsWith('/feed')) return _ok(feed({'new': 'https://graph.facebook.com/a2'}));
        return _ok({
          'error': {'code': 4, 'message': 'Application request limit reached'},
        });
      });
      final out = await loadComments(page, now: now);
      expect(out.map((c) => c.id), ['a1', 'b1', 'c1']);
      expect(asked.where((p) => !p.endsWith('/feed')), ['/a2']); // không hỏi /c2 sau khi bị giới hạn
    });
  });

  // ── Bình luận ở bài cũ hơn 10 bài gần nhất không còn biến mất ──
  group('loadComments nhiều bài', () {
    final now = DateTime.utc(2026, 12, 18, 12);
    Map cm(String id) => {'id': id, 'message': 'm$id', 'from': {'id': 'U$id', 'name': 'K'}, 'created_time': '2026-12-18T10:00:00+0000'};

    test('đọc 50 bài gần nhất', () async {
      final limits = <String?>[];
      client = MockClient((r) async {
        limits.add(r.url.queryParameters['limit']);
        return _ok({'data': []});
      });
      await loadComments(page, now: now);
      expect(limits, ['$commentFeedPosts']);
      expect(commentFeedPosts, greaterThanOrEqualTo(50));
    });

    test('Facebook chê lời gọi nặng thì thử lại với ít bài hơn', () async {
      final limits = <String?>[];
      client = MockClient((r) async {
        limits.add(r.url.queryParameters['limit']);
        if (r.url.queryParameters['limit'] == '$commentFeedPosts') {
          return http.Response(jsonEncode({'error': {'code': 1, 'message': 'Please reduce the amount of data'}}), 500);
        }
        return _ok({
          'data': [
            {'id': 'p', 'created_time': '2026-12-18T10:00:00+0000', 'comments': {'data': [cm('x')]}},
          ],
        });
      });
      final out = await loadComments(page, now: now);
      expect(out.map((c) => c.id), ['x']);
      expect(limits, ['$commentFeedPosts', '$commentFeedFallback']);
    });

    test('giới hạn tần suất thì không thử lại', () async {
      var calls = 0;
      client = MockClient((r) async {
        calls++;
        return http.Response(jsonEncode({'error': {'code': 4, 'message': 'limit'}}), 400);
      });
      await expectLater(loadComments(page, now: now), throwsA(isA<ApiError>()));
      expect(calls, 1);
    });

    test('bài đăng lâu nhưng mới có bình luận (updated_time gần) vẫn đọc thêm trang', () async {
      final asked = <String>[];
      client = MockClient((r) async {
        asked.add(r.url.path);
        if (r.url.path.endsWith('/feed')) {
          return _ok({
            'data': [
              {
                'id': 'old',
                'created_time': '2026-09-30T10:00:00+0000',
                'updated_time': '2026-12-18T09:00:00+0000',
                'comments': {
                  'data': [cm('o1')],
                  'paging': {'next': 'https://graph.facebook.com/o2'},
                },
              },
            ],
          });
        }
        return _ok({'data': [cm('o2')]});
      });
      final out = await loadComments(page, now: now);
      expect(out.map((c) => c.id), ['o1', 'o2']);
      expect(asked.where((p) => !p.endsWith('/feed')), ['/o2']);
    });
  });

  // ── Bình luận ở mọi bài: lấy thêm từ máy chủ bot (webhook đã lưu) ──
  group('serverComments', () {
    final now = DateTime.utc(2026, 12, 18, 12);
    final other = FbPage('P2', 'Shop 2', 'tok2', '');

    test('chỉ Page của mình, bỏ bình luận của chính Page, nhắn riêng được trong 7 ngày', () async {
      Map<String, dynamic>? sent;
      client = MockClient((r) async {
        sent = jsonDecode(r.body) as Map<String, dynamic>;
        return _ok({
          'comments': [
            {'page_id': 'P1', 'id': 'c1', 'post': 'P1_9', 'from_id': 'U1', 'name': 'An', 'text': 'còn hàng?', 'at': '2026-12-18T10:00:00Z', 'hidden': false},
            {'page_id': 'P1', 'id': 'c2', 'post': 'P1_9', 'from_id': 'U2', 'name': '', 'text': 'cũ', 'at': '2026-11-01T10:00:00Z', 'hidden': true},
            {'page_id': 'P1', 'id': 'c3', 'post': 'P1_9', 'from_id': 'P1', 'name': 'Shop', 'text': 'của Page', 'at': '2026-12-18T10:00:00Z'},
            {'page_id': 'P9', 'id': 'c4', 'post': 'P9_1', 'from_id': 'U4', 'name': 'X', 'text': 'Page khác', 'at': '2026-12-18T10:00:00Z'},
          ],
        });
      });
      final out = await serverComments('utok', [page, other], now: now);
      expect(sent?['action'], 'comments');
      expect(sent?['userToken'], 'utok');
      expect(out.map((c) => c.id), ['c1', 'c2']);
      expect(out[0].canPrivate, isTrue);
      expect(out[1].canPrivate, isFalse);
      expect(out[1].hidden, isTrue);
      expect(out[1].fromName, 'Người dùng Facebook');
      expect(out[0].postText, '');
    });

    test('điền nội dung bài theo lô, lỗi thì giữ trống', () async {
      final asked = <String>[];
      client = MockClient((r) async {
        asked.add(r.url.queryParameters['ids'] ?? '');
        if (r.url.queryParameters['access_token'] == 'tok2') return http.Response('{"error":{"code":100,"message":"x"}}', 400);
        return _ok({'P1_9': {'id': 'P1_9', 'message': 'Tăng like giá rẻ'}});
      });
      final list = [
        FbComment(page, 'c1', 'P1_9', '', 'U1', 'An', 'hi', DateTime(2026), false, false, 0),
        FbComment(page, 'c2', 'P1_9', '', 'U2', 'Bình', 'hi', DateTime(2026), false, false, 0),
        FbComment(other, 'c3', 'P2_1', '', 'U3', 'C', 'hi', DateTime(2026), false, false, 0),
      ];
      final out = await withPostTexts(list);
      expect(out.map((c) => c.postText), ['Tăng like giá rẻ', 'Tăng like giá rẻ', '']);
      expect(asked, unorderedEquals(['P1_9', 'P2_1'])); // một lần mỗi Page, không hỏi trùng bài
    });
  });

  // ── QA-013: ảnh khách: giới hạn song song, ngừng khi bị giới hạn, nhớ kết quả ──
  group('fillPics', () {
    setUp(clearPicCache);
    List<Conversation> convs(int n) => [for (var i = 0; i < n; i++) Conversation(page, 't$i', '', 'C$i', 'K$i', DateTime(2026), 0)];

    test('tối đa [parallel] lời gọi cùng lúc, nhớ kết quả cho lần sau', () async {
      var running = 0, peak = 0, calls = 0;
      Future<String> fetch(Conversation c) async {
        calls++;
        peak = (++running) > peak ? running : peak;
        await Future<void>.delayed(const Duration(milliseconds: 2));
        running--;
        return c.customerId == 'C3' ? '' : 'pic_${c.customerId}';
      }

      final a = convs(10);
      expect(await fillPics(a, parallel: 4, fetch: fetch), 9);
      expect(peak, 4);
      expect(calls, 10);
      expect(a[0].pic, 'pic_C0');
      // Mở lại hộp thư (hội thoại mới cùng khách): không hỏi Graph lại, cả khách không có ảnh.
      final b = convs(10);
      expect(await fillPics(b, fetch: fetch), 9);
      expect(calls, 10);
      expect(b[5].pic, 'pic_C5');
    });

    test('lỗi giới hạn tần suất: ngừng lượt sau, không nhớ khách chưa hỏi được', () async {
      var calls = 0;
      Future<String> fetch(Conversation c) async {
        calls++;
        if (c.customerId == 'C1') throw ApiError(rateLimitMessage, 17);
        return 'x';
      }

      final a = convs(12);
      await fillPics(a, parallel: 4, fetch: fetch);
      expect(calls, 4); // chỉ lượt đầu
      expect(picPausedUntil.isAfter(DateTime.now()), true);
      expect(picCache.containsKey(a[1].key), false);
      expect(picCache.containsKey(a[8].key), false);
      // Đang tạm ngừng: không hỏi thêm.
      await fillPics(convs(12).sublist(4), fetch: fetch);
      expect(calls, 4);
    });
  });

  // ── QA-014: đăng xuất giữa lúc tải kho không ghi lại dữ liệu cũ ──
  test('Cloud: tải kho xong sau clearCache bị bỏ', () async {
    final gate = Completer<http.Response>();
    client = MockClient((r) => gate.future);
    final loading = Cloud.load('userA');
    await Future<void>.delayed(Duration.zero);
    final clearing = Cloud.clearCache();
    gate.complete(_ok({
      'data': {
        'quotes': {'at': 1, 'value': {'items': []}},
      },
    }));
    await loading;
    await clearing;
    expect(Cloud.data, isEmpty);
    expect(Cloud.token, isNull);
    // Lần tải mới (tài khoản khác) không dùng lại lần tải cũ.
    client = MockClient((r) async => _ok({
      'data': {
        'orders': {'at': 2, 'value': {'items': []}},
      },
    }));
    await Cloud.load('userB');
    expect(Cloud.token, 'userB');
    expect(Cloud.data.keys, ['orders']);
    await Cloud.clearCache();
  });

  // ── QA-015: khoá dữ liệu tài khoản xoá khi đăng xuất ──
  test('isAccountPrefKey: xoá dữ liệu tài khoản, giữ cài đặt chung của máy', () {
    for (final k in ['convCache', 'msgs_P_1', 'chatx_P_1', 'testTo_P', 'postDraft', 'bankLog', 'gptAccount', 'activity_log_v1']) {
      expect(isAccountPrefKey(k), true, reason: k);
    }
    for (final k in ['goldenHours', 'postRemind', 'gptUseApi', 'gptTextModel', 'seenNotes', 'skipUpdate', 'askedBattery', 'postViaBs', 'postsCompact']) {
      expect(isAccountPrefKey(k), false, reason: k);
    }
  });

  // ── QA-017: nhắc giờ vàng theo múi giờ máy ──
  group('giờ vàng theo múi giờ', () {
    setUpAll(tzdata.initializeTimeZones);
    test('locationForOffset: độ lệch nguyên giờ → Etc/GMT∓h, lẻ phút → UTC', () {
      expect(locationForOffset(const Duration(hours: 7)).name, 'Etc/GMT-7');
      expect(locationForOffset(const Duration(hours: -5)).name, 'Etc/GMT+5');
      expect(locationForOffset(Duration.zero), same(tz.UTC));
      expect(locationForOffset(const Duration(hours: 5, minutes: 30)), same(tz.UTC));
    });
    test('firstReminderAt: giờ địa phương trước 15 phút, đã qua thì sang mai', () {
      final hcm = tz.getLocation('Asia/Ho_Chi_Minh');
      final now = tz.TZDateTime(hcm, 2026, 12, 17, 18);
      final a = firstReminderAt(hcm, 19 * 60 + 30, now);
      expect([a.day, a.hour, a.minute], [17, 19, 15]);
      expect(a.location.name, 'Asia/Ho_Chi_Minh');
      final b = firstReminderAt(hcm, 7 * 60, now);
      expect([b.day, b.hour, b.minute], [18, 6, 45]);
      // Nơi có giờ mùa hè: 08:00 giờ địa phương cả trước và sau ngày đổi giờ.
      final ny = tz.getLocation('America/New_York');
      final c = firstReminderAt(ny, 8 * 60 + 15, tz.TZDateTime(ny, 2026, 3, 7, 12));
      expect([c.day, c.hour, c.minute], [8, 8, 0]);
    });
  });
}
