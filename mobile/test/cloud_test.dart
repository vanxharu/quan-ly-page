import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/crm.dart';

void main() {
  test('mergeList: newer edit wins, gone removes', () {
    final m = mergeList(
      {
        'items': [
          {'id': 'a', 'v': 1, 'updatedAt': 1},
          {'id': 'b', 'v': 1, 'updatedAt': 1},
        ],
        'gone': {},
      },
      {
        'items': [
          {'id': 'a', 'v': 2, 'updatedAt': 2},
        ],
        'gone': {'b': 5},
      },
    );
    expect((m['items'] as List).map((x) => '${x['id']}${x['v']}'), ['a2']);
  });

  test('qrUrl uses amount due and pay code', () {
    final u = qrUrl({'bin': '970422', 'acc': '0123', 'holder': 'NGUYEN VAN'}, {'sell': 70000, 'paidAmount': 20000, 'payCode': 'DVABC'});
    expect(u, contains('970422-0123-qr_only.png'));
    expect(u, contains('amount=50000'));
    expect(u, contains('addInfo=DVABC'));
    expect(qrUrl({}, {'sell': 1}), '');
    expect(qrUrl({'bin': '', 'acc': '123', 'holder': ''}, {'sell': 1}), '', reason: 'PC saves empty fields as empty strings');
  });

  test('parseMoney / crmKey', () {
    expect(parseMoney('70k'), 70000);
    expect(parseMoney('1.500k'), 1500000);
    expect(parseMoney('1,5k'), 1500);
    expect(parseMoney('1.2tr'), 1200000);
    expect(parseMoney('1.200.000'), 1200000);
    expect(parseMoney('1.200.000đ'), 1200000);
    expect(parseMoney('1tr'), 1000000);
    expect(parseMoney('1.2tr'), 1200000);
    expect(parseMoney('1,5tr'), 1500000);
    expect(parseMoney('2m'), 2000000);
    expect(parseMoney('1,5k'), 1500);
    expect(parseMoney('1.5K'), 1500);
    expect(parseMoney(' 70 k '), 70000);
    expect(parseMoney('70.000 đ'), 70000);
    expect(parseMoney(''), 0);
    expect(parseMoney('abc'), 0);
    // Số lượng dùng chung parseMoney.
    expect(parseMoney('1.000'), 1000);
    expect(parseMoney('1,000'), 1000);
    expect(parseMoney('1k'), 1000);
    expect(crmKey('1', '  Ngọc   Anh '), '1|ngọc anh');
  });

  test('quoteText: one-line quote shows qty with thousands separator', () {
    Cloud.data = {};
    final t = quoteText({'displayName': 'Like', 'qty': 10000, 'sell': 70000, 'paidAmount': 0, 'payCode': 'DVX', 'lines': []});
    expect(t, contains('Số lượng: 10.000'));
  });

  test('Crm reads PC part and old app part', () {
    final page = FbPage('1', 'Shop', 't', '');
    Conversation conv(String name) => Conversation(page, '', '', 'psid', name, DateTime(2026), 0);
    Cloud.data = {
      'crm': {
        'value': {
          'items': [
            {
              'id': '1|an',
              'labels': ['VIP'],
              'notes': [
                {'text': 'hẹn mai', 'at': 1},
              ],
            },
          ],
        },
      },
      'crmApp': {
        'value': {
          '1|bình': {
            'labels': ['Đã mua'],
            'note': 'cũ',
          },
        },
      },
    };
    expect(Crm.of(conv('An')).labels, ['VIP']);
    expect(Crm.of(conv('An')).notes.single['text'], 'hẹn mai');
    expect(Crm.of(conv('Bình')).notes.single['text'], 'cũ');
    expect(Crm.all(), ['VIP', 'Đã mua']);
  });

  test('template image and platform logo', () {
    expect(Template('a', '', '', 'data:image/png;base64,AAEC').imageBytes, [0, 1, 2]);
    expect(Template('a', '', '').imageBytes, isNull);
    expect(platformOf('Tăng like bài viết Facebook')?.$1, 'Facebook');
    expect(platformOf('TikTok follow')?.$1, 'TikTok');
    expect(platformOf('abc'), isNull);
  });

  test('orderRecord splits a multi-line quote payment like PC', () {
    final lines = [
      {'id': 'l1', 'qty': 100, 'sell': 100000, 'cost': 10000},
      {'id': 'l2', 'qty': 100, 'sell': 200000, 'cost': 10000},
    ];
    final q = {'sell': 300000, 'paidAmount': 300000, 'lines': lines};
    final o = orderRecord(providerOrderId: '1', provider: 'x', line: lines[0], quote: q);
    expect([o['paidAmount'], o['groupSize']], [100000, 2]);
    expect(orderRecord(providerOrderId: '1', provider: 'x', line: lines[1], quote: {...q, 'paidAmount': null})['paidAmount'], 200000);
  });

  test('setSvcStatus maps status like PC mapStatus', () {
    expect(setSvcStatus({}, 'Completed')['status'], 'done');
    expect(setSvcStatus({}, 'Completed')['completedAt'], isNonZero);
    expect(setSvcStatus({}, 'Refunded')['status'], 'cancelled');
    expect(setSvcStatus({}, 'Refunded')['completedAt'], isNull);
    expect(setSvcStatus({}, 'In progress')['status'], 'shipping');
    expect(setSvcStatus({}, 'Pending')['status'], 'new');
  });

  test('newQuote sums several lines like PC makeQuote', () {
    final c = Conversation(FbPage('1', 'Shop', 't', ''), '', '', 'psid', 'An', DateTime(2026), 0);
    final s1 = SmmService('11', 'Like', 'Facebook', 10000, 10, 1000), s2 = SmmService('22', 'Follow', 'Facebook', 20000, 10, 1000);
    final one = newQuote([newLine(svc: s1, link: 'https://a', qty: 100, sell: 50000, displayName: 'Gói like')], c);
    expect([one['displayName'], one['sell'], one['cost'], one['qty']], ['Gói like', 50000, 1000, 100]);
    final q = newQuote([newLine(svc: s1, link: 'https://a', qty: 100, sell: 50000), newLine(svc: s2, link: 'https://b', qty: 200, sell: 70000)], c);
    expect([q['sell'], q['cost'], q['qty'], q['link'], q['serviceId']], [120000, 5000, 300, 'https://a', '11']);
    expect(q['displayName'], '2 dịch vụ: Like, Follow');
    expect(q['customerKey'], '1|an');
    expect(qrUrl({'bin': '970422', 'acc': '1'}, q), contains('amount=120000'));
    expect(quoteText(q), allOf(contains('Báo giá 2 dịch vụ'), contains('• Theo dõi · SL 200 · 70.000đ')));
  });

  test('customerHistory matches by psid or crmKey, newest first', () {
    final h = customerHistory(
      'p1',
      '1|an',
      quotes: [
        {'id': 'q', 'psid': 'p1', 'at': 3},
        {'id': 'x', 'psid': 'p2', 'customerKey': '1|bình', 'at': 9},
      ],
      orders: [
        {'id': 'o', 'customerKey': '1|an', 'at': 5},
      ],
    );
    expect(h.map((x) => x['id']), ['o', 'q']);
  });

  test('order filters, search, status apply and customer message', () {
    final q = {
      'payCode': 'DVAB12',
      'customer': {'name': 'Lan Anh'},
    };
    final o = {
      'providerOrderId': '777',
      'displayName': 'Like FB',
      'customer': {'name': 'Minh'},
      'status': 'new',
      'items': [
        {'qty': 100},
      ],
    };
    expect(inFilter(q, 'quote', quote: true), isTrue);
    expect(inFilter(o, 'quote', quote: false), isFalse);
    expect(inFilter(o, 'run', quote: false), isTrue);
    expect(inFilter(o, 'done', quote: false), isFalse);
    expect(inFilter(q, 'run', quote: true), isFalse);
    expect(orderMatches(q, 'lan dvab'), isTrue);
    expect(orderMatches(o, '#777'), isTrue);
    expect(orderMatches(o, 'lan'), isFalse);
    expect(orderMatches(o, ''), isTrue);
    expect(
      orderMatches({
        'customer': {'name': 'Lân Đặng'},
      }, 'lan dang'),
      isTrue,
    ); // gõ không dấu vẫn ra

    expect(applyStatus(o, {'status': 'In progress', 'start_count': 50, 'remains': 30}), isTrue);
    expect([o['status'], o['startCount'], o['remains']], ['shipping', 50, 30]);
    expect(applyStatus(o, {'status': 'In progress', 'remains': 30}), isFalse);
    expect(orderStatusMsg(o), contains('Đã lên 70/100'));
    applyStatus(o, {'status': 'Completed'});
    expect(o['status'], 'done');
    expect(inFilter(o, 'done', quote: false), isTrue);
    expect(orderStatusMsg(o), contains('HOÀN THÀNH'));
    expect(orderStatusMsg({'status': 'cancelled'}), contains('huỷ'));
  });

  test('reaction family and split like PC', () {
    final all = [
      SmmService('1', 'Like gốc', 'FB like', 10000, 50, 5000),
      SmmService('2', 'Love', 'FB like', 12000, 50, 5000),
      SmmService('3', 'Care', 'FB like', 12000, 50, 5000),
      SmmService('9', 'Khác', 'FB like', 10000, 50, 5000),
    ];
    final t = treeOf({
      'list': [
        {'id': '2', 'parent': '1', 'child': 'Love'},
        {'id': '3', 'parent': '1', 'child': 'Care'},
      ],
    });
    expect(reactionFamily(all, all[1], t).map((x) => x.id), ['1', '2', '3']);
    expect(reactionFamily(all, all[3], t), isEmpty);
    expect(rxLabel(all[0], t), 'Mặc định');
    final even = splitReactions([all[1], all[2]], 1001, false, t);
    expect(even.map((p) => p.$2), [501, 500]);
    final nat = splitReactions([all[1], all[2]], 700, true, t); // Love 25 : Care 10
    expect(nat.map((p) => p.$2), [500, 200]);
  });
  test('splitRxLines: gói VIP tách theo cảm xúc, tiền chia theo số lượng', () {
    SmmService sv(String id, String n) => SmmService(id, n, 'Like', 1, 10, 100000);
    final all = [sv('1', 'Like VN | Chọn cảm xúc'), sv('2', 'Like VN | Chọn cảm xúc (Love)'), sv('3', 'Like VN | Chọn cảm xúc - Care'), sv('4', 'Like tây')];
    final t = svcTreeOf(all, {});
    final l = {'id': 'a', 'serviceId': '1', 'displayName': 'Cảm xúc VIP', 'qty': 1000, 'sell': 80000};
    final out = splitRxLines(
      [
        l,
        {...l, 'id': 'b', 'serviceId': '4'},
        {...l, 'id': 'c'},
      ],
      all,
      t,
      want: (x) => x['id'] != 'c',
    );
    final rx = out.where((x) => '${x['id']}'.startsWith('a-')).toList();
    expect(rx.length, 3);
    expect(rx.fold<int>(0, (s, x) => s + (x['qty'] as int)), 1000);
    expect(rx.fold<int>(0, (s, x) => s + (x['sell'] as int)), 80000);
    expect(out.firstWhere((x) => x['id'] == 'b')['reaction'], ''); // không có cảm xúc: giữ nguyên
    expect(out.firstWhere((x) => x['id'] == 'c').containsKey('reaction'), false); // không muốn tách
  });
  test('reaction family from API names when PC catalog is missing', () {
    SmmService sv(String id, String n) => SmmService(id, n, 'Like', 1, 10, 1000);
    final all = [sv('1', 'Like VN | Chọn cảm xúc'), sv('2', 'Like VN | Chọn cảm xúc (Love)'), sv('3', 'Like VN | Chọn cảm xúc - Care'), sv('4', 'Like tây')];
    final t = svcTreeOf(all, {});
    expect(reactionFamily(all, all[0], t).map((x) => x.id), ['1', '2', '3']);
    expect(reactionFamily(all, all[3], t), isEmpty);
    expect(rxLabel(all[2], t), 'Care');
  });
  test('reaction family without a root server: group "X( like )", "X( love )"…', () {
    SmmService sv(String id, String n) => SmmService(id, n, 'Like', 1, 10, 1000);
    final all = [sv('1', 'FB Tây - Cực rẻ( wow )'), sv('2', 'FB Tây - Cực rẻ( like )'), sv('3', 'FB Tây - Cực rẻ( love )'), sv('4', 'S46 - like TÂY( love )')];
    final t = svcTreeOf(all, {});
    expect(reactionFamily(all, all[0], t).map((x) => x.id), ['2', '1', '3']);
    expect(svcTitle(all[1], t), 'FB Tây - Cực rẻ');
    expect([for (final x in all.take(3)) rxIcon(x, t)], ['😮', '👍', '❤️']);
    expect(svcTitle(all[3], t), 'S46 - like TÂY( love )');
    expect(reactionFamily(all, all[3], t), isEmpty);
    expect(
      usedServiceIds(
        [
          {'serviceId': '3'},
          {'serviceId': '4'},
          {'serviceId': '1'},
        ],
        [],
        t,
      ),
      ['2', '4'],
    );
  });
}
