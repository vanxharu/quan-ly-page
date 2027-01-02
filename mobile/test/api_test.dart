import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/testsend.dart';
import 'package:quanlypage/update.dart';

void main() {
  test('API key Baostar không gửi qua http thường', () => expect(Baostar('k', 'http://smm.baostar.net/api/v2').call('balance'), throwsA(isA<ApiError>())));

  test('Baostar wrapper and errors', () {
    expect(
      unwrapSmm({
        'success': true,
        'data': {'order': 9},
      }),
      {'order': 9},
    );
    expect(unwrapSmm({'order': 5}), {'order': 5});
    expect(() => unwrapSmm({'success': false, 'message': 'Sai key'}), throwsA(predicate((e) => '$e' == 'Baostar: Sai key')));
    expect(() => unwrapSmm({'error': 'Not enough funds'}), throwsA(isA<ApiError>()));
  });

  test('service list shapes', () {
    final a = parseServices([
      {'service': 1, 'name': 'Like FB', 'category': 'Facebook', 'rate': '12000', 'min': '50', 'max': 10000},
    ]);
    expect(a.single.id, '1');
    expect(a.single.rate, 12000);
    expect(a.single.min, 50);
    expect(a.single.cost(500), 6000);
    expect(
      parseServices({
        'data': [
          {'id': 2, 'name': 'x'},
        ],
      }).single.id,
      '2',
    );
    expect(
      parseServices({
        '3': {'service': 3, 'name': 'Bình luận FB'},
      }).single.needsComments,
      true,
    );
    expect(parseServices('oops'), isEmpty);
    // Giá API theo USD (giá /1000 phần lớn < 100) → nhân tỉ giá như PC.
    final usd = parseServices([
      {'service': 1, 'rate': '0.45'},
      {'service': 2, 'rate': 2},
    ], usdRate: 25000);
    expect(usd.first.rate, 11250);
    expect(usd.first.cost(1000), 11250);
  });

  test('add order sends key/action and reads order id', () async {
    Map? sent;
    client = MockClient((r) async {
      sent = jsonDecode(r.body);
      return http.Response(
        jsonEncode({
          'success': true,
          'data': {'order': 777},
        }),
        200,
      );
    });
    final id = await Baostar('K').add(SmmService('15', 'Like', '', 1000, 10, 100), 'https://fb.com/x', 20);
    expect(id, '777');
    expect(sent, {'key': 'K', 'action': 'add', 'service': 15, 'link': 'https://fb.com/x', 'quantity': 20});
  });

  test('conversation picks the customer, Graph error code surfaces', () async {
    final page = FbPage('P', 'Shop', 'pt', '');
    final c = Conversation.fromJson(page, {
      'id': 't1',
      'updated_time': '2026-12-14T10:00:00+0000',
      'unread_count': 2,
      'participants': {
        'data': [
          {'id': 'P', 'name': 'Shop'},
          {'id': 'U', 'name': 'Lan'},
        ],
      },
    });
    expect(c.customerId, 'U');
    expect(c.customerName, 'Lan');
    client = MockClient(
      (r) async => http.Response(
        jsonEncode({
          'error': {'message': 'expired', 'code': 190},
        }),
        400,
      ),
    );
    expect(() => loadConversations(page), throwsA(predicate((e) => e is ApiError && e.tokenExpired)));
  });

  test('merge: server row gives avatar, newer Graph wins text, newest first', () {
    final p = FbPage('P', 'Shop', 't', '');
    final server = [
      Conversation.fromRow(p, {'psid': 'U', 'name': 'Lan', 'pic': 'pic.jpg', 'last_text': 'cũ', 'last_at': '2026-12-14T10:00:00Z', 'unread': 1}),
      Conversation.fromRow(p, {'psid': 'V', 'name': 'Minh', 'last_text': 'hi', 'last_at': '2026-12-14T09:00:00Z'}),
    ];
    final graph = [Conversation(p, 't_1', 'mới', 'U', 'Lan', DateTime.parse('2026-12-14T11:00:00Z'), 2)];
    final m = mergeConversations(server, graph);
    expect(m.map((c) => c.customerId), ['U', 'V']);
    expect(m.first.id, 't_1');
    expect(m.first.pic, 'pic.jpg');
    expect(m.first.snippet, 'mới');
    expect(m.first.unread, 2);
    final back = Conversation.fromRow(p, m.first.toRow());
    expect([back.id, back.customerName, back.pic, back.snippet], ['t_1', 'Lan', 'pic.jpg', 'mới']);
    // Lọc "Chưa trả lời" / "24h" cần mốc này khi mở app từ bộ nhớ đệm.
    m.first.lastCustomer = DateTime.parse('2026-12-14T10:30:00Z');
    m.first.botPaused = DateTime.parse('2026-12-14T12:00:00Z');
    final again = Conversation.fromRow(p, m.first.toRow());
    expect(again.lastCustomer?.toUtc(), m.first.lastCustomer);
    expect(again.botPaused?.toUtc(), m.first.botPaused);
    expect(Conversation.fromRow(p, m.last.toRow()).lastCustomer, null);
  });

  test('merge: same timestamp keeps unread cleared by opening the chat', () {
    final p = FbPage('P', 'Shop', 't', '');
    final opened = Conversation(p, 't_1', 'hi', 'U', 'Lan', DateTime.parse('2026-12-14T11:00:00Z'), 0);
    final again = Conversation(p, 't_1', 'hi', 'U', 'Lan', DateTime.parse('2026-12-14T11:00:00Z'), 3);
    expect(mergeConversations([opened], [again]).first.unread, 0);
    final newer = Conversation(p, 't_1', 'mới', 'U', 'Lan', DateTime.parse('2026-12-14T11:05:00Z'), 1);
    expect(mergeConversations([opened], [newer]).first.unread, 1);
  });

  test('convSignature: same poll result = same signature, any visible change differs', () {
    final p = FbPage('P', 'Shop', 't', '');
    Conversation conv([int unread = 0, String text = 'hi']) => Conversation(p, 't_1', text, 'U', 'Lan', DateTime.parse('2026-12-14T11:00:00Z'), unread);
    final base = [conv()], sig = convSignature(base);
    expect(convSignature(mergeConversations(base, [conv()])), sig);
    expect(convSignature([conv(2)]), isNot(sig));
    expect(convSignature([conv(0, 'mới')]), isNot(sig));
    expect(convSignature([conv()..pic = 'a.jpg']), isNot(sig));
    final two = [conv(), Conversation(p, '', 'x', 'V', 'Minh', DateTime(2026), 0)];
    expect(convSignature(two), isNot(convSignature(two.reversed)));
  });

  test('latestAt', () {
    expect(latestAt(const []), null);
    final a = DateTime(2026, 1, 2), b = DateTime(2026, 1, 3);
    expect(latestAt([Message('', 'x', b, const []), Message('', 'x', a, const [])]), b);
  });

  test('vault templates, variables, Baostar key', () {
    final v = Vault.fromData({
      'tpl': {
        'at': 1,
        'value': {
          'templates': [
            {'title': 'Giá', 'shortcut': '/gia', 'content': 'Chào {tên_khách}, hotline {hotline} {chưa_có}'},
          ],
        },
      },
      'vars': {
        'at': 1,
        'value': {'hotline': '0899'},
      },
      'svc': {
        'at': 1,
        'value': {'apiKey': 'KEY', 'apiUrl': 'https://smm.baostar.net/api/v2'},
      },
    });
    expect(v.templates.single.shortcut, 'gia');
    expect(fillTemplate(v.templates.single.content, 'Lan', v.vars), 'Chào Lan, hotline 0899 {chưa_có}');
    expect(v.baostarKey, 'KEY');
    expect(Vault.fromData({}).templates, isEmpty);
  });

  test('update picks the highest android build with an apk', () {
    final r = latestRelease([
      {
        'tag_name': 'v1.0.229',
        'assets': [
          {'browser_download_url': 'x.exe'},
        ],
      },
      {
        'tag_name': 'android-1.0.8',
        'assets': [
          {'browser_download_url': 'https://g/a8.apk'},
        ],
      },
      {
        'tag_name': 'android-1.0.12',
        'assets': [
          {'browser_download_url': 'https://g/a12.apk'},
        ],
      },
      {
        'tag_name': 'android-1.0.13',
        'draft': true,
        'assets': [
          {'browser_download_url': 'https://g/a13.apk'},
        ],
      },
    ])!;
    expect([r.build, r.name, r.apk], [12, '1.0.12', 'https://g/a12.apk']);
    expect(latestRelease([]), isNull);
    final split = [
      {
        'tag_name': 'android-1.0.40',
        'assets': [
          {'browser_download_url': 'https://g/QuanLyPage-1.0.40-arm64-v8a.apk'},
          {'browser_download_url': 'https://g/QuanLyPage-1.0.40-armeabi-v7a.apk'},
        ],
      },
    ];
    expect(latestRelease(split, 'armeabi-v7a')!.apk, 'https://g/QuanLyPage-1.0.40-armeabi-v7a.apk');
    expect(latestRelease(split, 'x86_64')!.apk, 'https://g/QuanLyPage-1.0.40-arm64-v8a.apk');
  });

  test('test menu fits Facebook limits', () {
    final m = menuMessages([
      {'type': 'reply', 'title': 'Tên nút dài hơn hai mươi ký tự', 'value': 'ok'},
      {'type': 'url', 'title': 'Web', 'value': 'shop.vn'},
    ]);
    final buttons = (m.single['attachment'] as Map)['payload']['buttons'] as List;
    expect(buttons.length, 1, reason: 'bad link skipped');
    expect('${buttons.single['title']}'.length, 20);
    expect(
      iceMessage([
        {'question': 'Q', 'flow_id': ''},
      ])['quick_replies'][0]['payload'],
      'TEXT:Q',
    );
  });

  test('fbProfileLink keeps only real profile links', () {
    expect(fbProfileLink('https://www.facebook.com/profile.php?id=100012345678'), 'https://www.facebook.com/profile.php?id=100012345678');
    expect(fbProfileLink('https://m.facebook.com/nguyen.van/'), 'https://www.facebook.com/nguyen.van');
    expect(fbProfileLink('https://www.facebook.com/groups'), '');
    expect(fbProfileLink('http://evil.com/x'), '');
  });

  test('Baostar status info and refill', () async {
    final sent = <Map>[];
    client = MockClient((r) async {
      final b = jsonDecode(r.body) as Map;
      sent.add(b);
      return http.Response(
        jsonEncode(b['action'] == 'status' ? {'status': 'In progress', 'start_count': '100', 'remains': '40'} : {'refill': b['order'] == 1 ? 9 : 0}),
        200,
      );
    });
    expect((await Baostar('K').statusInfo('5'))['remains'], '40');
    expect(await Baostar('K').status('5'), 'In progress · còn 40');
    expect(await Baostar('K').refill('1'), '9');
    expect(sent.last, {'key': 'K', 'action': 'refill', 'order': 1});
    expect(() => Baostar('K').refill('2'), throwsA(isA<ApiError>()));
  });

  test('orderLinksIn: link chia sẻ + link thật cùng bài trong 1 tin → 1 link', () {
    expect(orderLinksIn('https://www.facebook.com/share/r/1GDdpGVMCz/?mibextid=wwXIfr\nhttps://www.facebook.com/reel/2881557124141651/'), [
      'https://www.facebook.com/reel/2881557124141651/',
    ]);
    expect(orderLinksIn('https://www.facebook.com/share/v/1A8XESjnQ5/ https://www.facebook.com/reel/1658851535360349/'), [
      'https://www.facebook.com/reel/1658851535360349/',
    ]);
    expect(orderLinksIn('https://www.facebook.com/share/p/1CPUyr/'), ['https://www.facebook.com/share/p/1CPUyr/']);
    expect(orderLinksIn('fb.com/a/posts/1 fb.com/b/posts/2'), ['https://fb.com/a/posts/1', 'https://fb.com/b/posts/2']);
    expect(orderLinksIn('vt.tiktok.com/ZS1/ https://www.facebook.com/reel/9/'), ['https://vt.tiktok.com/ZS1/', 'https://www.facebook.com/reel/9/']);
  });

  test('linksIn: link có và thiếu https, bỏ dấu câu cuối', () {
    expect(linksIn('like giúp e bài này https://www.facebook.com/abc/posts/1, cảm ơn'), ['https://www.facebook.com/abc/posts/1']);
    expect(linksIn('fb.com/trang.ban (nick e) và vt.tiktok.com/ZS123/.'), ['https://fb.com/trang.ban', 'https://vt.tiktok.com/ZS123/']);
    expect(linksIn('www.youtube.com/watch?v=x'), ['https://www.youtube.com/watch?v=x']);
    expect(linksIn('không có link nào, gmail.com'), isEmpty);
  });

  test('changelog: bản Android có ghi chú, mới nhất trước', () {
    final log = changelog([
      {'tag_name': 'v1.0.160', 'body': 'Bản Windows v1.0.160'},
      {'tag_name': 'android-1.0.198', 'body': '- Vòng lặp 4\n\n---\nCài tay', 'published_at': '2026-12-16T07:12:36Z'},
      {'tag_name': 'android-1.0.202', 'body': '- Nhãn Meta\n\n---\nCài tay', 'published_at': '2026-12-16T08:46:42Z'},
      {'tag_name': 'android-1.0.40', 'body': 'Cài tay thì đa số điện thoại tải tệp arm64-v8a'},
      {'tag_name': 'android-1.0.203', 'draft': true, 'body': '- Nháp\n---\nx'},
    ]);
    expect(log.map((e) => e.name), ['1.0.202', '1.0.198']);
    expect(log.first.build, 202);
    expect(log.first.notes, '- Nhãn Meta');
    expect(log.first.date, isNotNull);
    expect(changelog([]), isEmpty);
    expect(buildOf('1.0.202'), 202);
    expect(buildOf('x'), 0);
  });

  test('releaseNotes: lấy phần có gì mới, bỏ hướng dẫn cài tay', () {
    expect(releaseNotes('- Bot: nút Tự đặt đơn\n- Cài đặt bot: số giây\n\n---\nCài tay thì...'), '- Bot: nút Tự đặt đơn\n- Cài đặt bot: số giây');
    expect(releaseNotes('Cài tay thì đa số điện thoại tải tệp arm64-v8a'), '');
    expect(releaseNotes('\r\n---\r\nCài tay'), '');
  });
  test('withBotText: tin nút / thẻ lấy chữ máy chủ bot lưu gần cùng lúc', () {
    final t = DateTime(2026, 12, 16, 12, 28);
    final graph = [
      Message('Dạ chào', 'P', t, const []),
      Message('', 'P', t.add(const Duration(seconds: 2)), const [], id: 'm2'),
      Message('', 'U', t, const []),
      Message('', 'P', t.add(const Duration(hours: 1)), const []),
      Message('👇 Chọn tiếp nhé', 'P', t.add(const Duration(seconds: 5)), const []),
    ];
    final server = [
      Message('Dạ chào', 'P', t.add(const Duration(seconds: 1)), const []),
      Message('🃏 FB\n[Xem]', 'P', t.add(const Duration(seconds: 4)), const []),
      Message('👇 Chọn tiếp nhé\n[Đặt đơn] [Gặp nhân viên]', 'P', t.add(const Duration(seconds: 6)), const []),
    ];
    final out = withBotText(graph, server, 'P');
    expect(out.map((m) => m.text), ['Dạ chào', '🃏 FB\n[Xem]', '', '', '👇 Chọn tiếp nhé\n[Đặt đơn] [Gặp nhân viên]']);
    expect(out[1].id, 'm2');
  });
  test('SentBot: tin có nút app tự gửi hiện lại chữ + nút khi tải từ Facebook (không cần máy chủ bot), khớp theo mã tin', () async {
    client = MockClient((r) async {
      if (r.url.path.endsWith('messenger_profile')) return http.Response('{"error":{"message":"x","code":200}}', 400);
      return http.Response('{"message_id":"m_9"}', 200);
    });
    final c = Conversation(FbPage('P', 'Shop', 't', ''), '', '', 'U1', 'Lan', DateTime.now(), 0);
    final other = Conversation(FbPage('P', 'Shop', 't', ''), '', '', 'U2', 'Minh', DateTime.now(), 0);
    await sendUrlButton(c, 'Báo giá DVABC', '📋 Copy STK', 'https://vanxharu.github.io/quan-ly-page/copy.html');
    expect(SentBot.of(other), isEmpty, reason: 'mỗi khách một danh sách');
    // Facebook trả tin rỗng; giờ trên Facebook lệch 5 phút so với điện thoại vẫn khớp nhờ mã tin.
    final graph = [Message('', 'P', DateTime.now().add(const Duration(minutes: 5)), const [], id: 'm_9')];
    final out = withBotText(graph, SentBot.of(c), 'P');
    expect(out.single.text, 'Báo giá DVABC\n[📋 Copy STK]');
    expect(out.single.id, 'm_9');
    final b = botParts(out.single.text);
    expect([b.text, b.buttons], ['Báo giá DVABC', ['📋 Copy STK']]);
  });
  test('botParts: tách nút / thẻ của tin bot, chữ thường giữ nguyên', () {
    expect(botParts('Dạ chào').text, 'Dạ chào');
    final b = botParts('👇 Chọn tiếp nhé\n[Đặt đơn] [Xem nền tảng khác] [Gặp nhân viên]');
    expect(b.text, '👇 Chọn tiếp nhé');
    expect(b.buttons, ['Đặt đơn', 'Xem nền tảng khác', 'Gặp nhân viên']);
    final c = botParts('🃏 Facebook\n[Xem giá] [Đặt]\n🃏 TikTok\n🃏 Shopee\n[Xem giá]');
    expect(c.text, '');
    expect(c.cards.map((x) => x.title), ['Facebook', 'TikTok', 'Shopee']);
    expect(c.cards.map((x) => x.buttons), [
      ['Xem giá', 'Đặt'],
      <String>[],
      ['Xem giá'],
    ]);
    for (final t in ['[ảnh]', 'Gửi bạn\n[ảnh] đây nhé', 'Giá\n[a] b [c]', 'Dòng 1\n[a]\nDòng 3', '🃏 A\nchữ thường']) {
      final p = botParts(t);
      expect([p.text, p.buttons.length, p.cards.length], [t, 0, 0], reason: t);
    }
  });

  test('trang cá nhân khách: UID thật trong link hội thoại, như Business Suite', () async {
    expect(uidFromThreadLink('https://business.facebook.com/latest/inbox/all?asset_id=P&selected_item_id=100012345678901', '2600001'), '100012345678901');
    expect(uidFromThreadLink('/messages/t/100012345678901/', '2600001'), '100012345678901');
    expect(uidFromThreadLink('/Shop/manager/messages/?threadid=user%3A100012345678901&folder=inbox', '2600001'), '100012345678901');
    expect(uidFromThreadLink('/messages/t/2600001', '2600001'), ''); // chỉ là PSID
    expect(uidFromThreadLink('https://evil.example/messages/t/100012345678901', '2600001'), '');
    expect(uidFromThreadLink(null, '2600001'), '');

    final p = FbPage('P', 'Shop', 't', '');
    client = MockClient((r) async {
      if (r.url.path.endsWith('/2600001'))
        return http.Response(
          jsonEncode({
            'error': {'message': 'no link', 'code': 100},
          }),
          400,
        );
      if (r.url.path.endsWith('/t_1')) return http.Response(jsonEncode({'id': 't_1', 'link': '/Shop/inbox/?selected_item_id=100012345678901'}), 200);
      return http.Response('{}', 404);
    });
    final c = Conversation(p, 't_1', 'hi', '2600001', 'Lan', DateTime.parse('2026-12-14T11:00:00Z'), 0);
    expect(await customerProfileLink(c), 'https://www.facebook.com/profile.php?id=100012345678901');
  });
}
