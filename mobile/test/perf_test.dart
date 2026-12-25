import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/inbox.dart' show appVisible;
import 'package:quanlypage/theme.dart';

void main() {
  testWidgets('LazyListView chỉ dựng các hàng đang hiện, cuộn tới mới dựng thêm', (t) async {
    var built = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LazyListView([
            for (var i = 0; i < 500; i++)
              () {
                built++;
                return SizedBox(height: 100, child: Text('hàng $i'));
              },
          ]),
        ),
      ),
    );
    expect(find.text('hàng 0'), findsOneWidget);
    expect(built, lessThan(30)); // 500 hàng mà chỉ dựng một màn hình (+ phần đệm)
    await t.scrollUntilVisible(find.text('hàng 200'), 500);
    expect(find.text('hàng 200'), findsOneWidget);
    expect(find.text('hàng 0'), findsNothing);
  });

  testWidgets('appVisible: app ở nền thì thôi hỏi máy chủ định kỳ', (t) async {
    final b = t.binding;
    b.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(appVisible, isTrue);
    b.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(appVisible, isTrue); // kéo thanh thông báo xuống: app vẫn đang hiện
    b.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    b.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(appVisible, isFalse);
    b.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    b.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    b.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(appVisible, isTrue);
  });

  test('nhớ kết quả (memoized): mỗi chữ chỉ tính một lần, đầy thì làm lại, kết quả không đổi', () {
    var n = 0;
    final f = memoized((String s) {
      n++;
      return s.length;
    }, max: 2);
    expect([f('a'), f('a'), f('bb'), f('ccc'), f('a')], [1, 1, 2, 3, 1]);
    expect(n, 4); // 'a' tính lại một lần sau khi bộ nhớ đầy
    for (var i = 0; i < 2; i++) {
      expect(foldVi('Lân ĐẶNG Nguyê\u0303n'), 'lan dang nguyen');
      expect(normLink('https://m.facebook.com/abc/?mibextid=1#x'), normLink('www.facebook.com/abc'));
      expect(platformOf('Facebook · like')?.$1, 'Facebook');
      expect(platformOf('không rõ'), isNull);
    }
  });

  test('ô tìm đơn để trống hoặc chỉ có dấu cách: mọi đơn đều khớp', () {
    expect(orderMatches({}, ''), isTrue);
    expect(orderMatches({'customer': {'name': 'Lân'}}, '  '), isTrue);
    expect(orderMatches({'customer': {'name': 'Lân'}}, 'mai'), isFalse);
  });

  test('đếm máy chủ con theo từng máy chủ gốc', () {
    final SvcTree t = {'1': ('', ''), '2': ('1', 'Love'), '3': ('1', 'Haha')};
    expect([childCount(t, '1'), childCount(t, '2'), childCount(t, 'x')], [2, 0, 0]);
  });

  test('decodeJson: gói lớn giải mã ngoài luồng vẽ, kết quả như jsonDecode', () async {
    final big = [for (var i = 0; i < 9000; i++) {'id': i, 'n': 'dịch vụ'}];
    expect(await decodeJson(await encodeJsonOff(big)), big);
    expect(await decodeJson('{"a":1}'), {'a': 1});
  });
}
