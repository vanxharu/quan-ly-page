import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/theme.dart';

Widget _app(Widget child) => MaterialApp(theme: Bs.theme(), home: Scaffold(body: child));

void main() {
  testWidgets('FadeSlideIn hiện dần tới rõ hẳn, lần sau cùng id thì không chạy lại', (t) async {
    await t.pumpWidget(_app(const FadeSlideIn(id: 'a', index: 2, child: Text('x'))));
    expect(t.widget<Opacity>(find.byType(Opacity)).opacity, 0);
    await t.pumpAndSettle();
    expect(t.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    await t.pumpWidget(_app(const SizedBox()));
    await t.pumpWidget(_app(const FadeSlideIn(id: 'a', child: Text('x'))));
    expect(find.byType(Opacity), findsNothing);
  });

  testWidgets('Khung xương và trạng thái trống vẽ được, không lỗi', (t) async {
    await t.pumpWidget(_app(const Column(children: [SkeletonList(count: 3), SizedBox(height: 300, child: SkeletonChat())])));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(SkeletonBox), findsWidgets);
    await t.pumpWidget(_app(const EmptyState(icon: Icons.inbox, text: 'Trống')));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Trống'), findsOneWidget);
    await t.pumpWidget(_app(const SizedBox()));
  });

  testWidgets('CountUp chạy tới đúng số cuối', (t) async {
    await t.pumpWidget(_app(CountUp(12000, format: (v) => '${v.round()}')));
    await t.pumpAndSettle();
    expect(find.text('12000'), findsOneWidget);
  });

  test('loadingBar luôn giữ chỗ 2px để nội dung không nhảy', () {
    expect(loadingBar(true).preferredSize.height, 2);
    expect(loadingBar(false).preferredSize.height, 2);
  });
}
