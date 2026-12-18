import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
