// Test cho các lỗi QA do Agent 3 sửa (QA-001, 004, 011, 013, 003, 002, 007, 021...).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bank.dart';
import 'package:quanlypage/bulkpost.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/post.dart';

FbPage page(String id) => FbPage(id, 'Page $id', 'tok', '');

void main() {
  group('QA-001 friendlyError', () {
    test('lỗi mạng → câu chung, không lộ URL có access_token', () {
      final e = http.ClientException('Connection closed', Uri.parse('https://graph.facebook.com/v25.0/me?access_token=SECRET123'));
      expect('$e', contains('SECRET123')); // nguyên nhân gốc
      expect(friendlyError(e), 'Mất kết nối mạng, thử lại.');
      expect(friendlyError(const SocketException('x')), 'Mất kết nối mạng, thử lại.');
      expect(friendlyError(TimeoutException('t')), 'Mất kết nối mạng, thử lại.');
    });

    test('chuỗi khác: che access_token', () {
      final s = friendlyError(Exception('GET https://x/y?a=1&access_token=EAAB_xyz&b=2 lỗi'));
      expect(s, isNot(contains('EAAB_xyz')));
      expect(s, contains('access_token=***&b=2'));
      expect(friendlyError(ApiError('Hết hạn')), 'Hết hạn');
    });

    test('postError không lộ token', () {
      final e = http.ClientException('fail', Uri.parse('https://graph.facebook.com/1/feed?access_token=SECRET'));
      expect(postError(e), 'Mất kết nối mạng, thử lại.');
      expect(postError(Exception('url?access_token=SECRET x')), isNot(contains('SECRET')));
    });
  });

  group('QA-004/011 scheduleEach', () {
    final now = DateTime(2026, 1, 1, 8);
    test('bài lỗi không làm vỡ vòng lặp; bài thành công báo ngay; giờ hẹn kiểm lại trước mỗi bài', () async {
      final a = BulkItem(page('1'), ' A ', at: now.add(const Duration(hours: 2)));
      final b = BulkItem(page('2'), 'B', at: now.add(const Duration(hours: 3)));
      final c = BulkItem(page('3'), 'C', at: now.add(const Duration(minutes: 5))); // quá sát
      final d = BulkItem(page('4'), 'D', at: now.add(const Duration(hours: 4)));
      final published = <String>[], done = <BulkItem>[], errors = <BulkItem, String>{};
      final ok = await scheduleEach(
        [a, b, c, d],
        (i, text) async {
          if (i == b) throw http.ClientException('x', Uri.parse('https://g/?access_token=S'));
          published.add(text);
        },
        onDone: done.add,
        onError: (i, e) => errors[i] = e,
        now: () => now,
      );
      expect(ok, 2);
      expect(published, ['A', 'D']);
      expect(done, [a, d]);
      expect(errors[b], 'Mất kết nối mạng, thử lại.');
      expect(errors[c], contains('10 phút'));
    });

    test('onDone gọi trước khi bài sau bắt đầu (lưu nháp ngay, không hẹn trùng)', () async {
      final a = BulkItem(page('1'), 'A', at: now.add(const Duration(hours: 2)));
      final b = BulkItem(page('2'), 'B', at: now.add(const Duration(hours: 3)));
      final log = <String>[];
      await scheduleEach(
        [a, b],
        (i, text) async => log.add('pub $text'),
        onDone: (i) => log.add('done ${i.text.text}'),
        onError: (i, e) => log.add('err'),
        now: () => now,
      );
      expect(log, ['pub A', 'done A', 'pub B', 'done B']);
    });

    test('chưa chọn giờ → lỗi, không đăng', () async {
      final a = BulkItem(page('1'), 'A');
      var called = false;
      final ok = await scheduleEach([a], (i, t) async => called = true, onDone: (_) {}, onError: (i, e) => i.error = e);
      expect(ok, 0);
      expect(called, isFalse);
      expect(a.error, 'Chưa chọn giờ đăng.');
    });
  });

  group('QA-003 isBankApp theo từ nguyên', () {
    test('chuỗi con không còn khớp nhầm', () {
      expect(isBankApp('com.vibe.chat', 'Vibe'), isFalse);
      expect(isBankApp('com.acbuilder.app', 'AC Builder'), isFalse);
      expect(isBankApp('com.scbx.game', 'Game'), isFalse);
      expect(isBankApp('com.timer.app', 'Timer'), isFalse);
      expect(isBankApp('com.cakes.recipes', 'Cakes'), isFalse);
      expect(isBankApp('com.agriculture.news', 'Agriculture'), isFalse);
      expect(isBankApp('com.zing.zalo', 'Zalo'), isFalse);
    });
    test('ngân hàng / ví thật vẫn khớp', () {
      const real = {
        'mobile.acb.com.vn': 'ACB ONE',
        'com.VCB': 'Vietcombank',
        'com.mservice.momotransfer': 'MoMo',
        'com.vib.myvib2': 'MyVIB',
        'com.mbmobile': 'MB Bank',
        'com.vietinbank.ipay': 'VietinBank iPay',
        'vn.com.techcombank.bb.app': 'Techcombank',
        'com.vnpay.bidv': 'BIDV SmartBanking',
        'com.vnpay.Agribank3g': 'Agribank E-Mobile Banking',
        'com.tpb.mb.gprsandroid': 'TPBank Mobile',
        'com.vnpay.vpbankonline': 'VPBank NEO',
        'com.sacombank.ewallet': 'Sacombank Pay',
        'vn.shb.mbanking': 'SHB Mobile',
        'com.vnpay.hdbank': 'HDBank',
        'vn.com.vng.zalopay': 'ZaloPay',
        'vn.cake.app': 'Cake',
        'com.ocb.omniextra': 'OCB OMNI',
        'vn.com.msb.smartBanking': 'MSB mBank',
        'com.lienviet.mobilebanking': 'LPBank',
        'com.example.x': 'Ngân hàng số',
      };
      real.forEach((pkg, app) => expect(isBankApp(pkg, app), isTrue, reason: pkg));
    });
  });

  group('QA-002 hàng chờ thông báo ngân hàng', () {
    test('một mục lỗi không làm mất các mục sau', () async {
      final handled = <String>[], failed = <String>[];
      await processBankItems(
        [
          {'text': 'a'},
          {'text': 'b'},
          {'text': 'c'},
        ],
        (i) async {
          if (i['text'] == 'b') throw http.ClientException('x', Uri.parse('https://s/?access_token=S'));
          handled.add('${i['text']}');
        },
        (i, e) async => failed.add('${i['text']}'),
      );
      expect(handled, ['a', 'c']);
      expect(failed, ['b']);
    });
    test('dòng lịch sử lỗi giữ số tiền + mã để gán tay, không lộ token', () {
      final e = bankErrorLog(
        {'pkg': 'com.VCB', 'app': 'Vietcombank', 'text': 'TK 123 +150,000 VND ND DV28SGHQ'},
        Exception('GET https://x?access_token=SECRET'),
        1,
      );
      expect(e['kind'], 'error');
      expect(e['amount'], 150000);
      expect(e['codes'], ['DV28SGHQ']);
      expect(e['app'], 'Vietcombank');
      expect('${e['label']}', isNot(contains('SECRET')));
    });
  });

  group('QA-013 giới hạn tần suất Graph', () {
    final old = client;
    tearDown(() => client = old);
    for (final code in [4, 17, 32, 613]) {
      test('mã $code → câu tiếng Việt', () async {
        client = MockClient((_) async => http.Response(jsonEncode({'error': {'message': '(#$code) Application request limit reached', 'code': code}}), 400));
        await expectLater(
          fbGet('/me', 'tok'),
          throwsA(isA<ApiError>().having((e) => e.message, 'message', 'Facebook đang giới hạn tần suất, thử lại sau ít phút').having((e) => e.code, 'code', code)),
        );
      });
    }
    test('mã khác giữ nguyên thông điệp', () async {
      client = MockClient((_) async => http.Response(jsonEncode({'error': {'message': 'Khác', 'code': 100}}), 400));
      await expectLater(fbGet('/me', 'tok'), throwsA(isA<ApiError>().having((e) => e.message, 'message', 'Khác')));
    });
  });

  group('QA-007 Baostar services/refill có giới hạn giờ', () {
    final old = client, oldTimeout = baostarSlowTimeout;
    tearDown(() {
      client = old;
      baostarSlowTimeout = oldTimeout;
    });
    test('mặc định 30 giây', () => expect(baostarSlowTimeout, const Duration(seconds: 30)));
    for (final name in ['services', 'refill']) {
      test('$name treo → TimeoutException, không chờ mãi', () async {
        baostarSlowTimeout = const Duration(milliseconds: 50);
        client = MockClient((_) => Completer<http.Response>().future); // máy chủ không bao giờ trả lời
        final b = Baostar('key');
        final f = name == 'services' ? b.services() : b.refill('1');
        await expectLater(f, throwsA(isA<TimeoutException>()));
      });
    }
  });

  group('QA-005 convCache hỏng', () {
    final pages = {'1': page('1')};
    test('JSON lỗi / sai kiểu → null (không ném, hộp thư vẫn tự tải)', () {
      expect(convsFromCache('{hỏng', pages), isNull);
      expect(convsFromCache('{"a":1}', pages), isNull);
    });
    test('dòng lẻ hỏng bị bỏ, dòng tốt giữ lại', () {
      final raw = jsonEncode([
        {'page_id': '1', 'id': 't1', 'psid': '9', 'name': 'An', 'unread': 'x'}, // unread sai kiểu → ném khi đọc
        {'page_id': '1', 'id': 't2', 'psid': '8', 'name': 'Bình', 'unread': 2},
        {'page_id': '2', 'id': 't3', 'psid': '7'}, // Page không còn
        'rác',
      ]);
      final l = convsFromCache(raw, pages)!;
      expect(l.map((c) => c.customerName), ['Bình']);
      expect(l.single.unread, 2);
    });
  });

  group('QA-021 mergeList không ép kiểu as num', () {
    test('mốc giờ / gone dạng chuỗi hoặc rác không làm vỡ đồng bộ', () {
      final r = mergeList(
        {
          'items': [
            {'id': 'a', 'updatedAt': '100', 'v': 1},
            {'id': 'b', 'updatedAt': 'rác'},
          ],
          'gone': {'x': '5'},
        },
        {
          'items': [
            {'id': 'a', 'updatedAt': 200, 'v': 2},
            {'id': 'x', 'updatedAt': 1},
          ],
          'gone': {'x': 7, 'y': null},
        },
      );
      final items = {for (final i in r['items'] as List) i['id']: i};
      expect(items.keys.toSet(), {'a', 'b'});
      expect(items['a']['v'], 2);
      expect(r['gone'], {'x': 7, 'y': 0});
    });
  });
}
