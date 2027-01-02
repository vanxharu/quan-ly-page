import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/flows.dart' show sampleFlows;
import 'package:quanlypage/ticket.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final px = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
  final page = FbPage('1', 'Tăng Tương Tác,Tăng Follow,Tăng Like Facebook TikTok Uy Tín', 'tok', 'https://pic.test/a.png');
  final at = DateTime(2026, 12, 23, 5, 52).millisecondsSinceEpoch;
  Map l(String n, int q, int s, [String u = 'https://www.facebook.com/lan.nguyen']) => {'displayName': n, 'serviceName': 'x', 'qty': q, 'sell': s, 'link': u};
  Map quote([Map x = const {}]) => {
    'customer': {'name': 'Lan'},
    'payCode': 'DVABC234',
    'expiresAt': at,
    'sell': 37500,
    'lines': [l('Theo dõi', 1000, 25000), l('Like bài viết', 500, 12500, 'https://www.facebook.com/lan.nguyen/posts/122?mibextid=zz')],
    ...x,
  };
  Map order(String id, String st, int start, int left) => {
    ...l('Theo dõi', 1000, 0), 'customer': {'name': 'Lan'}, 'providerOrderId': id, 'status': st, 'startCount': start, 'remains': left, 'completedAt': at, //
  };
  final sent = <String>[];
  var qrOk = true;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final f = FontLoader('Be Vietnam Pro');
    for (final w in ['SemiBold', 'Bold', 'ExtraBold']) {
      f.addFont(File('fonts/BeVietnamPro-$w.ttf').readAsBytes().then(ByteData.sublistView));
    }
    await f.load();
  });
  setUp(() {
    sent.clear();
    qrOk = true;
    Cloud.data = {
      'svc': {
        'value': {
          'invoice': {'bin': '970422', 'acc': '19012345678901234567', 'holder': 'NGUYEN VAN A', 'note': 'Không đổi tên, không khoá bài trong lúc chạy đơn nha.'},
        },
      },
    };
    client = MockClient.streaming((r, body) async {
      final data = utf8.decode(await body.toBytes(), allowMalformed: true);
      if (r.url.host == 'img.vietqr.io' && !qrOk) throw http.ClientException('mất mạng');
      if (r.method == 'GET') return http.StreamedResponse(Stream.value(px), 200);
      sent.add(data.contains('img.vietqr.io') ? 'qr' : 'png');
      return http.StreamedResponse(Stream.value(utf8.encode('{"message_id":"m"}')), 200);
    });
  });

  testWidgets('vẽ được mọi loại ảnh, đúng cỡ', (t) async {
    await t.runAsync(() async {
      final cases = {
        'quote': (TicketKind.quote, [quote()], <String>[]),
        'due': (
          TicketKind.quote,
          [
            quote({
              'paidAmount': 7500,
              'customer': {'name': 'Nguyễn Thị Hoàng Phương Anh Bé Bỏng'},
            }),
          ],
          <String>[],
        ),
        'paid': (
          TicketKind.paid,
          [
            quote({'paidAmount': 37500}),
          ],
          ['11', '12'],
        ),
        'vip': (
          TicketKind.paid,
          [
            quote({
              'lines': [{...l('Vip like (Tăng like theo tháng)', 100, 300000, 'https://www.facebook.com/61550495772603'), 'serviceName': 'Facebook vip like Tài nguyên Page 👍❤️🤗 | 5 bài / ngày | VN( 1 tháng )'}],
            }),
          ],
          ['19234413'],
        ),
        'progress': (TicketKind.progress, [order('11', 'shipping', 1250, 360)], <String>[]),
        'wait': (
          TicketKind.progress,
          [
            {...order('11', 'new', 0, 0), 'startCount': null, 'remains': null},
          ],
          <String>[],
        ),
        'warranty1': (
          TicketKind.warranty,
          [
            {...order('11', 'done', 0, 0), 'bu': 300},
          ],
          <String>[],
        ),
        'warranty2': (
          TicketKind.warranty,
          [
            {...order('11', 'done', 0, 0), 'bu': 300},
            order('12', 'done', 0, 0),
          ],
          <String>[],
        ),
        'mix': (
          TicketKind.quote,
          [
            quote({
              'lines': [
                l('Theo dõi cá nhân', 1000, 25000),
                l('Tim video tên rất dài để thử xuống dòng nhiều lần', 500, 12500, 'https://vt.tiktok.com/abc'),
                l('View', 1000, 100000, 'https://youtu.be/a'),
                l('Bình luận', 10, 5000, 'https://www.instagram.com/p/Cx12ab'),
              ],
            }),
          ],
          <String>[],
        ),
        'tiktok': (
          TicketKind.progress,
          [
            {...order('11', 'shipping', 340, 360), 'displayName': 'Tim video', 'link': 'https://www.tiktok.com/@lan/video/73'},
          ],
          <String>[],
        ),
        'instagram': (
          TicketKind.paid,
          [
            quote({
              'lines': [l('Mắt live', 200, 60000, 'https://www.instagram.com/lan')],
            }),
          ],
          ['11'],
        ),
        'plain': (
          TicketKind.quote,
          [
            quote({
              'lines': [l('Follow shop', 200, 60000, 'https://shopee.vn/abc')],
            }),
          ],
          <String>[],
        ),
        'done1': (TicketKind.done, [order('11', 'done', 1250, 0)], <String>[]),
        'done2': (TicketKind.done, [order('11', 'done', 1, 0), order('12', 'done', 1, 0)], <String>[]),
      };
      for (final e in cases.entries) {
        final (k, items, ids) = e.value;
        final png = (await ticketPng(k, items, page: page, ids: ids))!;
        expect(ByteData.sublistView(png).getUint32(16), 1440, reason: e.key);
        final out = Platform.environment['TICKET_OUT'];
        if (out != null) File('$out/${e.key}.png').writeAsBytesSync(png);
      }
    });
  });

  testWidgets('ảnh cảm ơn: vẽ được cả 8 mẫu, có đơn hay chưa; đơn xong thì gửi kèm sau ảnh hoàn thành', (t) async {
    await t.runAsync(() async {
      expect(refCode('Tuấn Khoa Nguyễn'), 'TUANKHOA');
      expect(refCode('🌸'), 'BANBE');
      final done = [order('11', 'done', 1250, 0)];
      for (var i = 0; i < 8; i++) {
        for (final (n, d) in [('', done), ('-chua-don', <Map>[])]) {
          final png = (await thanksPng(page: page, who: i.isEven ? 'Lan' : 'Nguyễn Thị Hoàng Phương Anh Bé Bỏng 🌸', done: d, pick: i))!;
          expect(ByteData.sublistView(png).getUint32(16), 1440, reason: 'mẫu ${i + 1}$n');
          final out = Platform.environment['TICKET_OUT'];
          if (out != null) File('$out/cam-on-${i + 1}$n.png').writeAsBytesSync(png);
        }
      }
      expect((await thanksPng(page: page, who: '', done: const [])), isNotNull, reason: 'ngẫu nhiên, chưa có tên / đơn');
      await sendOrderTicket(page, '99', TicketKind.done, done);
      expect(sent, ['png', 'png'], reason: 'ảnh hoàn thành rồi ảnh cảm ơn');
    });
  });

  test('nền, logo theo nền tảng; hình theo dịch vụ', () {
    String look(List<Map> o) {
      final (th, logos, icon) = ticketLook(o);
      return '${th.bg.first.toARGB32().toRadixString(16).substring(2)} ${logos.join(',')} $icon';
    }

    Map x(String n, [String u = '']) => {'displayName': n, 'link': u};
    expect(look([x('Tim video', 'https://vt.tiktok.com/x')]), '010101 TikTok tim');
    expect(look([x('Facebook · Follow cá nhân · VIP', '100012345')]), '1877f2 Facebook follow', reason: 'link chỉ là UID: xem tên dịch vụ');
    expect(look([x('View', 'https://youtu.be/a'), x('Mắt live 60 phút', 'https://youtube.com/live/b')]), 'e00000 YouTube null');
    expect(look([x('Like', 'https://fb.com/a'), x('Like', 'https://instagram.com/p/b')]), '1b2a5c Facebook,Instagram like');
    expect(look([x('Follow shop', 'https://shopee.vn/a')]), 'dce7ff  follow', reason: 'nền tảng chưa có mẫu: vé xanh dương như trước');
    for (final (n, k) in [('Bình luận Like', 'cmt'), ('Mắt live', 'live'), ('Tim live', 'tim'), ('View story', 'view'), ('Thành viên nhóm', 'follow'), ('Share', 'share')]) {
      expect(ticketLook([x(n)]).$3, k, reason: n);
    }
  });

  testWidgets('báo giá: gửi ảnh vé; không tải được QR thì gửi riêng ảnh QR', (t) async {
    await t.runAsync(() async {
      final c = Conversation(page, '', '', '99', 'Lan', DateTime.now(), 0);
      await sendQuoteTicket(c, quote());
      expect(sent, ['png']);
      sent.clear();
      qrOk = false;
      await sendQuoteTicket(c, quote());
      expect(sent, ['qr']);
      sent.clear();
      Cloud.data = {};
      await expectLater(sendQuoteTicket(c, quote()), throwsA(isA<ApiError>()));
      expect(sent, isEmpty, reason: 'chưa có tài khoản ngân hàng: báo người bán, không gửi ảnh thiếu QR');
    });
  });

  test('báo giá: một tin có nút copy; dài quá 640 ký tự thì để link trong tin chữ', () async {
    final msgs = <Map>[];
    client = MockClient((r) async {
      if (r.url.path.endsWith('messenger_profile')) return http.Response('{"error":{"message":"x","code":200}}', 400);
      msgs.add((jsonDecode(r.body) as Map)['message']);
      return http.Response('{"message_id":"m"}', 200);
    });
    final c = Conversation(page, '', '', '99', 'Lan', DateTime.now(), 0);
    await sendQuoteText(c, quote({'paidAmount': 7500}));
    final p = msgs.single['attachment']['payload'], b = p['buttons'].single;
    expect(p['text'], contains('BẮT BUỘC ghi đúng: DVABC234'));
    expect('${b['title']}'.length, lessThanOrEqualTo(20));
    expect(b['webview_height_ratio'], 'tall');
    expect(b.containsKey('messenger_extensions'), false, reason: 'không thêm được tên miền thì vẫn gửi nút thường');
    expect(Uri.parse(b['url']).queryParameters, {'b': 'MBBank', 'n': 'NGUYEN VAN A', 'a': '19012345678901234567', 'm': '30000', 'c': 'DVABC234'});
    await sendQuoteText(c, quote({'lines': [for (var i = 0; i < 20; i++) l('Theo dõi trang cá nhân $i', 1000, 25000)]}));
    expect(msgs.last['text'], contains('copy.html?'));
    Cloud.data = {};
    await sendQuoteText(c, quote());
    expect(msgs.last['text'], isNot(contains('copy.html')));
  });

  test('nút copy: thêm tên miền cho Page mà giữ tên miền cũ; Facebook chê nút thì gửi lại nút thường, lỗi khác không gửi lại', () async {
    final saved = <dynamic>[], ext = <bool>[];
    var gets = 0, code = 0;
    client = MockClient((r) async {
      if (r.method == 'GET') {
        gets++;
        return http.Response('{"data":[{"whitelisted_domains":["https://shop.example/"]}]}', 200);
      }
      final j = jsonDecode(r.body) as Map;
      if (r.url.path.endsWith('messenger_profile')) {
        saved.add(j['whitelisted_domains']);
        return http.Response('{"result":"success"}', 200);
      }
      ext.add(j['message']['attachment']['payload']['buttons'][0]['messenger_extensions'] == true);
      return ext.last && code > 0 ? http.Response('{"error":{"message":"x","code":$code}}', 400) : http.Response('{"message_id":"m"}', 200);
    });
    final c = Conversation(page, '', '', '99', 'Lan', DateTime.now(), 0);
    Future<void> send() => sendUrlButton(c, 'a', 'b', 'https://vanxharu.github.io/quan-ly-page/copy.html');
    await send();
    expect(saved, [['https://shop.example/', 'https://vanxharu.github.io']]);
    code = 100;
    await send();
    expect(ext, [true, true, false]);
    code = 10;
    await expectLater(send(), throwsA(isA<ApiError>()));
    expect(ext, [true, true, false, true]);
    expect([gets, saved.length], [1, 1], reason: 'mỗi lượt mở app chỉ hỏi một lần');
  });

  test('điền sẵn tài khoản từ kịch bản mẫu, chưa Lưu thì báo giá không dùng', () {
    expect(bankInText('Chuyển khoản:\nMBBank · STK 0123456 · TRAN THI B\nGhi đúng mã'), {'bin': '970422', 'acc': '0123456', 'holder': 'TRAN THI B'});
    expect(bankInText('không có'), isEmpty);
    expect(bankInText('${sampleFlows('')}').length, 3);
    Cloud.data = {};
    expect(hasBank, false);
  });

  test('tài khoản nhập trên điện thoại: dùng khi kho chưa có, kho có thì theo kho, mỗi người dùng một bản', () async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(() {
      Cloud.uid = '';
      Cloud.bank = {};
    });
    Cloud.uid = 'u1';
    final pc = Cloud.data;
    Cloud.data = {};
    expect(hasBank, false);
    await Cloud.saveBank({'bin': '970436', 'acc': '0123', 'holder': 'LAN'});
    expect(hasBank, true);
    expect(qrUrl(invoice, quote()), contains('970436-0123'));
    Cloud.data = pc;
    expect(invoice['bin'], '970422');
    expect((await SharedPreferences.getInstance()).getKeys(), {'bankInfo:u1'});
    // Đang có tài khoản của máy tính: chép sang máy, kho mất (đăng nhập lại lúc máy chủ khoá) vẫn còn.
    SharedPreferences.setMockInitialValues({'vaultUid': '${'t'.hashCode.toRadixString(16)}|u1'});
    Cloud.token = 't';
    Cloud.data = pc;
    client = MockClient((_) async => http.Response('{"message":"khoá"}', 402));
    await Cloud.load('t').catchError((_) {});
    await pumpEventQueue();
    Cloud.data = {};
    await Cloud.load('t').catchError((_) {});
    expect((invoice['bin'], invoice['acc'], invoice['holder']), ('970422', '19012345678901234567', 'NGUYEN VAN A'));
    Cloud.token = null;
  });
}
