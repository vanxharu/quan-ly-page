// QA vòng 2 (Agent 2): kiểm chứng độc lập các bản sửa QA-0xx và code mới (dashboard / activity / comments / pageapi).
// Test đánh dấu skip: 'BUG QA-1xx' là lỗi thật còn tồn tại (xem báo cáo QA vòng 2).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/activity.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bank.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/comments.dart';
import 'package:quanlypage/pageapi.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/posts.dart';
import 'package:shared_preferences/shared_preferences.dart';

const net = 'Mất kết nối mạng, thử lại.';

http.Response graphError(int code, String message) => http.Response(jsonEncode({'error': {'message': message, 'code': code}}), 400);

void main() {
  group('friendlyError (QA-001 + hồi quy so chuỗi lỗi)', () {
    test('ClientException có token trong cả message lẫn uri → câu chung', () {
      final e = http.ClientException('Failed host lookup ?access_token=EAAB_MSG', Uri.parse('https://graph.facebook.com/me?access_token=EAAB_URI'));
      expect(friendlyError(e), net);
    });
    test('SocketException / TimeoutException → câu chung', () {
      expect(friendlyError(const SocketException('Connection reset by peer')), net);
      expect(friendlyError(TimeoutException('quá 20s', const Duration(seconds: 20))), net);
    });
    test('che mọi access_token trong chuỗi, giữ phần còn lại', () {
      final s = friendlyError(Exception('a?access_token=T1&x=1 rồi b?access_token=T2 hết'));
      expect(s, isNot(contains('T1')));
      expect(s, isNot(contains('T2')));
      expect(s, contains('&x=1'));
      expect(s, contains('hết'));
    });
    test('lỗi TLS không phải SocketException: không ném, giữ nội dung', () {
      expect(friendlyError(const HandshakeException('cert')), contains('cert'));
    });
    test('ApiError giữ nguyên (#200) → gợi ý cấp quyền ở comments/post/posts vẫn chạy', () {
      final e = ApiError('(#200) Permissions error', 200);
      expect(friendlyError(e), '(#200) Permissions error');
      expect(postError(e), contains('Chưa có quyền đăng bài'));
      expect(postsError(ApiError('(#10) Requires pages_read_engagement', 10)), contains('Thiếu quyền quản lý bài'));
    });
    test('quá 24 giờ / khách chặn Page: câu tiếng Việt', () {
      expect(friendlyError(ApiError('This message is sent outside of allowed window.', 10)), contains('quá 24 giờ'));
      expect(friendlyError(ApiError("This person isn't available right now.", 551)), contains('không nhận được tin'));
    });
    test('postError: lỗi mạng không bị nhầm thành thiếu quyền', () {
      expect(postError(http.ClientException('x', Uri.parse('https://g/?access_token=permission'))), net);
    });
  });

  group('QA-013 giới hạn tần suất không phá mã lỗi', () {
    test('mã 4 → câu tiếng Việt, code giữ nguyên, không đăng xuất', () {
      var expired = 0;
      onTokenExpired = () => expired++;
      try {
        graphResult(graphError(4, 'Application request limit reached'));
        fail('phải ném');
      } on ApiError catch (e) {
        expect(e.code, 4);
        expect(e.message, rateLimitMessage);
        expect(e.tokenExpired, isFalse);
      }
      expect(expired, 0);
      onTokenExpired = null;
    });
    test('mã 190 vẫn gọi onTokenExpired và giữ thông điệp gốc', () {
      var expired = 0;
      onTokenExpired = () => expired++;
      expect(() => graphResult(graphError(190, 'Error validating access token')), throwsA(isA<ApiError>().having((e) => e.message, 'message', contains('validating'))));
      expect(expired, 1);
      onTokenExpired = null;
    });
  });

  group('QA-003 isBankApp ca biên', () {
    test('app ngân hàng / ví khác vẫn được nhận', () {
      const real = {
        'com.vnpay.eximbankomni': 'Eximbank EDigi',
        'vn.com.seabank.mb1': 'SeAMobile',
        'com.vnpay.abbank': 'AB Ngân hàng số',
        'vn.kienlongbank.mobile': 'KienlongBank Plus',
        'com.pvcombank.retail': 'PVConnect',
        'com.ncb.izimobile': 'NCB iziMobile',
        'com.shinhan.sbanking': 'Shinhan SOL',
        'vn.com.woori.wonvn': 'Woori WON',
        'com.hsbc.hsbcvietnam': 'HSBC VN',
        'com.vnpay.wallet': 'VNPAY',
        'io.lifestyle.plus': 'Timo',
        'com.VCB': 'VCB Digibank',
      };
      real.forEach((pkg, app) => expect(isBankApp(pkg, app), isTrue, reason: '$pkg / $app'));
    });
    test('app chat / mail có chữ ngân hàng trong nhãn vẫn bị loại', () {
      expect(isBankApp('com.facebook.orca', 'Messenger'), isFalse);
      expect(isBankApp('com.google.android.gm', 'Gmail'), isFalse);
      expect(isBankApp('com.zing.zalo', 'Zalo Ngân hàng'), isFalse);
      expect(isBankApp('org.telegram.messenger', 'Telegram'), isFalse);
    });
    test('chuỗi rỗng / ký tự lạ không ném', () {
      expect(isBankApp('', ''), isFalse);
      expect(isBankApp('...', '--__  '), isFalse);
    });
    test('Viettel Money (nhãn có khoảng trắng) được nhận', () {
      expect(isBankApp('com.bplus.vtpay', 'Viettel Money'), isTrue);
    });
  });

  group('QA-002 bankErrorLog', () {
    test('tiền ra / không có số tiền: không ném, amount null', () {
      final e = bankErrorLog({'pkg': 'com.VCB', 'app': '', 'text': 'Số dư TK thay đổi'}, ApiError('x'), 1);
      expect(e['app'], 'com.VCB');
      expect(e['kind'], 'error');
      expect(e['amount'], isNull);
    });
    test('lỗi mạng có token → nhãn không lộ token', () {
      final e = bankErrorLog({'pkg': 'p', 'app': 'VCB', 'text': '+50,000 VND DV12ABCD'}, http.ClientException('x', Uri.parse('https://a/?access_token=SECRET')), 1);
      expect('${e['label']}', isNot(contains('SECRET')));
    });
  });

  group('QA-021 mergeList dữ liệu lạ', () {
    test('gone/items không phải Map/List không ném', () {
      expect(() => mergeList({'gone': 'x', 'items': 'y'}, {'gone': 5, 'items': null}), returnsNormally);
      expect(() => mergeList({'gone': {'a': double.nan}}, null), returnsNormally);
    });
  });

  group('ActivityLog dữ liệu hỏng', () {
    test('mốc giờ ngoài phạm vi DateTime chỉ bỏ dòng đó, không mất cả nhật ký', () {
      final s = jsonEncode([
        {'at': 1e20, 'k': 'like', 'p': 'A', 't': 'hỏng'},
        {'at': 1797483600000, 'k': 'reply', 'p': 'A', 't': 'tốt'},
      ]);
      expect(ActivityLog.decode(s).map((e) => e.text), ['tốt']);
    });
    test('at dạng số thực / k,p,t thiếu vẫn đọc được', () {
      final l = ActivityLog.decode('[{"at":1797483600000.0},{"at":1797483600000,"k":null,"p":5,"t":["x"]}]');
      expect(l.length, 2);
      expect(l.first.kind, '');
      expect(l.last.page, '5');
    });
    test('ghi song song nhiều lần không mất dòng', () async {
      SharedPreferences.setMockInitialValues({});
      await Future.wait([for (var i = 0; i < 20; i++) ActivityLog.add('like', 'P', '$i')]);
      expect((await ActivityLog.load()).length, 20);
    });
  });

  group('pageAlerts / isTokenError', () {
    final now = DateTime(2026, 12, 17, 12);
    PageStats st({DateTime? next, DateTime? last}) => PageStats(scheduledCount: next == null ? 0 : 1, nextScheduled: next, lastPublished: last);
    test('lỗi mạng (ClientException có token) → cảnh báo lỗi, không lộ token, không phải lỗi token', () {
      final a = pageAlerts(null, http.ClientException('x', Uri.parse('https://g/?access_token=EAAB_SECRET')), now).single;
      expect(a.kind, AlertKind.error);
      expect(a.text, isNot(contains('EAAB_SECRET')));
    });
    test('mốc biên: hẹn đúng 24h tới không cảnh báo; 3 ngày chưa đăng thì cảnh báo', () {
      expect(pageAlerts(st(next: now.add(const Duration(hours: 24)), last: now), null, now), isEmpty);
      final a = pageAlerts(st(next: now.add(const Duration(hours: 1)), last: now.subtract(const Duration(days: 3))), null, now);
      expect(a.single.kind, AlertKind.stale);
      expect(a.single.text, contains('3 ngày'));
    });
    test('không có bài nào → 2 cảnh báo nhẹ', () {
      final a = pageAlerts(st(), null, now);
      expect(a.map((e) => e.kind), [AlertKind.noSchedule, AlertKind.stale]);
      expect(a.every((e) => !e.severe), isTrue);
    });
    test('lỗi #210 "requires a page access token" không phải token hết hạn', () {
      expect(isTokenError(ApiError('(#210) This call requires a page access token.', 210)), isFalse);
    });
    test('mã 190 / #190 → lỗi token', () {
      expect(isTokenError(ApiError('x', 190)), isTrue);
      expect(isTokenError(Exception('(#190) x')), isTrue);
      expect(isTokenError(null), isFalse);
    });
  });

  group('pageapi: dữ liệu Graph thiếu trường', () {
    test('parseRecentPosts: data rỗng / thiếu / comments không phải Map', () {
      expect(parseRecentPosts({}), isEmpty);
      expect(parseRecentPosts({'data': null}), isEmpty);
      final l = parseRecentPosts({
        'data': [
          {'id': 1, 'comments': 'lạ', 'created_time': '2026-12-17T03:00:00+0000'},
          {'comments': {'data': null}},
        ],
      });
      expect(l.length, 2);
      expect(l.first.id, '1');
      expect(l.last.at, DateTime(2000));
    });
    test('buildStats: chỉ có bài hẹn đã quá giờ → không có "kế tiếp"', () {
      final now = DateTime(2026, 12, 17, 12);
      final s = buildStats(scheduledAt: [now.subtract(const Duration(hours: 1))], recent: const [], now: now);
      expect(s.scheduledCount, 1);
      expect(s.nextScheduled, isNull);
    });
    test('runLimited: limit 0 vẫn chạy; danh sách rỗng xong ngay', () async {
      final done = <int>[];
      await runLimited([1, 2, 3], 0, (i) async => done.add(i));
      expect(done, [1, 2, 3]);
      await runLimited(<int>[], 3, (i) async => fail('không được gọi'));
    });
    test('loadPageStats: followers lỗi vẫn có số liệu; posts lỗi thì ném', () async {
      final page = FbPage('P1', 'Shop', 'TOK', '');
      final old = client;
      client = MockClient((r) async {
        final p = r.url.path;
        if (p.endsWith('/scheduled_posts')) return http.Response(jsonEncode({'data': []}), 200);
        if (p.endsWith('/published_posts')) return http.Response(jsonEncode({'data': [{'id': 'a', 'created_time': '2026-12-17T03:00:00+0000'}]}), 200);
        return graphError(100, 'no followers');
      });
      try {
        final s = await loadPageStats(page, now: DateTime.utc(2026, 12, 17, 12));
        expect(s.followers, isNull);
        expect(s.lastPublished, isNotNull);
        client = MockClient((r) async => graphError(200, '(#200) no'));
        await expectLater(loadPageStats(page), throwsA(isA<ApiError>()));
      } finally {
        client = old;
      }
    });
  });

  group('comments: QA-008 ảnh người bình luận + xoá', () {
    FbComment cm(String fromId, {String msg = 'hi', String pageId = 'PG'}) =>
        FbComment(FbPage(pageId, 'Shop', 'PTOKEN', ''), 'c1', 'p1', '', fromId, 'Lan', msg, DateTime(2026), false, false, 0);

    test('URL ảnh không bao giờ chứa access_token; lỗi / silhouette → ""; hỏi mỗi người một lần', () async {
      final old = client;
      var calls = 0;
      client = MockClient((r) async {
        calls++;
        expect(r.url.queryParameters['redirect'], '0');
        final id = r.url.pathSegments[r.url.pathSegments.length - 2];
        return switch (id) {
          'U1' => http.Response(jsonEncode({'data': {'url': 'https://scontent.fbcdn.net/a.jpg', 'is_silhouette': false}}), 200),
          'U2' => http.Response(jsonEncode({'data': {'url': 'https://g/x?access_token=PTOKEN'}}), 200),
          'U3' => http.Response(jsonEncode({'data': {'is_silhouette': true, 'url': 'https://s/x.jpg'}}), 200),
          _ => graphError(100, 'Unsupported get request'),
        };
      });
      try {
        expect(await commenterPicture(cm('U1')), 'https://scontent.fbcdn.net/a.jpg');
        expect(await commenterPicture(cm('U2')), '');
        expect(await commenterPicture(cm('U3')), '');
        expect(await commenterPicture(cm('U4')), '');
        expect(await commenterPicture(cm('')), '');
        final before = calls;
        expect(await commenterPicture(cm('U1')), 'https://scontent.fbcdn.net/a.jpg');
        expect(calls, before);
      } finally {
        client = old;
      }
    });

    test('deleteComment gọi DELETE /{comment-id} bằng token Page', () async {
      final old = client;
      http.Request? got;
      client = MockClient((r) async {
        got = r;
        return http.Response('{"success":true}', 200);
      });
      try {
        await deleteComment(cm('U1'));
        expect(got!.method, 'DELETE');
        expect(got!.url.path, endsWith('/c1'));
        expect(got!.url.queryParameters['access_token'], 'PTOKEN');
      } finally {
        client = old;
      }
    });

    test('short() không cắt đôi emoji (UTF-16 surrogate)', () {
      final s = CommentsScreenState.short('${'a' * 79}😀 còn nữa');
      final last = s.codeUnitAt(s.length - 2); // ký tự trước "…"
      expect(last >= 0xD800 && last <= 0xDBFF, isFalse, reason: 'còn nửa đầu surrogate lẻ');
    });
  });

  group('ActivityScreen', () {
    final t = DateTime(2026, 12, 17, 9);
    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('dữ liệu hỏng → màn trống, không crash', (tester) async {
      SharedPreferences.setMockInitialValues({ActivityLog.prefsKey: '[1,{"at":"x"}'});
      await tester.pumpWidget(const MaterialApp(home: ActivityScreen()));
      await settle(tester);
      expect(find.text('Chưa có hoạt động nào được ghi.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('xoá nhật ký khi đang lọc: dòng mới sau đó vẫn hiện (bộ lọc không kẹt)', (tester) async {
      SharedPreferences.setMockInitialValues({
        ActivityLog.prefsKey: ActivityLog.encode([ActivityEntry(t, 'reply', 'A', 'r1'), ActivityEntry(t, 'delete', 'A', 'd1')]),
      });
      await tester.pumpWidget(const MaterialApp(home: ActivityScreen()));
      await settle(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Xoá bình luận'));
      await tester.pump();
      await tester.tap(find.byTooltip('Xoá nhật ký'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Xoá'));
      await tester.pump();
      await settle(tester);
      await tester.runAsync(() => ActivityLog.add('reply', 'A', 'r2', at: t));
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.text('r2'), findsOneWidget);
    }); // QA-104 (đã sửa): clear() không đặt lại kind/page; chỉ còn 1 loại thì chip lọc bị ẩn → kẹt "Không có hoạt động khớp bộ lọc"
  });
}
