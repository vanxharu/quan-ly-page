import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/update.dart';

void main() {
  test('parseNotesLine: tiêu đề nhóm và ý', () {
    expect(parseNotesLine('SỬA LỖI').section, 'SỬA LỖI');
    expect(parseNotesLine('• Lỗi A').text, 'Lỗi A');
    expect(parseNotesLine('- Commit cũ').text, 'Commit cũ');
  });
  test('splitBeforeAfter: câu văn "Trước đây … Nay …"', () {
    final p = splitBeforeAfter('Thẻ Đăng bài: trước đây bị lag. Nay giữ nguyên, hôm nay vẫn vậy');
    expect(p.intro, 'Thẻ Đăng bài:');
    expect(p.before, 'Bị lag.');
    expect(p.after, 'Giữ nguyên, hôm nay vẫn vậy');
  });
  test('splitBeforeAfter: dòng "Trước:" / "Sau:" và chữ "trước đây" trong ngoặc không bị tách', () {
    final items = notesItems('SỬA LỖI\n• Hộp thư: không tự tải\nTrước: cache hỏng thì đứng.\nSau: tự tải lại.\n• Chữ "trước đây" tô đỏ');
    expect(items.length, 3);
    final p = splitBeforeAfter(parseNotesLine(items[1]).text);
    expect(p.intro, 'Hộp thư: không tự tải');
    expect(p.before, 'Cache hỏng thì đứng.');
    expect(p.after, 'Tự tải lại.');
    expect(splitBeforeAfter('Chữ "trước đây" tô đỏ').before, '');
  });
  test('notesSpans: **nhấn mạnh** và chủ đề trước dấu ":"', () {
    final s = notesSpans('Hộp thư: mất **toàn bộ** tin', lead: true);
    expect(s.map((t) => t.text).join(), 'Hộp thư: mất toàn bộ tin');
    expect(s.firstWhere((t) => t.text == 'toàn bộ').style!.fontWeight, FontWeight.w800);
    expect(s.first.text, 'Hộp thư:');
  });
  testWidgets('ReleaseNotesView hiện nhãn nhóm, Trước / Sau và ghi chú cũ', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Column(children: [
      ReleaseNotesView('TÍNH NĂNG MỚI\n• Tổng quan\n\nSỬA LỖI\n• Thẻ: trước đây lỗi. Nay ổn.'),
      ReleaseNotesView('- App Android: bản cũ'),
    ])))));
    expect(find.text('SỬA LỖI'), findsOneWidget);
    expect(find.textContaining('Trước:', findRichText: true), findsOneWidget);
    expect(find.textContaining('Sau:', findRichText: true), findsOneWidget);
    expect(find.textContaining('App Android: bản cũ', findRichText: true), findsOneWidget);
  });
}
