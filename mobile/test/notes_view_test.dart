import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/update.dart';

void main() {
  test('parseNotesLine: tiêu đề nhóm và ý', () {
    expect(parseNotesLine('SỬA LỖI').section, 'SỬA LỖI');
    expect(parseNotesLine('• Lỗi A').section, isNull);
    expect(parseNotesLine('• Lỗi A').text, 'Lỗi A');
    expect(parseNotesLine('- Commit cũ').text, 'Commit cũ');
  });
  test('notesSpans tô "trước đây" và "Nay" đầu câu, không tô "hôm nay"', () {
    final s = notesSpans('Thẻ: trước đây bị lag. Nay giữ nguyên, hôm nay vẫn vậy');
    final colored = s.where((t) => t.style != null).map((t) => t.text).toList();
    expect(colored, ['trước đây', 'Nay']);
    expect(s.map((t) => t.text).join(), 'Thẻ: trước đây bị lag. Nay giữ nguyên, hôm nay vẫn vậy');
  });
  testWidgets('ReleaseNotesView hiện nhãn nhóm và các ý (cả ghi chú cũ không nhóm)', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Column(children: [
      ReleaseNotesView('TÍNH NĂNG MỚI\n• Tổng quan\n\nSỬA LỖI\n• Trước đây lỗi. Nay ổn.'),
      ReleaseNotesView('- App Android: bản cũ'),
    ])))));
    expect(find.text('TÍNH NĂNG MỚI'), findsOneWidget);
    expect(find.text('SỬA LỖI'), findsOneWidget);
    expect(find.textContaining('Tổng quan', findRichText: true), findsOneWidget);
    expect(find.textContaining('App Android: bản cũ', findRichText: true), findsOneWidget);
  });
}
