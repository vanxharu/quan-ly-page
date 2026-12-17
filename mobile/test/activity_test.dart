import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/activity.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final t = DateTime(2026, 12, 17, 9);

  test('decode an toàn khi dữ liệu hỏng', () {
    expect(ActivityLog.decode(null), isEmpty);
    expect(ActivityLog.decode(''), isEmpty);
    expect(ActivityLog.decode('{không phải json'), isEmpty);
    expect(ActivityLog.decode('{"a":1}'), isEmpty);
    final l = ActivityLog.decode('[{"at":1797483600000,"k":"reply","p":"Shop","t":"ok"},{"at":"x"},5,null,{"k":"like"}]');
    expect(l.length, 1);
    expect(l.single.kind, 'reply');
    expect(l.single.page, 'Shop');
  });

  test('encode/decode giữ nguyên dữ liệu', () {
    final l = [ActivityEntry(t, 'delete', 'Shop A', 'Xoá "x"')];
    final back = ActivityLog.decode(ActivityLog.encode(l)).single;
    expect(back.at, t);
    expect(back.kind, 'delete');
    expect(back.page, 'Shop A');
    expect(back.text, 'Xoá "x"');
  });

  test('prepend giữ tối đa 500 dòng, mới nhất trước', () {
    var l = <ActivityEntry>[];
    for (var i = 0; i < 520; i++) {
      l = ActivityLog.prepend(l, ActivityEntry(t.add(Duration(minutes: i)), 'like', 'P', '$i'));
    }
    expect(l.length, ActivityLog.max);
    expect(l.first.text, '519');
    expect(l.last.text, '20');
  });

  test('filter theo loại và Page', () {
    final l = [ActivityEntry(t, 'reply', 'A', '1'), ActivityEntry(t, 'like', 'A', '2'), ActivityEntry(t, 'reply', 'B', '3')];
    expect(ActivityLog.filter(l).length, 3);
    expect(ActivityLog.filter(l, kind: 'reply').map((e) => e.text), ['1', '3']);
    expect(ActivityLog.filter(l, page: 'A').map((e) => e.text), ['1', '2']);
    expect(ActivityLog.filter(l, kind: 'reply', page: 'B').map((e) => e.text), ['3']);
    expect(ActivityLog.kindLabel('delete'), 'Xoá bình luận');
    expect(ActivityLog.kindLabel('lạ'), 'lạ');
  });

  test('add ghi vào SharedPreferences, chịu được dữ liệu cũ hỏng, xoá được', () async {
    SharedPreferences.setMockInitialValues({ActivityLog.prefsKey: 'hỏng!!'});
    await Future.wait([ActivityLog.add('reply', 'Shop', 'một', at: t), ActivityLog.add('hide', 'Shop', 'hai', at: t)]);
    final l = await ActivityLog.load();
    expect(l.map((e) => e.text), ['hai', 'một']);
    await ActivityLog.clear();
    expect(await ActivityLog.load(), isEmpty);
  });

  testWidgets('màn Nhật ký hiện các dòng và lọc theo loại', (tester) async {
    SharedPreferences.setMockInitialValues({
      ActivityLog.prefsKey: ActivityLog.encode([
        ActivityEntry(t, 'reply', 'Shop A', 'Trả lời Lan: ok'),
        ActivityEntry(t, 'delete', 'Shop B', 'Xoá bình luận của Minh'),
      ]),
    });
    await tester.pumpWidget(const MaterialApp(home: ActivityScreen()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Trả lời Lan: ok'), findsOneWidget);
    expect(find.text('Xoá bình luận của Minh'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Xoá bình luận'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Trả lời Lan: ok'), findsNothing);
    expect(find.text('Xoá bình luận của Minh'), findsOneWidget);
  });
}
