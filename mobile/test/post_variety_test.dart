import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/gpt.dart';
import 'package:shared_preferences/shared_preferences.dart';

const a = 'Quán vắng khách buổi chiều thì chủ quán nên làm gì trước tiên để khách quen quay lại';
const b = 'Ba bước chụp ảnh món ăn bằng điện thoại dưới ánh sáng cửa sổ mà không cần đèn';
const c = 'Khách nhắn hỏi giá rồi im lặng, hãy thử hỏi lại nhu cầu của họ trước khi gửi bảng giá';

void main() {
  final s = GptSettings(cloudText: true, cfAccount: 'a' * 32, cfToken: 'token_token_token_token');
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => gptClient = http.Client());

  List<String> answer(List<String?> texts) {
    final prompts = <String>[];
    gptClient = MockClient((r) async {
      final t = prompts.length < texts.length ? texts[prompts.length] : null;
      prompts.add(jsonDecode(r.body)['messages'][0]['content']);
      return t == null
          ? http.Response('{"success":false,"errors":[{"code":3036,"message":"daily"}]}', 429)
          : http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'result': {'response': t}})), 200);
    });
    return prompts;
  }

  test('each post sees the earlier ones, also from other Pages; a repeat is written again', () async {
    final prompts = answer([a, '$a nhé mọi người', b, c]);
    expect(await gptWritePost(s, pageName: 'Page 1'), a);
    expect(await gptWritePost(s, pageName: 'Page 2'), b);
    expect(await gptWritePost(s, pageName: 'Page 3'), c);
    expect(prompts.length, 4);
    expect(prompts[0], isNot(contains('Các bài vừa viết')));
    expect(prompts[1], allOf(contains(a), contains(safePostRules)));
    expect(prompts[3], allOf(contains(a), contains(b)));
    expect(await recentAiPosts(), [c, b, a]);
  });

  test('rewrite fails: the first answer is kept', () async {
    answer([a, a]);
    await gptWritePost(s);
    expect(await gptWritePost(s), a);
  });

  test('way of writing differs per post; fixed templates only get the earlier posts', () async {
    await rememberAiPost('=== FACEBOOK ===\nBÀI:\n$a');
    expect(await recentAiPosts(), [a]);
    final all = {for (var i = 0; i < 30; i++) await freshPrompt('Lệnh', rnd: Random(i))};
    expect(all.length, greaterThan(20));
    expect(await freshPrompt('Lệnh', vary: false), allOf(contains(a), isNot(contains('Cách viết riêng')), endsWith('Lệnh')));
  });

  test('history stays small', () async {
    for (var i = 0; i < 15; i++) {
      await rememberAiPost('$i ${'chữ ' * 500}');
    }
    final h = await recentAiPosts();
    expect(h.length, 10);
    expect(h.first, startsWith('14 '));
    expect(h.first.length, 900);
  });
}
