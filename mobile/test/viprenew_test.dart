// Nhắc khách gia hạn gói VIP: tới hạn lúc nào, gộp theo lần mua, báo giá đúng gói cũ.
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';

void main() {
  final at = DateTime(2027, 1, 1, 9).millisecondsSinceEpoch; // hết hạn 1/2 9:00
  int day(int d, [int h = 9]) => DateTime(2027, 1 + (d > 31 ? 1 : 0), d > 31 ? d - 31 : d, h).millisecondsSinceEpoch;
  Map vip({String id = 'o1', String pay = 'CK1', String link = 'https://fb.com/p1', int? start, Map? extra}) => {
    'id': id,
    'psid': 'U',
    'pageKey': 'P',
    'payCode': pay,
    'providerOrderId': '11',
    'displayName': 'Vip like (Tăng like theo tháng)',
    'serviceName': 'Facebook vip like | 5 bài / ngày | VN( 1 tháng )',
    'serviceId': '7',
    'link': link,
    'status': 'shipping',
    'at': start ?? at,
    'customer': {'name': 'Tuấn'},
    'items': [
      {'qty': 100, 'price': 3000, 'cost': 1000},
    ],
    ...?extra,
  };

  test('tới hạn từ trước 1 ngày tới 7 ngày sau hạn, một lần mỗi gói', () {
    expect(vipRenewDue([vip()], at: day(31, 8)), isEmpty); // còn hơn 1 ngày
    expect(vipRenewDue([vip()], at: day(31, 10)).length, 1);
    expect(vipRenewDue([vip()], at: day(32 + 6)).length, 1); // 7/2: hết hạn 6 ngày, khách mới nhắn lại
    expect(vipRenewDue([vip()], at: day(32 + 8)), isEmpty); // quá 7 ngày: thôi
    expect(vipRenewDue([vip(extra: {'renewAskAt': 1})], at: day(31, 10)), isEmpty);
    expect(vipRenewDue([vip(extra: {'status': 'cancelled'})], at: day(31, 10)), isEmpty);
    expect(vipRenewDue([vip(extra: {'psid': ''})], at: day(31, 10)), isEmpty);
  });

  test('đã mua gói mới cùng link thì không nhắc; đơn tách cảm xúc cùng mã CK gộp 1 tin', () {
    final renewed = [vip(), vip(id: 'o2', pay: 'CK2', start: day(30))];
    expect(vipRenewDue(renewed, at: day(31, 10)), isEmpty);
    final split = [vip(), vip(id: 'o3', extra: {'displayName': 'Vip like (Love)'})];
    expect(vipRenewDue(split, at: day(31, 10)).single.length, 2);
    expect(vipRenewDue([vip(), vip(id: 'o4', pay: 'CK4', link: 'https://fb.com/p2')], at: day(31, 10)).length, 2);
  });

  test('báo giá gia hạn: cùng dịch vụ, số lượng, link, giá; tin mở đầu ghi ngày hết hạn', () {
    final g = [vip()];
    final q = renewQuote(g, FbPage('P', 'Shop', '', ''));
    expect([q['sell'], q['qty'], q['link'], q['psid'], q['pageKey'], q['renewOf'], q['state']], [300000, 100, 'https://fb.com/p1', 'U', 'P', ['o1'], 'quote']);
    expect((q['lines'] as List).single['serviceId'], '7');
    expect('${q['payCode']}', isNot('CK1'));
    final head = renewHead(g, at: day(31, 10));
    expect(head, allOf(contains('sẽ hết hạn ngày 1/2'), contains('https://fb.com/p1'), contains('gia hạn thêm 1 tháng')));
    expect(renewHead(g, at: day(33)), contains('đã hết hạn ngày 1/2'));
  });
}
