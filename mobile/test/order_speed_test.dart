// Tạo đơn nhanh: ít lượt gọi kho, không chờ lưu giữa các đơn, vẫn không mất / không trùng đơn. Đơn chờ lâu: nhờ Baostar hỗ trợ.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/cloud.dart';
import 'package:quanlypage/fbuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> store = {};
  final calls = <String>[];
  var downAfterAdd = false, sentItems = 0;
  Map<String, dynamic> list(List<Map> items) => {
    'at': 5,
    'value': {'items': items, 'gone': {}},
  };
  List vault(String k) => store[k]['value']['items'] as List;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({'baostarKey': 'k'});
    SharedPreferences.setMockInitialValues({});
    downAfterAdd = false;
    store = {
      'quotes': list([]),
      'orders': list([
        for (var i = 0; i < 200; i++) {'id': 'cu$i', 'at': i, 'payCode': 'CU$i'},
      ]),
    };
    client = MockClient((r) async {
      final b = jsonDecode(r.body) as Map;
      if (r.url.host == 'smm.baostar.net') {
        calls.add('add');
        return http.Response(jsonEncode({'order': 7000 + calls.where((c) => c == 'add').length}), 200);
      }
      if (downAfterAdd && calls.contains('add')) throw http.ClientException('mất mạng');
      calls.add('${b['action']}');
      if (b['action'] == 'vault_set') {
        for (final p in (b['parts'] as Map).values) {
          sentItems += ((p['value'] as Map)['items'] as List).length;
        }
        applyParts(store, b['parts']);
      }
      return http.Response(jsonEncode({'data': store}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    Cloud.data = {};
    await Cloud.load('tok-speed');
    calls.clear();
    sentItems = 0;
  });

  Map quote(String code, int n) => {
    'id': 'q$code',
    'payCode': code,
    'state': 'paid',
    'at': now(),
    'sell': 1000,
    'paidAmount': 1000,
    'lines': [
      for (var i = 0; i < n; i++) {'id': 'l$i', 'serviceId': '1', 'serviceName': 'Like', 'link': 'https://fb.com/p/$i', 'qty': 100, 'sell': 10},
    ],
  };

  test('báo giá mới 5 dòng: khoá lưu trước đơn đầu, không tải lại kho, chỉ gửi mục đổi', () async {
    final ids = await placeQuote(quote('DVNEW', 5), isNew: true);
    expect(ids, hasLength(5));
    expect(calls.first, 'vault_set', reason: 'báo giá + khoá phải ở trong kho trước khi tốn tiền');
    expect(calls.where((c) => c == 'vault_get'), isEmpty);
    expect(calls.where((c) => c == 'vault_set').length, lessThanOrEqualTo(7));
    expect(sentItems, 6, reason: '1 báo giá + 5 đơn, không gửi lại 200 đơn cũ');
    expect(vault('quotes'), isEmpty);
    expect(vault('orders').length, 205);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });

  test('nhiều dòng: gửi cùng lúc, tối đa placeParallel; cùng link thì lần lượt; lỗi một dòng không ảnh hưởng dòng khác', () async {
    var now_ = 0, most = 0;
    final open = <String>{}, seen = <String>[];
    final q = quote('DVPAR', 10);
    final ls = q['lines'] as List;
    ls[1]['link'] = ls[2]['link'] = ls[0]['link']; // 3 dòng đầu cùng link
    final steps = <String>[];
    final err = await placeQuote(
      q,
      isNew: true,
      onProgress: (d, n) => steps.add('$d/$n'),
      place: (_, l) async {
        expect(open.add('${l['link']}'), isTrue, reason: 'cùng link không được gửi song song');
        seen.add('${l['id']}');
        if (++now_ > most) most = now_;
        await Future.delayed(const Duration(milliseconds: 20));
        now_--;
        open.remove('${l['link']}');
        if (l['id'] == 'l4') throw ApiError('Baostar: Số dư không đủ');
        return 'B${l['id']}';
      },
    ).then<Object?>((_) => null, onError: (Object e) => e);
    expect(most, placeParallel);
    expect(seen.toSet(), hasLength(10));
    expect(seen, hasLength(10), reason: 'mỗi dòng đúng một lần');
    expect((err as PlaceError).ids, ['Bl0', 'Bl1', 'Bl2', 'Bl3', 'Bl5', 'Bl6', 'Bl7', 'Bl8', 'Bl9'], reason: 'mã đơn theo thứ tự dòng');
    expect(steps, [for (var i = 0; i <= 10; i++) '$i/10']);
    final saved = vault('quotes').single as Map;
    expect([saved['creatingAt'], (saved['lines'] as List)[4]['error'], (saved['lines'] as List)[4]['uncertain']], [0, 'Baostar: Số dư không đủ', null]);
  });

  test('rớt mạng ngay sau khi Baostar nhận đơn: đơn còn trên máy, tạo lại không gửi Baostar lần nữa', () async {
    downAfterAdd = true;
    expect(await placeQuote(quote('DVDOWN', 2), isNew: true), hasLength(2));
    downAfterAdd = false;
    // Kho vẫn còn báo giá bị khoá (chưa bỏ được). Hết 3 phút khoá, bấm lại.
    final q = vault('quotes').single as Map;
    q['creatingAt'] = now() - 200000;
    Cloud.data = {};
    await Cloud.load('tok-speed');
    calls.clear();
    expect(await placeQuote(q), hasLength(2));
    expect(calls, isNot(contains('add')));
    expect(vault('orders').length, 202);
  });

  test('máy khác ghi bản có mốc lớn hơn (đồng hồ chạy nhanh): bản vừa sửa trên app vẫn thắng', () async {
    applyParts(store, {'orders': list([{'id': 'cu1', 'updatedAt': now() + 600000, 'status': 'new'}])});
    await Cloud.saveList('orders', upsert: [{'id': 'cu1', 'status': 'done'}]);
    expect(vault('orders').firstWhere((o) => o['id'] == 'cu1')['status'], 'done');
  });

  test('UID để hiện: Facebook không trả thì không hỏi lại mỗi lần', () async {
    var asked = 0;
    client = MockClient((r) async {
      asked++;
      return http.Response('<html></html>', 200);
    });
    final l = {'link': 'https://www.facebook.com/shop.khong.lay.duoc'};
    await loadUids([l]);
    await loadUids([l]);
    expect(asked, 2); // trang thường + bản điện thoại, chỉ một lượt
  });

  test('đơn chờ lâu: quá 3 giờ chưa lên 10%; đã nhờ hỗ trợ trong 24 giờ thì không nhắc', () {
    final t = now();
    Map o([Map x = const {}]) => {
      'providerOrderId': '9', 'serviceId': '55', 'link': 'https://fb.com/p', 'at': t - 4 * 3600000, 'svcStatus': 'Pending', 'status': 'new',
      'items': [{'qty': 1000, 'price': 77}], 'customer': {'name': 'Lan'}, ...x,
    };
    expect(isStuck(o(), t), isTrue);
    expect(isStuck(o({'svcStatus': 'In progress', 'status': 'shipping', 'remains': 950}), t), isTrue);
    expect(isStuck(o({'svcStatus': 'In progress', 'status': 'shipping', 'remains': 800}), t), isFalse);
    expect(isStuck(o({'at': t - 3600000}), t), isFalse);
    expect(isStuck(o({'status': 'done'}), t), isFalse);
    expect(isStuck(o({'svcStatus': 'Canceled'}), t), isFalse);
    expect(isStuck(o({'displayName': 'Like · VIP'}), t), isFalse);
    expect(isStuck(o({'providerOrderId': null}), t), isFalse);
    expect(needSupport([o(), o({'supportAt': t - 3600000}), o({'supportAt': t - 90000000})], t), hasLength(2));
    final s = supportText([o()]);
    expect(s, allOf(contains('#9'), contains('máy chủ 55'), contains('https://fb.com/p'), contains('SL 1000')));
    expect(s, isNot(anyOf(contains('Lan'), contains('77'))), reason: 'không lộ khách, giá bán cho Baostar');
  });
}
