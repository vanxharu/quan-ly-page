// Vòng ổn định 3 (17/12 tối): test cho các lỗi R4-xx sau khi sửa.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/msgbutton.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quanlypage/post.dart';

void main() {
  final page = FbPage('111', 'Shop A', 'tok', '');

  group('R4-01 Page đã bỏ chọn vẫn tìm được theo mã (đơn / báo giá nhắn khách)', () {
    tearDown(() {
      session.hiddenPages = {};
      session.pages = [];
    });
    test('pageById tìm cả Page ẩn; session.pages không có Page ẩn', () {
      session.pages = [page, FbPage('222', 'Shop B', 't2', '')];
      session.hiddenPages = {'111'};
      session.pages = session.allPages; // xoá bộ nhớ tạm danh sách
      expect(session.pages.map((p) => p.id), ['222']);
      expect(session.pageById('111')?.name, 'Shop A');
      expect(session.pageById('999'), isNull);
    });
  });

  group('R4-02 Đăng ngay mà rớt mạng: không ra 2 bài, không mời "thử lại" mù', () {
    late http.Client old;
    setUp(() => old = client);
    tearDown(() => client = old);

    String feedWith(String msg) => jsonEncode({
      'data': [
        {'id': '111_9', 'message': msg, 'created_time': DateTime.now().toUtc().toIso8601String()},
      ],
    });

    test('bài chữ không nút: hết giờ chờ nhưng bài đã lên → dùng bài đó', () async {
      var posts = 0;
      client = MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          throw TimeoutException('x');
        }
        return http.Response.bytes(utf8.encode(feedWith('Xin chào cả nhà')), 200, headers: {'content-type': 'application/json; charset=UTF-8'});
      });
      expect(await publishPost(page, 'Xin chào cả nhà', button: false), '111_9');
      expect(posts, 1);
    });

    test('bài chữ có nút: rớt mạng, chưa thấy bài → báo "có thể đã lên", KHÔNG đăng lại cách khác', () async {
      var posts = 0;
      client = MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          throw http.ClientException('reset');
        }
        return http.Response(jsonEncode({'data': []}), 200);
      });
      await expectLater(publishPost(page, 'Bài mới'), throwsA(isA<PostUncertain>()));
      expect(posts, 1, reason: 'trước đây lỗi mạng không dò bài, người dùng bấm lại ra 2 bài');
      expect(postError(PostUncertain()), contains('có thể vẫn đã lên'));
    });

    test('bài chữ có nút: Facebook trả lỗi (đã trả lời) vẫn đăng kèm link như cũ', () async {
      var posts = 0;
      client = MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          return posts == 1
              ? http.Response(jsonEncode({'error': {'message': 'Invalid call_to_action', 'code': 100}}), 400)
              : http.Response(jsonEncode({'id': '111_5'}), 200);
        }
        return http.Response(jsonEncode({'data': []}), 200);
      });
      expect(await publishPost(page, 'Bài mới'), '111_5');
      expect(posts, 2);
    });

    test('hẹn giờ: tạo bài ẩn rồi máy chủ bot giữ lịch (không dùng lịch Facebook)', () async {
      final at = DateTime(2026, 12, 20, 19, 30);
      Map? sent;
      client = MockClient((r) async {
        sent = jsonDecode(r.body) as Map;
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      session.token = 'u';
      expect(await guardDuplicate(page, 'Sale', at, () async => '111_8'), '111_8');
      expect(sent, containsPair('action', 'post_schedule'));
      expect(sent, containsPair('op', 'add'));
      expect(sent, containsPair('postId', '111_8'));
      expect(sent, containsPair('at', at.toUtc().toIso8601String()));
    });

    test('hẹn giờ: rớt mạng lúc tạo bài ẩn → báo lỗi, không gửi lịch cho máy chủ', () async {
      var calls = 0;
      client = MockClient((r) async {
        calls++;
        return http.Response('{}', 200);
      });
      await expectLater(guardDuplicate(page, 'x', DateTime(2026, 12, 20), () => throw http.ClientException('reset')), throwsA(isA<http.ClientException>()));
      expect(calls, 0);
    });

    test('hẹn giờ: máy chủ không nhận lịch → xoá bài ẩn rồi báo lỗi', () async {
      final seen = <String>[];
      client = MockClient((r) async {
        seen.add(r.method);
        return r.method == 'DELETE' ? http.Response('{"success":true}', 200) : http.Response(jsonEncode({'error': 'denied'}), 200);
      });
      session.token = 'u';
      await expectLater(guardDuplicate(page, 'x', DateTime(2026, 12, 20), () async => '111_9'), throwsA(isA<ButtonUnavailable>()));
      expect(seen, ['POST', 'DELETE']);
    });

    test('bài nhiều ảnh: bước cuối hết giờ chờ nhưng đã lên → dùng bài đó', () async {
      client = MockClient((r) async => http.Response.bytes(utf8.encode(feedWith('Ảnh mới\n\n💬 Nhắn tin')), 200, headers: {'content-type': 'application/json; charset=UTF-8'}));
      expect(await guardDuplicate(page, 'Ảnh mới', null, () => throw TimeoutException('x')), '111_9');
    });
  });

  group('R4-03 Tin chat "chưa gửi được" vì rớt mạng nhưng Facebook đã nhận', () {
    Message mine(String t, [int min = 0]) => Message(t, '111', DateTime(2026, 12, 17, 23, min), const []);
    test('tải lại thấy thêm tin cùng chữ → coi là đã tới', () {
      final tried = mine('Dạ shop gửi giá ạ');
      final before = sameTextCount([mine('Dạ', 1)], tried, '111');
      expect(before, 0);
      expect(sameTextCount([mine('Dạ', 1), mine('Dạ shop gửi giá ạ', 2)], tried, '111') > before, isTrue);
    });
    test('đã có sẵn tin trùng chữ từ trước: phải có THÊM một tin mới tính là đã tới', () {
      final tried = mine('Dạ');
      final before = sameTextCount([mine('Dạ', 1)], tried, '111');
      expect(before, 1);
      expect(sameTextCount([mine('Dạ', 1)], tried, '111') > before, isFalse);
      expect(sameTextCount([mine('Dạ', 1), mine('Dạ', 3)], tried, '111') > before, isTrue);
    });
    test('tin cùng chữ cũ hơn 10 phút (lịch sử tải thêm) không tính', () {
      final tried = mine('Dạ', 30);
      expect(sameTextCount([mine('Dạ', 5), mine('Dạ', 10)], tried, '111'), 0);
      expect(sameTextCount([mine('Dạ', 5), mine('Dạ', 31)], tried, '111'), 1);
    });
    test('tin của khách cùng chữ không tính; tin chỉ ảnh không so', () {
      final tried = mine('ok');
      expect(sameTextCount([Message('ok', '999', DateTime(2026), const [])], tried, '111'), 0);
      expect(sameTextCount([mine('')], mine(''), '111'), 0);
    });
  });

  group('R4-04 Trả lời bình luận rớt mạng nhưng Facebook đã nhận', () {
    late http.Client old;
    setUp(() => old = client);
    tearDown(() => client = old);
    FbComment cm() => FbComment(page, '9_1', '9', '', 'u1', 'Lan', 'giá sao shop', DateTime(2026), false, false, 0);
    Map<String, String> utf = {'content-type': 'application/json; charset=UTF-8'};

    test('đã có trả lời của Page cùng chữ → coi là gửi xong (không mời gửi lại)', () async {
      client = MockClient((r) async {
        if (r.method == 'POST') throw http.ClientException('reset');
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'data': [
              {'message': 'Dạ inbox shop ạ', 'from': {'id': '111'}},
            ],
          })),
          200,
          headers: utf,
        );
      });
      await replyComment(cm(), 'Dạ inbox shop ạ');
    });

    test('chưa thấy trả lời → vẫn báo lỗi mạng; trả lời của khách cùng chữ không tính', () async {
      client = MockClient((r) async {
        if (r.method == 'POST') throw TimeoutException('x');
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'data': [
              {'message': 'Dạ inbox shop ạ', 'from': {'id': 'u1'}},
            ],
          })),
          200,
          headers: utf,
        );
      });
      await expectLater(replyComment(cm(), 'Dạ inbox shop ạ'), throwsA(isA<TimeoutException>()));
    });

    test('Facebook trả lỗi thật → báo lỗi, không dò', () async {
      var gets = 0;
      client = MockClient((r) async {
        if (r.method == 'GET') gets++;
        return http.Response(jsonEncode({'error': {'message': 'blocked', 'code': 368}}), 400);
      });
      await expectLater(replyComment(cm(), 'x'), throwsA(isA<ApiError>()));
      expect(gets, 0);
    });
  });

  group('R4-05 Cài đặt › Page đang quản lý mở lúc danh sách Page chưa tải xong', () {
    tearDown(() {
      session.hiddenPages = {};
      session.pages = [];
    });
    testWidgets('Page tải xong sau thì được tick sẵn (không hiện ô trống)', (t) async {
      session.hiddenPages = {};
      session.pages = [];
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PagePickerGroup()))));
      session.pages = [FbPage('1', 'Shop A', 't', ''), FbPage('2', 'Shop B', 't', '')];
      session.notifyListeners();
      await t.pump();
      final boxes = t.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).toList();
      expect(boxes.length, 2);
      expect(boxes.every((b) => b.value == true), isTrue, reason: 'trước đây 2 ô trống, bấm Áp dụng sau khi tick 1 Page sẽ ẩn Page kia');
      expect(find.text('Đã chọn 2/2'), findsOneWidget);
    });
    testWidgets('đang tick dở thì danh sách tải lại không xoá lựa chọn', (t) async {
      session.pages = [FbPage('1', 'Shop A', 't', ''), FbPage('2', 'Shop B', 't', '')];
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PagePickerGroup()))));
      await t.tap(find.text('Shop B'));
      await t.pump();
      session.pages = [FbPage('1', 'Shop A', 't', ''), FbPage('2', 'Shop B', 't', ''), FbPage('3', 'Shop C', 't', '')];
      session.notifyListeners();
      await t.pump();
      expect(find.text('Đã chọn 1/3'), findsOneWidget);
    });
  });

  group('R4-11 Hai lần ghi kho cùng lúc (cùng danh sách) không làm mất dữ liệu', () {
    late http.Client old;
    setUp(() => old = client);
    tearDown(() => client = old);
    test('2 lần lưu đơn song song → cả 2 đơn còn trong kho', () async {
      Map<String, dynamic> store = {};
      client = MockClient((req) async {
        final b = jsonDecode(req.body) as Map;
        if (b['action'] == 'vault_set') {
          await Future.delayed(const Duration(milliseconds: 20)); // máy chủ ghi chậm
          store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
        }
        return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      Cloud.data = {};
      await Cloud.load('tok-r4');
      await Future.wait([
        Cloud.saveList('orders', upsert: [{'id': 'o1', 'x': 1}]),
        Cloud.saveList('orders', upsert: [{'id': 'o2', 'x': 2}]),
      ]);
      final ids = ((store['orders']?['value']?['items'] as List?) ?? []).map((o) => (o as Map)['id']).toSet();
      expect(ids, {'o1', 'o2'}, reason: 'trước đây lần lưu sau gộp từ bản cũ, xoá mất đơn o1');
    });
    test('kết quả tải cũ về muộn không đè bản vừa lưu', () async {
      client = MockClient((req) async => http.Response(
        jsonEncode({
          'data': {
            'orders': {
              'at': 100,
              'value': {'items': [], 'gone': {}},
            },
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ));
      Cloud.token = 'tok-r4c';
      Cloud.data = {
        'orders': {
          'at': 200,
          'value': {
            'items': [
              {'id': 'o9'},
            ],
          },
        },
      };
      await Cloud.load('tok-r4c');
      expect(Cloud.items('orders').map((o) => o['id']), ['o9']);
    });
    test('một lần lưu lỗi không chặn các lần sau', () async {
      var n = 0;
      Map<String, dynamic> store = {};
      client = MockClient((req) async {
        final b = jsonDecode(req.body) as Map;
        if (b['action'] == 'vault_set' && n++ == 0) return http.Response(jsonEncode({'error': 'loi'}), 200);
        if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
        return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      Cloud.data = {};
      await Cloud.load('tok-r4b');
      final a = Cloud.saveList('orders', upsert: [{'id': 'o1'}]);
      final b = Cloud.saveList('orders', upsert: [{'id': 'o2'}]);
      await expectLater(a, throwsA(isA<ApiError>()));
      await b;
      expect(((store['orders']?['value']?['items'] as List?) ?? []).length, 1);
    });
  });

  group('R4-14 Bài có nút đăng ngay: rớt mạng ở bước bật bài', () {
    late http.Client old;
    setUp(() => old = client);
    tearDown(() => client = old);
    Future<(int, int)> run(List<bool> publishFails) async {
      SharedPreferences.setMockInitialValues({'adAccountId': 'act_9'});
      var creatives = 0, publishes = 0;
      client = MockClient((r) async {
        final u = r.url.toString();
        http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
        if (u.contains('/me/permissions')) {
          return j({
            'data': [
              {'permission': 'ads_management', 'status': 'granted'},
            ],
          });
        }
        if (u.contains('/adcreatives')) {
          creatives++;
          return j({'id': 'cr1'});
        }
        if (u.contains('/cr1')) return j({'effective_object_story_id': '1_55'});
        if (r.method == 'POST' && r.url.path.endsWith('/1_55')) {
          final fail = publishes < publishFails.length && publishFails[publishes];
          publishes++;
          if (fail) throw http.ClientException('reset');
          return j({'success': true});
        }
        return http.Response('{}', 404);
      });
      return (creatives, publishes);
    }

    test('lần bật đầu rớt mạng → bật lại đúng bài đó, không tạo bài thứ hai', () async {
      await run([true]);
      expect(await publishWithButton(page, 'utR4', 'Bài', poll: Duration.zero), '1_55');
    });
    test('rớt mạng cả 2 lần → báo "có thể vẫn đã lên"', () async {
      await run([true, true]);
      await expectLater(publishWithButton(page, 'utR4b', 'Bài', poll: Duration.zero), throwsA(isA<PostUncertain>()));
    });
  });
}
