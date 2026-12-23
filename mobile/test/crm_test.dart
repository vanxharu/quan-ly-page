import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/crm.dart';

void main() {
  test('tự gắn nhãn theo lời khách như PC', () {
    expect(detectAutoLabels(['Cho mình hỏi giá gói follow']), ['Hỏi giá']);
    expect(detectAutoLabels(['sđt em 0899 779 488 nhé']), ['Có SĐT']);
    expect(detectAutoLabels(['BẢNG GIÁ sao ạ', '0912345678']), ['Hỏi giá', 'Có SĐT']);
    expect(detectAutoLabels(['chào shop']), isEmpty);
    expect(detectAutoLabels(['mình là giáo viên']), isEmpty);
    expect(detectAutoLabels(['giá?']), ['Hỏi giá']);
    expect(detectAutoLabels([]), isEmpty);
  });

  test('dùng quy tắc riêng trong cài đặt Hộp thư của PC', () {
    final rules = [
      {
        'label': 'Muốn mua',
        'words': ['chốt', 'lấy gói'],
      },
    ];
    expect(detectAutoLabels(['ok chốt nhé'], rules), ['Muốn mua']);
    expect(detectAutoLabels(['giá bao nhiêu'], rules), isEmpty);
  });

  group('đồng bộ nhãn Meta', () {
    final page = FbPage('P1', 'Shop', 'tok', '');
    Conversation conv() => Conversation(page, 't_1', 'hi', 'U1', 'Lan', DateTime(2026), 0);
    http.Response err(int code, [int? sub]) => http.Response(
      jsonEncode({
        'error': {'message': 'Service temporarily unavailable', 'code': code, 'error_subcode': ?sub},
      }),
      400,
    );
    setUp(() => MetaLabels.retryDelay = Duration.zero);

    test('mã 2 tạm thời: tự thử lại rồi được', () async {
      var n = 0;
      client = MockClient(
        (r) async => ++n == 1
            ? err(2)
            : http.Response(
                jsonEncode({
                  'data': [
                    {'id': 'L1', 'page_label_name': 'VIP'},
                  ],
                }),
                200,
              ),
      );
      expect(await MetaLabels.of(conv()), ['VIP']);
      expect(n, 2);
    });

    test('chưa chấp nhận điều khoản: không thử lại, báo rõ và có link chấp nhận', () async {
      var n = 0;
      client = MockClient((r) async {
        n++;
        return err(2, MetaLabels.tosSubcode);
      });
      Object? e;
      try {
        await MetaLabels.of(conv());
      } catch (x) {
        e = x;
      }
      expect(n, 1);
      MetaLabels.fail(conv(), e!);
      expect(MetaLabels.error, contains('Điều khoản liên hệ'));
      expect(MetaLabels.tosPageId, 'P1');
      expect(MetaLabels.tosUrl('P1'), 'https://www.facebook.com/P1/inbox/page_contact_tos/');
      MetaLabels.ok();
      expect(MetaLabels.error, isNull);
      expect(MetaLabels.tosPageId, isNull);
    });

    test('lỗi khác giữ câu cũ, không hiện nút điều khoản', () {
      MetaLabels.fail(conv(), ApiError('Invalid user', 100));
      expect(MetaLabels.error, 'Invalid user');
      expect(MetaLabels.tosPageId, isNull);
    });
  });

  test('đang gắn nhãn lên Meta mà thêm ghi chú, bỏ nhãn khác: giữ đủ, không đè mất', () async {
    final store = <String, dynamic>{};
    final c = Conversation(FbPage('P9', 'Shop', 'tok', ''), 't_1', 'hi', 'U1', 'Lan', DateTime(2026), 0);
    Future<void>? note;
    client = MockClient((r) async {
      Object out = {'success': true, 'id': '5'};
      if (r.url.host == 'graph.facebook.com') {
        if (r.method == 'GET') out = {'data': []};
        if (r.url.path.endsWith('/label') && note == null) {
          // Đúng lúc Meta đang gắn nhãn: thêm ghi chú và bỏ nhãn "cũ".
          final cur = Crm.of(c);
          note = Crm.save(c, Crm([], [...cur.notes, {'text': 'gọi lại', 'at': 7}], cur.raw));
          await note;
        }
      } else {
        final b = jsonDecode(r.body) as Map;
        if (b['action'] == 'vault_set') store.addAll(jsonDecode(jsonEncode(b['parts'])) as Map<String, dynamic>);
        out = {'data': store};
      }
      return http.Response(jsonEncode(out), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    Cloud.data = {};
    await Cloud.load('tok');
    await Cloud.saveList('crm', upsert: [
      {'id': 'P9|lan', 'labels': ['cũ'], 'metaLabels': ['cũ'], 'notes': [{'text': 'a', 'at': 1}]},
    ]);
    final cur = Crm.of(c);
    await Crm.save(c, Crm([...cur.labels, 'VIP'], cur.notes, cur.raw));
    final x = Crm.of(c);
    expect(note, isNotNull);
    expect(x.labels, ['VIP']);
    expect([for (final n in x.notes) n['text']], ['a', 'gọi lại']);
    expect([x.raw['manualLabels'], x.raw['noAuto']], [['VIP'], ['cũ']]);
  });
}
