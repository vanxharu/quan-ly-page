import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/orderdetail.dart';
import 'package:quanlypage/theme.dart';

void main() {
  final n = DateTime.now().millisecondsSinceEpoch;
  Map order(String status, {int days = 30, num sell = 300000}) => {
    'providerOrderId': 19234413,
    'svcStatus': status,
    'displayName': 'Vip like (Tăng like theo tháng)',
    'link': 'https://www.facebook.com/61550495772603',
    'pageName': 'Tăng Tương Tác,Tăng Follow,Tăng Like FanPage giá Rẻ',
    'customer': {'name': 'Nguyễn Thảo'},
    'at': n,
    'vipEnd': n + days * 86400000,
    'sell': sell,
    'items': [
      {'cost': 108, 'qty': 1000},
    ],
    'refillable': true,
  };

  // Máy nhỏ, chữ phóng to: không tràn ở trạng thái nào.
  for (final st in ['In progress', 'Completed', 'Pending', 'Canceled', 'Partial']) {
    testWidgets('chi tiết đơn $st: máy nhỏ, chữ to không tràn', (t) async {
      t.view.physicalSize = const Size(360, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: Bs.theme(),
          builder: (_, c) => MediaQuery(data: const MediaQueryData(size: Size(360, 1400), textScaler: TextScaler.linear(1.3)), child: c!),
          home: OrderDetailScreen(order(st), ''),
        ),
      );
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('gói sắp hết và đơn lỗ thì tô đỏ', (t) async {
    t.view.physicalSize = const Size(400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Color? red(String s) => t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').contains(s))).style?.color;
    await t.pumpWidget(MaterialApp(home: OrderDetailScreen(order('In progress', days: 2, sell: 100000), '')));
    await t.pump(const Duration(seconds: 1));
    expect(red('còn 2 ngày'), Bs.red);
    expect(red('-8.000'), Bs.red);
    await t.pumpWidget(MaterialApp(home: OrderDetailScreen(order('In progress'), '', key: UniqueKey())));
    await t.pump(const Duration(seconds: 1));
    expect(red('còn 30 ngày'), Bs.greenDark);
    expect(red('192.000'), Bs.greenDark);
  });

  testWidgets('chữ đổi màu theo trạng thái đơn', (t) async {
    for (final (st, c) in [('In progress', Bs.blueDark), ('Completed', Bs.greenDark), ('Pending', Bs.amberDark), ('Canceled', const Color(0xFFB3152F))]) {
      await t.pumpWidget(MaterialApp(home: OrderDetailScreen(order(st), '', key: UniqueKey())));
      await t.pump(const Duration(seconds: 1));
      expect(t.widget<Text>(find.text('Vip like (Tăng like theo tháng)')).style?.color, c, reason: st);
    }
  });
}
