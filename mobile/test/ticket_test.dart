import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/ticket.dart';

void main() {
  final px = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
  final page = FbPage('1', 'Shop Tăng Tương Tác Facebook TikTok Giá Rẻ', 'tok', 'https://pic.test/a.png');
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
          'invoice': {
            'bin': '970422',
            'acc': '19012345678901234567',
            'holder': 'NGUYEN VAN A',
            'note': 'Không đổi tên, không khoá bài trong lúc chạy đơn nha.',
          },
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
      await sendQuoteTicket(c, quote());
      expect(sent, ['png'], reason: 'chưa có tài khoản ngân hàng vẫn gửi ảnh báo giá, không có QR');
    });
  });
}
