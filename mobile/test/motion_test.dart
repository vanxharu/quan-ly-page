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

  testWidgets('ProgressRing: đang chạy hiện số đã xong, xong hết thành dấu ✓, lỗi thành dấu !', (t) async {
    await t.pumpWidget(_app(const ProgressRing(done: 2, total: 5)));
    await t.pumpAndSettle();
    expect(find.text('2/5'), findsOneWidget);
    await t.pumpWidget(_app(const ProgressRing(done: 5, total: 5, finished: true)));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await t.pumpWidget(_app(const ProgressRing(done: 3, total: 5, finished: true, failed: true)));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.priority_high_rounded), findsOneWidget);
  });

  testWidgets('SmoothProgress chạy mượt tới giá trị mới', (t) async {
    await t.pumpWidget(_app(const SmoothProgress(value: .2)));
    await t.pumpAndSettle();
    await t.pumpWidget(_app(const SmoothProgress(value: .8)));
    await t.pump(const Duration(milliseconds: 100));
    final mid = t.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value!;
    expect(mid, inExclusiveRange(.2, .8));
    await t.pumpAndSettle();
    expect(t.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, closeTo(.8, 1e-9));
  });

  testWidgets('BubbleIn: tin mới bật lên rồi đứng yên rõ hẳn', (t) async {
    await t.pumpWidget(_app(const BubbleIn(mine: true, child: Text('hi'))));
    expect(t.widget<Opacity>(find.byType(Opacity)).opacity, 0);
    await t.pumpAndSettle();
    expect(t.widget<Opacity>(find.byType(Opacity)).opacity, 1);
  });

  testWidgets('Motion.fadeInFrame: ảnh chưa có khung thì ẩn, ảnh có sẵn trong bộ nhớ hiện ngay', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(_app(Builder(builder: (c) => (ctx = c, const SizedBox()).$2)));
    const img = Text('img');
    expect(Motion.fadeInFrame(ctx, img, null, true), same(img));
    expect((Motion.fadeInFrame(ctx, img, null, false) as AnimatedOpacity).opacity, 0);
    expect((Motion.fadeInFrame(ctx, img, 0, false) as AnimatedOpacity).opacity, 1);
  });

  double scaleOf(WidgetTester t, Finder f) => t.widget<ScaleTransition>(find.descendant(of: f, matching: find.byType(ScaleTransition)).first).scale.value;

  testWidgets('Pressable: chạm nhanh vẫn thu nhỏ hết cỡ rồi nảy về, cuộn thì nhả ra', (t) async {
    await t.pumpWidget(_app(Center(child: Pressable(scale: .9, child: Container(width: 100, height: 50, color: Bs.blue)))));
    final f = find.byType(Pressable);
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(milliseconds: 90));
    expect(scaleOf(t, f), closeTo(.9, .001));
    await t.pumpAndSettle();
    expect(scaleOf(t, f), 1);
    final g = await t.startGesture(t.getCenter(f));
    await t.pumpAndSettle();
    expect(scaleOf(t, f), closeTo(.9, .001));
    await g.moveBy(const Offset(0, 40));
    await t.pumpAndSettle();
    expect(scaleOf(t, f), 1);
    await g.up();
  });

  testWidgets('Mọi loại nút trong theme đều co lại khi giữ, nút tắt và máy giảm chuyển động thì không', (t) async {
    Widget all(VoidCallback? on) => Column(
      children: [
        FilledButton(onPressed: on, child: const Text('a')),
        FilledButton.tonal(onPressed: on, style: FilledButton.styleFrom(backgroundColor: Bs.red), child: const Text('b')),
        OutlinedButton.icon(onPressed: on, icon: const Icon(Icons.add), label: const Text('c')),
        ElevatedButton(onPressed: on, child: const Text('d')),
        TextButton(onPressed: on, child: const Text('e')),
        IconButton(onPressed: on, icon: const Icon(Icons.close)),
      ],
    );
    final targets = [for (final x in 'abcde'.split('')) find.text(x), find.byIcon(Icons.close)];
    Finder pressable(Finder x) => find.ancestor(of: x, matching: find.byType(Pressable)).first;
    var n = 0;
    await t.pumpWidget(_app(all(() => n++)));
    for (final x in targets) {
      final g = await t.startGesture(t.getCenter(x));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(scaleOf(t, pressable(x)), closeTo(.93, .001), reason: '$x');
      await g.up();
      await t.pumpAndSettle();
      expect(scaleOf(t, pressable(x)), 1);
    }
    expect(n, 6); // nút vẫn bấm được
    await t.pumpWidget(_app(all(null)));
    expect(find.byType(Pressable), findsNothing);
    await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: _app(all(() {}))));
    final g = await t.startGesture(t.getCenter(find.text('a')));
    await t.pump(const Duration(milliseconds: 300));
    expect(scaleOf(t, pressable(find.text('a'))), 1);
    await g.up();
    await t.pumpAndSettle();
  });

  testWidgets('bsDialog phóng ra khi mở và trả đúng kết quả', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(_app(Builder(builder: (c) => (ctx = c, const SizedBox()).$2)));
    final r = bsDialog<int>(context: ctx, builder: (c) => AlertDialog(actions: [TextButton(onPressed: () => Navigator.pop(c, 7), child: const Text('ok'))]));
    await t.pump();
    final pop = find.ancestor(of: find.byType(AlertDialog), matching: find.byType(ScaleTransition)).first;
    expect(t.widget<ScaleTransition>(pop).scale.value, closeTo(.88, .001));
    await t.pumpAndSettle();
    expect(t.widget<ScaleTransition>(pop).scale.value, 1);
    await t.tap(find.text('ok'));
    await t.pumpAndSettle();
    expect(await r, 7);
  });
}
