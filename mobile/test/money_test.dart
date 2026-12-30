// Đường tiền thật: tạo đơn Baostar cho báo giá (không trùng đơn, không tạo cho báo giá đã huỷ / đang tạo ở PC).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bank.dart' show markBankPaid;
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';

import 'fake_vault.dart';

/// Kho giả (fb-admin vault_get / vault_set). failRemove: lưu có xoá báo giá thì lỗi mạng.
Map<String, dynamic> store = {};
bool failRemove = false;

Map<String, dynamic> part(List<Map> items, [Map gone = const {}]) => {
  'at': now(),
  'value': {'items': items, 'gone': gone},
};

Future<void> setVault({List<Map> quotes = const [], List<Map> orders = const [], Map gone = const {}}) async {
  store = jsonDecode(jsonEncode({'quotes': part(quotes, gone), 'orders': part(orders)})) as Map<String, dynamic>;
  Cloud.data = {};
  await Cloud.load('tok');
}

List<Map> vaultItems(String k) => ((store[k]?['value']?['items'] as List?) ?? []).whereType<Map>().toList();

void main() {
  test('closedPackages: only packages whose server left the Baostar list', () {
    final pk = [
      {'name': 'A', 'serviceId': 11},
      {'name': 'B', 'serviceId': '12'},
      {'name': 'C', 'serviceId': ''},
    ];
    expect(closedPackages(pk, {'11'}).map((p) => p['name']), ['B']);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    failRemove = false;
    client = MockClient((req) async {
      final b = jsonDecode(req.body) as Map;
      if (b['action'] == 'vault_set') {
        final parts = b['parts'] as Map;
        final gone = (parts['quotes']?['value']?['gone'] as Map?) ?? {};
        if (failRemove && gone.isNotEmpty) return http.Response(jsonEncode({'error': 'mạng lỗi'}), 200);
        applyParts(store, parts);
      }
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
  });

  Map quote(String code, {List<Map>? lines, Map extra = const {}}) => {
    'id': 'q_$code',
    'payCode': code,
    'state': 'quote',
    'at': now(),
    'sell': 100000,
    'paidAmount': 0,
    'pageKey': '',
    'lines': ?lines,
    ...extra,
  };
  Map line(String id, [Map extra = const {}]) => {
    'id': id,
    'serviceId': '1',
    'serviceName': 'Like',
    'link': 'https://fb.com/p/$id',
    'qty': 100,
    'sell': 50000,
    ...extra,
  };

  /// Baostar giả: ghi lại các dòng được tạo đơn; lỗi cho dòng trong failIds.
  List<String> placed = [];
  Future<String> Function(Map, Map) fakePlace({Set<String> failIds = const {}}) => (q, l) async {
    if (failIds.contains(l['id'])) throw ApiError('Không đủ số dư');
    placed.add('${q['payCode']}|${l['id']}');
    return '9${placed.length}';
  };
  setUp(() => placed = []);

  test('linesOf: old single-service PC quote becomes one line l1', () {
    final ls = linesOf({'serviceId': '7', 'serviceName': 'Follow', 'displayName': 'Tăng follow', 'link': 'https://x', 'qty': 500, 'sell': 70000, 'cost': 9000});
    expect(ls, hasLength(1));
    expect(ls.first, containsPair('id', 'l1'));
    expect(ls.first, containsPair('qty', 500));
    expect(ls.first, containsPair('comments', ''));
    final two = [line('a'), line('b')];
    expect(linesOf({'lines': two}), two);
  });

  test('quoteBlock: gone, PC lock < 3 min, wrong state', () {
    final t = now();
    expect(quoteBlock(null, t), contains('huỷ'));
    expect(quoteBlock({'state': 'quote', 'creatingAt': t - 60000}, t), contains('PC đang tạo đơn'));
    expect(quoteBlock({'state': 'paid', 'creatingAt': t - 200000}, t), isNull);
    expect(quoteBlock({'state': 'quote'}, t), isNull);
    expect(quoteBlock({'state': 'done'}, t), isNotNull);
  });

  test('placedId: PC l.done, app providerOrderId, order by payCode + line', () {
    final q = {'payCode': 'DV1'};
    expect(
      placedId(
        q,
        {
          'id': 'a',
          'done': {'providerOrderId': 5},
        },
        [],
        multi: true,
      ),
      '5',
    );
    expect(placedId(q, {'id': 'a', 'providerOrderId': '6'}, [], multi: true), '6');
    final orders = [
      {'payCode': 'DV1', 'quoteLineId': 'b', 'providerOrderId': 7},
    ];
    expect(placedId(q, {'id': 'b'}, orders, multi: true), '7');
    expect(placedId(q, {'id': 'a'}, orders, multi: true), isNull, reason: 'other line of the same quote');
    expect(placedId(q, {'id': 'l1'}, orders, multi: false), '7', reason: 'old single-line quote: any order with the pay code');
    expect(placedId({'payCode': ''}, {'id': 'b'}, orders, multi: true), isNull);
  });

  test('placeQuote: quote cancelled on PC → no Baostar order', () async {
    await setVault(gone: {'q_DVGONE': now()});
    await expectLater(placeQuote(quote('DVGONE', lines: [line('a')]), place: fakePlace()), throwsA(predicate((e) => '$e'.contains('huỷ'))));
    expect(placed, isEmpty);
  });

  test('placeQuote: PC creating orders right now → wait, no order', () async {
    await setVault(
      quotes: [
        quote('DVLOCK', lines: [line('a')], extra: {'creatingAt': now() - 30000}),
      ],
    );
    await expectLater(placeQuote(quote('DVLOCK'), place: fakePlace()), throwsA(predicate((e) => '$e'.contains('PC đang tạo đơn'))));
    expect(placed, isEmpty);
    expect(vaultItems('quotes').single['state'], 'quote', reason: 'not marked paid');
  });

  test('rớt mạng lúc lưu: báo giá trong bộ nhớ không bị đổi, bấm lại tạo đơn được ngay', () async {
    await setVault(
      quotes: [
        quote('DVNET', lines: [line('a')]),
      ],
    );
    final real = client;
    client = MockClient((r) async => r.body.contains('vault_set') ? throw http.ClientException('rớt mạng') : http.Response('{"data":{}}', 200));
    addTearDown(() => client = real);
    final q = Cloud.items('quotes').single;
    await expectLater(markBankPaid(q), throwsA(anything));
    expect(q['state'], 'quote');
    await expectLater(placeQuote(q, place: fakePlace()), throwsA(anything));
    expect(q['state'], 'quote');
    expect(q['creatingAt'], isNull);
    client = real;
    expect(await placeQuote(q, place: fakePlace()), hasLength(1));
  });

  test('placeQuote: skips lines PC already created, returns every id, removes quote', () async {
    final q = quote(
      'DVSKIP',
      lines: [
        line('a', {
          'done': {'orderId': 'o1', 'providerOrderId': '111'},
        }),
        line('b'),
      ],
    );
    await setVault(quotes: [q]);
    final steps = <String>[];
    final ids = await placeQuote(q, place: fakePlace(), onProgress: (d, n) => steps.add('$d/$n'));
    expect(steps, ['0/2', '1/2', '2/2']);
    expect(placed, ['DVSKIP|b']);
    expect(ids, ['111', '91']);
    expect(vaultItems('quotes'), isEmpty);
  });

  test('placeQuote: a line fails → quote stays paid with done marks; retry creates only the failed line', () async {
    final q = quote('DVPART', lines: [line('a'), line('b')]);
    await setVault(quotes: [q]);
    final err = await placeQuote(q, place: fakePlace(failIds: {'b'})).then<Object?>((_) => null, onError: (Object e) => e);
    expect(err, isA<PlaceError>());
    expect((err as PlaceError).ids, ['91']);
    final saved = vaultItems('quotes').single;
    expect(saved['state'], 'paid');
    expect(saved['creatingAt'], 0, reason: 'lock released so PC / app can retry');
    final ls = (saved['lines'] as List).cast<Map>();
    expect(ls[0]['done'], containsPair('providerOrderId', '91'), reason: 'PC reads l.done and skips the line');
    expect(ls[1]['done'], isNull);
    expect(ls[1]['error'], contains('số dư'));

    final ids = await placeQuote(saved, place: fakePlace());
    expect(placed, ['DVPART|a', 'DVPART|b']);
    expect(ids, ['91', '92']);
    expect(vaultItems('quotes'), isEmpty);
  });

  test('placeQuote: old single-line PC quote without lines; existing order with pay code is not duplicated', () async {
    final old = {...quote('DVOLD'), 'serviceId': '3', 'serviceName': 'View', 'link': 'https://x', 'qty': 1000, 'cost': 1};
    await setVault(quotes: [old]);
    expect(await placeQuote(old, place: fakePlace()), ['91']);
    expect(placed, ['DVOLD|l1']);

    final again = {...quote('DVOLD2'), 'serviceId': '3', 'link': 'https://x', 'qty': 1000};
    await setVault(
      quotes: [again],
      orders: [
        {'id': 'o9', 'payCode': 'DVOLD2', 'providerOrderId': '555'},
      ],
    );
    expect(await placeQuote(again, place: fakePlace()), ['555']);
    expect(placed, ['DVOLD|l1'], reason: 'no second Baostar order');
  });

  test('placeQuote: all orders done but removing the quote fails → no error', () async {
    final q = quote('DVRM', lines: [line('a')]);
    await setVault(quotes: [q]);
    failRemove = true;
    expect(await placeQuote(q, place: fakePlace()), ['91']);
  });

  test('parseMoney: Vietnamese shorthands', () {
    expect(parseMoney('1tr2'), 1200000);
    expect(parseMoney('1tr25'), 1250000);
    expect(parseMoney('1tr05'), 1050000);
    expect(parseMoney('2 triệu'), 2000000);
    expect(parseMoney('1,5 triệu'), 1500000);
    expect(parseMoney('500 nghìn'), 500000);
    expect(parseMoney('500 ngàn'), 500000);
    expect(parseMoney('500n'), 500000);
    expect(parseMoney('70000 vnđ'), 70000);
    expect(parseMoney('70k nhé'), 0, reason: 'unknown words → 0 so the price check stops the send');
  });

  test('dupOf: same link + service in cart, recent order or quote', () {
    final l = line('x');
    expect(dupOf(l, cart: [l], orders: [], quotes: []), '');
    expect(dupOf(l, cart: [l, line('x')], orders: [], quotes: []), contains('báo giá này'));
    final o = {'at': now(), 'link': 'https://FB.com/p/x/?ref=1', 'serviceId': '1', 'providerOrderId': '42'};
    expect(dupOf(l, orders: [o], quotes: []), contains('#42'));
    expect(
      dupOf(l, orders: [o..['at'] = now() - 2 * 86400000], quotes: []),
      '',
      reason: 'older than 24h',
    );
    expect(
      dupOf(
        l,
        orders: [],
        quotes: [
          quote('DVQ', lines: [line('x')]),
        ],
      ),
      contains('DVQ'),
    );
  });

  test('foldVi: search without accents', () {
    expect(foldVi('Lân Đặng'), 'lan dang');
  });

  test('doneNote: server auto-notify state on the order', () {
    expect(doneNote({'status': 'done'}), isNull);
    expect(doneNote({'status': 'done', 'doneSentAt': DateTime(2026, 12, 15, 9, 5).millisecondsSinceEpoch}), 'Đã báo khách đơn hoàn thành · 15/12 09:05');
    expect(doneNote({'status': 'done', 'doneWaitAt': 1}), startsWith('Chưa báo được'));
    expect(doneNote({'status': 'done', 'doneWaitAt': 1, 'doneSentAt': 0}), startsWith('Chưa báo được'));
  });
  test('schedule: quote text and due check', () {
    final at = DateTime.now().add(const Duration(days: 1));
    final q = {'payCode': 'AB12', 'displayName': 'Like', 'qty': 1000, 'sell': 100000, 'paidAmount': 0, 'scheduleAt': at.millisecondsSinceEpoch};
    expect(scheduledLater(q), isTrue);
    expect(whenText(at.millisecondsSinceEpoch), endsWith('ngày mai'));
    expect(quoteText(q), contains('shop lên đơn đúng'));
    expect(scheduledLater({'scheduleAt': 0}), isFalse);
    expect(quoteText({...q, 'scheduleAt': 0}), allOf(contains('chạy đơn ngay'), contains('BẮT BUỘC ghi đúng')));
  });
  test('orderDoneText: service, qty, order id, link, amount', () {
    final q = {
      'payCode': 'AB12',
      'sell': 20000,
      'paidAmount': 0,
      'lines': [
        {'id': 'l1', 'displayName': 'Like bài viết (like)', 'qty': 500, 'link': 'https://fb.com/p/1'},
        {'id': 'l2', 'displayName': 'Like bài viết (love)', 'qty': 500, 'link': 'https://fb.com/p/1'},
      ],
    };
    expect(
      orderDoneText(q, ['11', '12']),
      'Dạ shop đã lên đơn cho mình rồi ạ ✅\n• Like bài viết 👍 · 500 · đơn #11\n• Like bài viết ❤️ · 500 · đơn #12\n'
      '🔗 https://fb.com/p/1\n💰 Đã nhận: 20.000đ (mã AB12)\n⏳ Đơn đang chạy, thường bắt đầu sau vài phút. Chạy xong shop báo mình nhé ❤️',
    );
  });
  test('gói VIP: tin ghi số like mỗi bài mới, không hẹn "chạy xong shop báo"', () {
    final v = {'id': 'l1', 'displayName': 'Vip like (Tăng like theo tháng)', 'qty': 100, 'link': 'https://fb.com/1'};
    final n = {'id': 'l2', 'displayName': 'Follow', 'qty': 500, 'link': 'https://fb.com/1'};
    final t = orderDoneText({'payCode': 'AB12', 'sell': 300000, ...v}, ['11']);
    expect(t, allOf(contains('• Vip like · 100 like / bài mới · đơn #11'), contains('bài mới sẽ tự lên'), isNot(contains('hạy xong')), isNot(contains('vài phút'))));
    // Lẫn đơn thường: đơn thường vẫn hẹn báo xong. termMonths PC ghi lên cả báo giá không biến đơn thường thành gói.
    final mix = orderDoneText({'payCode': 'AB12', 'termMonths': 1, 'lines': [v, n]}, ['11', '12']);
    expect(mix, allOf(contains('• Follow · 500 · đơn #12'), contains('Chạy xong shop báo'), contains('Riêng gói VIP')));
    expect(isVipOrder({'displayName': 'Mem vip nhanh', 'termMonths': 0, 'vipEnd': 0}), isFalse);
    expect(orderStatusMsg({...v, 'status': 'new'}), allOf(contains('chờ kích hoạt'), contains('100 like / bài mới')));
    expect(orderStatusMsg({...v, 'status': 'shipping', 'remains': 100}), isNot(contains('0/100')));
  });
  test('gói VIP: không tự nhắn khách "hoàn thành"', () async {
    final o = {'id': 'o1', 'status': 'done', 'svcStatus': 'Completed', 'displayName': 'Vip like', 'psid': '9', 'pageKey': '1'};
    expect(await tellDoneOrders([o], send: (_, _) async => true), 0);
  });
  test('customer-facing service names hide the Baostar server name', () {
    const raw = 'Facebook like VN | Chọn cảm xúc like,love,care,wow,haha | Tài nguyên page | KBH( like )';
    expect(custLabel({'displayName': raw, 'serviceName': raw}), 'Like bài viết Facebook 👍');
    expect(custLabel({'displayName': 'Tăng like bài viết (love)', 'serviceName': 'S46 - Facebook like TÂY( love )'}), 'Tăng like bài viết ❤️');
    expect(friendlyName(SmmService('1', raw, 'Facebook-Tăng like bài viết', 1, 10, 100)), 'Tăng like bài viết');
    expect(friendlyName(SmmService('2', 'S12 Follow TikTok nhanh', 'TikTok | S12', 1, 10, 100)), 'Theo dõi TikTok');
  });
  test('parseAsk: service + quantity from customer messages', () {
    expect(parseAsk(['Like từ từ đừng nhanh quá', 'cho e 1k like bài này nha https://fb.com/p/123456']), ('Like bài viết', 1000));
    expect(parseAsk(['follow 500 nha shop']), ('Theo dõi', 500));
    expect(parseAsk(['2.000 view video này', 'chào shop']), ('Lượt xem', 2000));
    expect(parseAsk(['https://fb.com/p/999999 like giúp e']), ('Like bài viết', null));
    expect(parseAsk(['chào shop']), (null, null));
  });
  test('lastServerFor: same kind + platform, this customer first', () {
    final rows = [
      {'serviceId': '1', 'serviceName': 'FB like VN', 'link': 'https://facebook.com/p/1', 'at': 100, 'psid': 'x'},
      {'serviceId': '2', 'serviceName': 'FB like Tây', 'link': 'https://facebook.com/p/2', 'at': 50, 'psid': 'me'},
      {'serviceId': '3', 'serviceName': 'TikTok follow', 'link': 'https://tiktok.com/@a', 'at': 200, 'psid': 'me'},
    ];
    expect(lastServerFor(rows, kind: 'Like bài viết', platform: 'Facebook', psid: 'me'), '2');
    expect(lastServerFor(rows, kind: 'Like bài viết', platform: 'Facebook', psid: 'other'), '1');
    expect(lastServerFor(rows, kind: 'Theo dõi', platform: 'TikTok'), '3');
    expect(lastServerFor(rows, kind: 'Lượt xem', platform: 'Facebook'), isNull);
    // Khách không nói loại: chỉ lấy máy chủ khách này dùng, không lấy đơn khách khác.
    expect(lastServerFor(rows, psid: 'me'), '3');
    expect(lastServerFor(rows, psid: 'new'), isNull);
  });
  test('parseAsk: bỏ qua bảng giá shop nhắn', () {
    const list = 'Bảng giá:\nFollow TikTok 1000 = 150k\nLike bài viết 1000 = 50k\nView 10k = 30k';
    expect(looksLikePriceList(list), isTrue);
    expect(looksLikePriceList('cho e 1k like bài này nha'), isFalse);
    expect(parseAsk([list]), (null, null));
    expect(parseAsk([list, 'like 500 nha']), ('Like bài viết', 500));
  });
  test('suggestServer: right kind + platform, fits qty, priced first then cheapest', () {
    final all = [
      SmmService('1', 'Like VN rẻ', 'Facebook like bài viết', 5000, 50, 500),
      SmmService('2', 'Like VN', 'Facebook like bài viết', 8000, 50, 100000),
      SmmService('3', 'Like Tây', 'Facebook like bài viết', 9000, 50, 100000),
      SmmService('4', 'Follow', 'TikTok follow', 1000, 10, 100000),
    ];
    expect(suggestServer(all, {}, kind: 'Like bài viết', platform: 'Facebook', qty: 1000)?.id, '2');
    expect(suggestServer(all, {}, kind: 'Like bài viết', platform: 'Facebook', qty: 100)?.id, '1');
    expect(suggestServer(all, {}, kind: 'Like bài viết', platform: 'Facebook', qty: 1000, prices: {'3': 20})?.id, '3');
    expect(suggestServer(all, {}, kind: 'Theo dõi', platform: 'TikTok')?.id, '4');
    expect(suggestServer(all, {}, kind: null, platform: 'Facebook'), isNull);
  });

  test('withTotal: giá bán cuối chia lại theo tỉ lệ, tổng khớp, không sửa dòng gốc', () {
    final ls = <Map>[
      for (var i = 0; i < 9; i++) {'link': 'l$i', 'sell': 2500},
    ];
    final out = withTotal(ls, 20000);
    expect(out.fold<num>(0, (t, l) => t + (l['sell'] as num)), 20000);
    expect(out.first['sell'], 2222);
    expect(out.first['link'], 'l0');
    expect(ls.first['sell'], 2500);
    final two = withTotal([
      {'sell': 30000},
      {'sell': 10000},
    ], 20000);
    expect([two[0]['sell'], two[1]['sell']], [15000, 5000]);
    final zero = withTotal([
      {'sell': 0},
      {'sell': 0},
    ], 7000);
    expect([zero[0]['sell'], zero[1]['sell']], [3500, 3500]);
    // 6 dòng × 0,5đ: làm tròn từng dòng lên 1đ từng làm dòng cuối âm (-2đ).
    final tiny = withTotal([
      for (var i = 0; i < 6; i++) {'sell': 1000},
    ], 3);
    expect(tiny.every((l) => (l['sell'] as num) >= 0), isTrue);
    expect(tiny.fold<num>(0, (t, l) => t + (l['sell'] as num)), 3);
  });
  test('withQty rescales sell and cost by the line unit price', () {
    final l = withQty({'qty': 50, 'sell': 2500, 'cost': 333, 'link': 'x'}, 120);
    expect([l['qty'], l['sell'], l['cost']], [120, 6000, 799]);
  });
  test('customerSaysPaid: chat hints after the quote only', () {
    final q = {'sentAt': DateTime(2026, 12, 15, 10).millisecondsSinceEpoch};
    Message m(String t, int h, [List<String> imgs = const []]) => Message(t, 'cus', DateTime(2026, 12, 15, h), imgs);
    expect(customerSaysPaid(q, [m('ck rồi nha anh', 11)]), isTrue);
    expect(customerSaysPaid(q, [m('em đã chuyển khoản', 11)]), isTrue);
    expect(
      customerSaysPaid(q, [
        m('', 11, ['https://img']),
      ]),
      isTrue,
    );
    expect(customerSaysPaid(q, [m('ck rồi', 9)]), isFalse);
    expect(customerSaysPaid(q, [m('bao giờ xong vậy', 11), m('check giúp em', 11)]), isFalse);
  });
  test('linkState marks links already run or quoted', () {
    final orders = [
      {'link': 'https://www.facebook.com/reel/1/', 'providerOrderId': '91'},
    ];
    final quotes = [
      {
        'payCode': 'DVQ',
        'lines': [
          {'link': 'https://fb.com/p/2', 'qty': 1},
          {'link': 'https://fb.com/p/3', 'providerOrderId': '92'},
        ],
      },
    ];
    expect(linkState('https://m.facebook.com/reel/1', orders: orders, quotes: quotes), ('done', '91'));
    expect(linkState('https://fb.com/p/2', orders: orders, quotes: quotes), ('quote', 'DVQ'));
    expect(linkState('https://fb.com/p/3', orders: orders, quotes: quotes), ('done', '92'));
    expect(linkState('https://fb.com/p/4', orders: orders, quotes: quotes), ('', ''));
  });
  test('unitCost shows the price of one unit', () {
    expect([unitCost(6620), unitCost(450), unitCost(250000), unitCost(3690)], ['6,62đ', '0,45đ', '250đ', '3,69đ']);
  });
  test('tellDoneOrders groups by customer, skips sent/no-psid, marks doneSentAt', () async {
    final sent = <String>[];
    final os = <Map>[
      {'id': 'a', 'status': 'done', 'pageKey': '1', 'psid': 'p1', 'serviceName': 'Like', 'qty': 100, 'link': 'L1'},
      {'id': 'b', 'status': 'done', 'pageKey': '1', 'customerKey': 'k1', 'serviceName': 'Like', 'qty': 50, 'link': 'L2'},
      {'id': 'c', 'status': 'done', 'pageKey': '1', 'psid': 'p2', 'doneSentAt': 5},
      {'id': 'd', 'status': 'shipping', 'pageKey': '1', 'psid': 'p2'},
      {'id': 'e', 'status': 'done', 'pageKey': '1'},
    ];
    final n = await tellDoneOrders(
      os,
      psids: {'k1': 'p1'},
      send: (o, text) async {
        sent.add('${o['psid']}:$text');
        return true;
      },
    );
    expect(n, 2);
    expect(sent.length, 1);
    expect(sent.first, contains('L2'));
    expect(os[0]['doneSentAt'], greaterThan(0));
    expect(os[1]['doneSentAt'], greaterThan(0));
    expect(os[2]['doneSentAt'], 5);
    expect(os[4]['doneSentAt'], isNull);
    final failed = <Map>[
      {'id': 'f', 'status': 'done', 'pageKey': '1', 'psid': 'x'},
    ];
    expect(await tellDoneOrders(failed, send: (o, t) async => throw 'quá 24 giờ'), 0);
    expect(failed.first['doneSentAt'], isNull);
  });
}
