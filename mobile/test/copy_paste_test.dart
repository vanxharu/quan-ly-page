import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/theme.dart';

void main() {
  testWidgets('Nút Chép / Dán trong ô link', (t) async {
    String? clip;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String?;
      return c.method == 'Clipboard.getData' && clip != null ? {'text': clip} : null;
    });
    final one = TextEditingController(text: 'https://cu'), many = TextEditingController();
    final heard = <String>[];
    Widget box(TextEditingController c, bool m) =>
        TextField(controller: c, maxLines: m ? 6 : 1, minLines: 1, decoration: InputDecoration(suffixIcon: CopyPaste(c, many: m, onChanged: heard.add)));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [box(one, false), box(many, true)]))));
    Future<void> tap(String tip, int i) async {
      await t.tap(find.byTooltip(tip).at(i));
      await t.pump();
    }

    await tap('Dán', 0); // chưa chép gì: giữ nguyên ô, báo trên nút
    expect(one.text, 'https://cu');
    expect(find.byIcon(Icons.content_paste_off), findsOneWidget);
    await t.pump(const Duration(seconds: 2));

    await tap('Chép', 0);
    expect(clip, 'https://cu');
    expect(find.byIcon(Icons.check), findsOneWidget);
    await t.pump(const Duration(seconds: 2));

    clip = ' https://moi \n';
    await tap('Dán', 0);
    expect(one.text, 'https://moi'); // thay cả ô, bỏ khoảng trắng thừa
    await tap('Dán', 1);
    clip = 'https://hai';
    await tap('Dán', 1);
    expect(many.text, 'https://moi\nhttps://hai');
    expect(heard, ['https://moi', 'https://moi', 'https://moi\nhttps://hai']);
  });
}
