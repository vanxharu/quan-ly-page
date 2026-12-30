import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/orderdetail.dart';

void main() {
  Map order(String status, {String svc = '', Object? remains, int qty = 1000, int at = 0, int done = 0, String id = '19139771'}) => {
    'id': 'o$id',
    'psid': 'U',
    'providerOrderId': id,
    'link': 'https://www.instagram.com/pauline_ellis10k?hvrq=abc',
    'status': status,
    'svcStatus': svc,
    'remains': ?remains,
    'items': [
      {'qty': qty},
    ],
    'at': at,
    'completedAt': done,
  };

  test('orderProgress + nhãn: đang chạy có số đã lên, xong trọn, chờ chạy chưa có số', () {
    final run = order('shipping', svc: 'In progress', remains: 660);
    expect(orderProgress(run), (340, 1000));
    expect(orderProgressLabel(run), 'Đang chạy · 34%');
    expect(orderPercent(run), 34);
    expect(orderProgressLabel(order('done', svc: 'Completed', remains: 0)), 'Xong');
    expect(orderProgressLabel(order('new', svc: 'Pending')), 'Chờ chạy');
    expect(orderProgressLabel(order('done', svc: 'Partial', remains: 200)), 'Chạy một phần');
    expect(orderStatusName(order('cancelled', svc: 'Refunded')), 'Hoàn tiền');
    // Chưa biết số đã lên: không ghi %.
    expect(orderProgressLabel(order('shipping', svc: 'In progress')), 'Đang chạy');
    expect(orderProgress(order('cancelled', svc: 'Canceled', remains: 1000)), isNull);
    // Baostar trả "còn" lớn hơn số lượng (đếm lại): không âm.
    expect(orderProgress(order('shipping', remains: 1200)), (0, 1000));
  });

  group('gói VIP like', () {
    Map vip(String status, String svc, {int? at}) => {
      ...order(status, svc: svc, remains: 100, qty: 100, at: at ?? DateTime.now().millisecondsSinceEpoch),
      'startCount': 0,
      'displayName': 'Vip like (Tăng like theo tháng)',
    };

    test('trạng thái theo gói, không có tiến độ x/y', () {
      expect(orderProgressLabel(vip('new', 'Pending')), 'Chờ kích hoạt');
      expect(orderProgressLabel(vip('shipping', 'In progress')), 'Đang chạy gói');
      expect(orderStatusVi(vip('done', 'Completed')), 'Đang chạy gói');
      expect(orderStatusMsg(vip('done', 'Completed')), isNot(contains('HOÀN THÀNH')));
      expect(orderStatusVi(vip('new', 'Lỗi gì đó')), 'Lỗi gì đó');
      expect(orderStatusVi(vip('cancelled', 'Canceled')), 'Đã huỷ');
      final old = vip('shipping', 'In progress', at: DateTime(2026, 1, 31, 9).millisecondsSinceEpoch);
      expect(DateTime.fromMillisecondsSinceEpoch(vipEndOf(old)), DateTime(2026, 2, 28, 9));
      expect(vipEndOf({...old, 'serviceName': 'Vip like ( 2 tháng )'}), DateTime(2026, 3, 31, 9).millisecondsSinceEpoch);
      expect(orderStatusVi(old), 'Hết hạn');
      expect(orderStatusMsg(old), contains('hết hạn'));
      expect(vipEndOf({...old, 'displayName': 'Vip like'}), 0);
    });

    testWidgets('chi tiết đơn và thẻ trong khung chat', (t) async {
      final o = vip('new', 'Pending');
      await t.pumpWidget(MaterialApp(home: Scaffold(body: OrderProgressCard(o))));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('100 like / bài mới · đến'), findsOneWidget);
      expect(t.getSize(find.byType(OrderProgressCard)).height, lessThan(60));
      t.view.physicalSize = const Size(1200, 3000);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: OrderDetailScreen(o, '')));
      expect(find.text('Chờ kích hoạt'), findsOneWidget);
      expect(find.text('100 like / bài mới'), findsOneWidget);
      expect(find.textContaining('còn 100'), findsNothing);
      expect(find.textContaining(RegExp(r'còn (28|29|30|31) ngày')), findsOneWidget);
    });
  });

  test('orderOfLink: theo mã đơn trước, không có thì theo link', () {
    final a = order('shipping', id: '1'), b = order('done', id: '2');
    expect(orderOfLink('https://instagram.com/pauline_ellis10k?hvrq=abc', '2', orders: [a, b]), same(b));
    expect(orderOfLink('https://www.instagram.com/pauline_ellis10k?hvrq=abc', '', orders: [a, b]), same(a));
    expect(orderOfLink('https://www.instagram.com/khac', '', orders: [a, b]), isNull);
  });

  test('trackedOrders: đơn đang chạy trong 7 ngày + đơn xong trong 24 giờ của đúng khách', () {
    const t = 1800000000000, h = 3600000;
    final c = Conversation(FbPage('P', 'Shop', 't', ''), 't_1', '', 'U', 'Lan', DateTime.now(), 0);
    final running = order('shipping', at: t - 2 * h, id: '1');
    final doneNow = order('done', at: t - 30 * h, done: t - h, id: '2');
    final doneOld = order('done', at: t - 50 * h, done: t - 40 * h, id: '3');
    final stuck = order('new', at: t - 9 * 24 * h, id: '4');
    final other = {...order('shipping', at: t - h, id: '5'), 'psid': 'X'};
    final warranty = {...order('shipping', at: t - h, id: '6'), 'warrantyFor': 'o1'};
    final got = trackedOrders(c, orders: [running, doneNow, doneOld, stuck, other, warranty], at: t);
    expect(got.map((o) => o['providerOrderId']), ['1', '2']);
  });

  testWidgets('OrderProgressCard: gọn 2 dòng, tên dịch vụ, mã đơn, trạng thái, số đã lên + %', (t) async {
    final o = {...order('shipping', svc: 'In progress', remains: 768), 'displayName': 'Tăng theo dõi'};
    await t.pumpWidget(MaterialApp(home: Scaffold(body: OrderProgressCard(o))));
    expect(find.textContaining('Tăng theo dõi  #19139771', findRichText: true), findsOneWidget);
    expect(find.text('Đang chạy'), findsOneWidget);
    expect(find.text('232/1.000 · 23%'), findsOneWidget);
    // Gọn 2 dòng: thẻ thấp (logo 30 + 2 dòng chữ).
    expect(t.getSize(find.byType(OrderProgressCard)).height, lessThan(60));
  });

  test('leadFirst: đơn đang chạy lên đầu (đại diện khi thu gọn), rồi chờ chạy, rồi xong', () {
    final done = order('done', id: '1'), wait = order('new', id: '2'), run1 = order('shipping', id: '3'), run2 = order('shipping', id: '4');
    expect(leadFirst([done, wait, run1, run2]).map((o) => o['providerOrderId']), ['3', '4', '2', '1']);
    expect(leadFirst([done]).single, same(done));
  });
}
