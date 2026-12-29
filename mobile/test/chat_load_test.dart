// Tải tin nhắn khi mạng chập chờn: đường truyền treo / chết thì hỏi lại bằng kết nối mới; mở chat hiện ngay tin đã có sẵn.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/inbox.dart';
import 'package:quanlypage/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

final page = FbPage('P', 'Shop', 't', '');
http.Response ok(Object j) => http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json; charset=utf-8'});
Map msg(String t, [String from = 'u', String at = '2026-12-29T05:00:00+0000']) => {'id': 'm_$t', 'message': t, 'from': {'id': from}, 'created_time': at};
Conversation conv([String id = 't_u']) => Conversation(page, id, 'tin cuối', 'u', 'Lan', DateTime(2026, 12, 29), 0, 'x');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    client = http.Client();
    freshClient = () => client;
  });

  testWidgets('Đường truyền treo: 5 giây sau hỏi lại bằng kết nối mới, không đợi 20 giây', (t) async {
    client = MockClient((_) => Completer<http.Response>().future);
    freshClient = () => MockClient((_) async => ok({'data': [msg('chào shop')]}));
    List<Message>? got;
    unawaited(loadMessages(conv()).then((r) => got = r.$1));
    await t.pump(const Duration(seconds: 4));
    expect(got, isNull);
    await t.pump(const Duration(seconds: 2));
    expect(got?.single.text, 'chào shop');
    await t.pump(const Duration(seconds: 20)); // lượt đầu hết giờ muộn: không thành lỗi rơi ra ngoài
  });

  test('Đường truyền chết: thử lại ngay; mất mạng hẳn vẫn báo lỗi; mạng tốt chỉ hỏi một lần', () async {
    var fresh = 0;
    client = MockClient((_) async => throw http.ClientException('Connection closed'));
    freshClient = () => MockClient((_) async {
      fresh++;
      return ok({'data': [msg('a')]});
    });
    expect((await loadMessages(conv())).$1.single.text, 'a');
    freshClient = () => MockClient((_) async => throw http.ClientException('mất mạng'));
    await expectLater(loadMessages(conv()), throwsA(isA<http.ClientException>()));
    client = MockClient((_) async => ok({'data': []}));
    await loadMessages(conv());
    expect(fresh, 1);
  });

  test('Nhãn dán like: chỉ hiện hình, không in link, không thành link đặt đơn hay ảnh chuyển khoản', () async {
    const pic = 'https://scontent.fsgn5-2.fna.fbcdn.net/v/t39.1997-6/39178562_n.png?stp=cp0_dst-png&oe=6B397C8B', post = 'https://www.facebook.com/reel/123';
    Map share(String id, String link, [List atts = const []]) => {
      ...msg(id),
      'message': '',
      'shares': {'data': [{'link': link}]},
      'attachments': {'data': atts},
    };
    client = MockClient((_) async => ok({'data': [share('c', post), share('b', pic), share('a', pic, [{'image_data': {'url': '$pic&x=1'}}])]}));
    final (list, _) = await loadMessages(conv());
    expect(list.map((m) => m.text), ['', '', post]); // bài khách chia sẻ vẫn giữ link
    expect(list.map((m) => m.images), [['$pic&x=1'], [pic], <String>[]]);
    expect(customerSaysPaid({'sentAt': 1}, list), isFalse);
    expect(customerSaysPaid({'sentAt': 1}, [Message('', 'u', DateTime(2026, 12, 29), ['https://scontent.fbcdn.net/v/t1.15752-9/bill.jpg'])]), isTrue);
  });

  test('Chưa biết mã hội thoại: một lượt hỏi lấy cả mã và tin, giữ link tin cũ hơn', () async {
    final urls = <Uri>[];
    client = MockClient((r) async {
      urls.add(r.url);
      return ok({'data': [{'id': 't_9', 'messages': {'data': [msg('mới'), msg('cũ', 'P')], 'paging': {'next': 'https://graph.facebook.com/next'}}}]});
    });
    final c = conv('');
    final (list, next) = await loadMessages(c);
    expect(urls, hasLength(1));
    expect(c.id, 't_9');
    expect(list.map((m) => m.text), ['cũ', 'mới']);
    expect(next, 'https://graph.facebook.com/next');
  });

  testWidgets('Mở chat: hiện ngay tin có sẵn; rớt mạng thì tự thử lại và có nút Tải lại', (t) async {
    var online = false;
    client = MockClient((r) async {
      if (r.url.host.contains('supabase')) return http.Response('{}', 402);
      if (!online) throw http.ClientException('mất mạng');
      return ok({'data': r.url.path.endsWith('/messages') ? [msg('tin đầy đủ')] : []});
    });
    freshClient = () => client;
    session.token = 'x';
    session.allPages = [page];
    session.vault = Vault([], {}, '', '');
    final c = conv()..lastFew = [Message('giá sao shop', 'u', DateTime(2026, 12, 29, 9), const []), Message('dạ 50k', 'P', DateTime(2026, 12, 29, 10), const [])];
    await t.pumpWidget(MaterialApp(home: ChatScreen(c)));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('giá sao shop'), findsOneWidget);
    expect(find.textContaining('dạ 50k'), findsOneWidget);
    expect(find.text('Tải lại'), findsOneWidget);
    online = true;
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('tin đầy đủ'), findsOneWidget);
    expect(find.text('Tải lại'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });
}
