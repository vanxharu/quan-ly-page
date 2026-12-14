import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';

void main() {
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
}
