import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/cloudimage.dart';
import 'package:quanlypage/gpt.dart';
import 'package:quanlypage/promo.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('dịp gợi ý đúng ngày', () {
    List<String> now(int y, int m, int d) => [for (final x in promoNow(DateTime(y, m, d, 8))) x.name];
    expect(now(2026, 12, 30), ['Tết Dương lịch', 'Cuối tháng lãnh lương']);
    expect(now(2027, 1, 1), ['Tết Dương lịch']);
    expect(now(2027, 1, 10), isEmpty);
    expect(now(2027, 1, 22), ['Tết Nguyên đán']);
    expect(now(2027, 2, 6), isEmpty);
    expect(now(2027, 9, 15), ['Trung thu']);
    expect(now(2027, 11, 26), ['Black Friday']);
    expect(now(2026, 11, 27), ['Black Friday', 'Cuối tháng lãnh lương']);
  });

  test('lệnh khuyến mãi gắn với dịp, chép đúng ưu đãi; bài thường ngày giữ prompt riêng', () {
    final s = GptSettings(postPrompt: 'Lệnh riêng')..promo = const Promo(occasion: 'Tết Dương lịch', percent: 20, until: 'đến hết ngày 1/1');
    final ask = postMessages(s, '', 'Page A');
    expect(ask, allOf(contains('giảm 20% dịch vụ'), contains('Thời hạn: đến hết ngày 1/1.'), contains('khởi đầu năm mới'), contains(safePostRules)));
    expect(ask, allOf(isNot(contains('Lệnh riêng')), isNot(contains('Tự chọn một chủ đề')), isNot(matches(RegExp(r'\{(dịp|giảm|kiểu|gợi ý|thời hạn)\}')))));
    expect(imageMessage(s, 'Bài'), contains('nguyên văn: "Tết Dương lịch giảm 20%"'));
    expect(cfWholePost(s, 'Bài'), contains('tờ lịch sang trang'));
    s.promo = null;
    expect(postMessages(s, '', ''), allOf(contains('Lệnh riêng'), contains(everydayRule)));
    expect(cfWholePost(s, 'Bài'), isNot(contains('khuyến mãi')));
  });

  testWidgets('bấm dịp là điền sẵn, thiếu mức giảm thì báo', (t) async {
    final form = PromoForm();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PromoPicker(form)))));
    expect(form.take(), isNull);
    await t.tap(find.text('Khuyến mãi'));
    await t.pump();
    form.use((name: 'Trung thu', start: DateTime(2027, 9, 12), end: DateTime(2027, 9, 15)));
    await t.pump();
    expect(find.text('đến hết ngày 15/9'), findsOneWidget);
    expect(form.missing, contains('mức giảm'));
    await t.enterText(find.widgetWithText(TextField, 'Giảm'), '15');
    expect(form.missing, isNull);
    expect(form.take()!.title, 'Trung thu *giảm 15%*');
    await t.tap(find.text('Combo'));
    await t.pump();
    expect(find.text('Dịp'), findsNothing);
    expect(form.until.text, isEmpty);
    expect(form.take()!.title, 'Ưu đãi combo *giảm 15%*');
    form.dispose();
  });
}
