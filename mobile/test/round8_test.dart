import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/flows.dart';
import 'package:quanlypage/comments.dart';

void main() {
  test('R5-12 parseAsk đọc trọn số có nhiều nhóm nghìn', () {
    expect(parseAsk(['2.500.000 view']).$2, 2500000);
    expect(parseAsk(['1.000.000 view']).$2, 1000000);
    expect(parseAsk(['view 1.200.000']).$2, 1200000);
    expect(parseAsk(['1.000 like']).$2, 1000);
    expect(parseAsk(['70k 1k follow']).$2, 1000);
    expect(parseAsk(['1,5k follow']).$2, 1500);
    expect(parseAsk(['10k like']).$2, 10000);
  });

  test('R5-14 so trùng link: bỏ www./m./mã theo dõi, giữ v= / id=', () {
    expect(normLink('https://m.facebook.com/abc/posts/1?mibextid=xyz'), normLink('https://www.facebook.com/abc/posts/1/'));
    expect(normLink('http://facebook.com/abc/posts/1'), normLink('https://www.facebook.com/abc/posts/1'));
    expect(normLink('https://www.youtube.com/watch?v=AAA&si=1'), isNot(normLink('https://www.youtube.com/watch?v=BBB')));
    expect(normLink('https://www.youtube.com/watch?si=2&v=AAA'), normLink('https://youtube.com/watch?v=AAA'));
    expect(normLink('https://facebook.com/profile.php?id=1'), isNot(normLink('https://facebook.com/profile.php?id=2')));
    final orders = <Map>[
      {'link': 'https://www.youtube.com/watch?v=AAA', 'serviceId': '9', 'at': DateTime.now().millisecondsSinceEpoch, 'providerOrderId': 1},
    ];
    expect(dupOf({'link': 'https://youtube.com/watch?v=BBB', 'serviceId': '9'}, orders: orders, quotes: const []), isEmpty);
    expect(dupOf({'link': 'https://m.youtube.com/watch?v=AAA&si=x', 'serviceId': '9'}, orders: orders, quotes: const []), isNotEmpty);
    expect(linkState('https://www.youtube.com/watch?v=AAA&feature=share', orders: orders, quotes: const []).$1, 'done');
  });

  test('R5-17 tin dài hơn 2000 ký tự chia ở cuối dòng, không mất chữ', () {
    expect(splitMessage('ngắn'), ['ngắn']);
    final lines = [for (var i = 0; i < 60; i++) '• Dòng $i https://facebook.com/abc/posts/${'9' * 20} · SL 1.000'];
    final text = lines.join('\n');
    expect(text.length, greaterThan(2000));
    final parts = splitMessage(text);
    expect(parts.length, greaterThan(1));
    expect(parts.every((p) => p.length <= 2000), isTrue);
    expect(parts.join('\n'), text);
    final emoji = '😀' * 1500; // 3000 đơn vị UTF-16, không có chỗ xuống dòng
    final e = splitMessage(emoji);
    expect(e.every((p) => p.length <= 2000 && !p.codeUnitAt(p.length - 1).toRadixString(16).startsWith('d8')), isTrue);
    expect(e.join(), emoji);
  });

  test('R5-18 cập nhật trạng thái dùng bản đơn mới nhất: máy chủ đã báo khách thì không báo lại', () async {
    final old = client;
    addTearDown(() => client = old);
    final store = {
      'orders': {
        'at': 5,
        'value': {
          'items': [
            {'id': 'o1', 'status': 'done', 'doneSentAt': 123, 'psid': 'p', 'pageKey': '1', 'updatedAt': 5},
          ],
        },
      },
    };
    client = MockClient((req) async => http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    Cloud.data = {};
    await Cloud.load('tok-r518');
    final stale = <Map>[
      {'id': 'o1', 'status': 'done', 'doneSentAt': 0, 'psid': 'p', 'pageKey': '1'},
      {'id': 'o2', 'status': 'done', 'doneSentAt': 0, 'psid': 'q', 'pageKey': '1'},
    ];
    final fresh = await freshOrders(stale);
    expect(fresh.first['doneSentAt'], 123);
    expect(identical(fresh[1], stale[1]), isTrue);
    var sent = 0;
    await tellDoneOrders([fresh.first], send: (o, t) async => ++sent > 0);
    expect(sent, 0);
  });

  test('R5-19 giờ hẹn Graph dạng số / chuỗi số / chuỗi giờ đều đọc được', () {
    final t = DateTime.utc(2026, 12, 20, 3);
    final sec = t.millisecondsSinceEpoch ~/ 1000;
    expect(graphTime(sec), t.toLocal());
    expect(graphTime('$sec'), t.toLocal());
    expect(graphTime('2026-12-20T03:00:00+0000'), t.toLocal());
    expect(graphTime(null), isNull);
    final page = FbPage('1', 'P', 't', '');
    expect(PagePost.fromJson(page, {'id': '1_2', 'scheduled_publish_time': '2026-12-20T03:00:00+0000', 'created_time': '2026-12-01T00:00:00+0000'}, scheduled: true).at, t.toLocal());
  });

  test('R5-21 savedFlowId: kịch bản mới đã lên máy chủ (khoá đổi thứ tự) thì nhận ra, khác bước thì không', () {
    final f = {
      'name': 'Chào',
      'steps': [
        {'id': 's1', 'text': 'Xin chào', 'buttons': [{'title': 'A', 'next': 's2'}]},
      ],
    };
    final server = <Map>[
      {'id': 'f9', 'name': 'Chào', 'steps': [{'buttons': [{'next': 's2', 'title': 'A'}], 'text': 'Xin chào', 'id': 's1'}]},
    ];
    expect(savedFlowId(server, f), 'f9');
    expect(savedFlowId([{'id': 'f1', 'name': 'Chào', 'steps': [{'id': 's1', 'text': 'Khác'}]}], f), isNull);
    expect(savedFlowId(const [], f), isNull);
  });

  test('Cải tiến: lọc bình luận chưa trả lời', () {
    final page = FbPage('9', 'Shop', 't', '');
    FbComment cm(String from, int replies) => FbComment(page, 'c', 'p', '', from, 'Lan', 'giá?', DateTime(2026), false, false, replies);
    expect(needsReply(cm('u1', 0)), isTrue);
    expect(needsReply(cm('u1', 2)), isFalse);
    expect(needsReply(cm('9', 0)), isFalse); // bình luận của chính Page
    expect(needsReply(cm('u1', 0)..privateSent = true), isFalse);
  });

  test('Cải tiến: tìm đơn / báo giá theo link', () {
    final o = {'customer': {'name': 'Lan'}, 'payCode': 'DVAB', 'link': 'https://www.facebook.com/shopabc/posts/123'};
    final q = {'customer': {'name': 'Minh'}, 'lines': [{'link': 'https://tiktok.com/@minh/video/987'}]};
    expect(orderMatches(o, 'shopabc'), isTrue);
    expect(orderMatches(o, 'lan posts/123'), isTrue);
    expect(orderMatches(q, '987'), isTrue);
    expect(orderMatches(q, 'shopabc'), isFalse);
    expect(orderMatches(o, 'https://m.facebook.com/shopabc/posts/123?mibextid=xyz'), isTrue);
  });
}
