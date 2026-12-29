import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/cloudimage.dart';
import 'package:quanlypage/gpt.dart';

Future<Uint8List> _plain(int w, int h) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawColor(const ui.Color(0xFF3388CC), ui.BlendMode.src);
  return (await (await rec.endRecording().toImage(w, h)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final s = GptSettings(cloudImage: true, cfAccount: 'a' * 32, cfToken: 'token_token_token_token');
  tearDown(() => gptClient = http.Client());

  test('headline and phone', () {
    expect(imageHeadline('🔥 #MẹoHay\n✨ **Ba cách giữ khách quen** 🎉 #KinhDoanh\nNội dung'), 'Ba cách giữ khách quen');
    expect(imageHeadline('Đừng vội giảm giá khi quán vắng. ${'Hãy hỏi khách trước. ' * 6}'), 'Đừng vội giảm giá khi quán vắng.');
    final long = imageHeadline('chữ tiếng Việt ' * 20);
    expect(long.length, lessThanOrEqualTo(91));
    expect(long, endsWith('…'));
    expect(imageHeadline('#mot #hai'), '');
    expect(imagePhone(defaultImagePrompt), '0899779488');
    expect(imagePhone('mã 10899779488123'), '');
  });

  test('describes the scene with the content rules, then draws without text', () async {
    final seen = <http.Request>[], img = await _plain(1280, 1024);
    gptClient = MockClient((r) async {
      seen.add(r);
      return http.Response(jsonEncode({'success': true, 'result': seen.length == 1 ? {'response': 'A clay shop.'} : {'image': base64Encode(img)}}), 200);
    });
    final out = await gptMakeImage(s, 'Bài mẫu');
    expect(seen.map((r) => r.url.path.split('/ai/run/').last), [cfWriteModel, cfImageModels.first.$1]);
    expect(seen.every((r) => r.headers['authorization'] == 'Bearer token_token_token_token'), isTrue);
    expect(jsonDecode(seen[0].body)['messages'][0]['content'], contains(safeImageRules));
    expect(seen[1].headers['content-type'], startsWith('multipart/form-data'));
    expect(seen[1].body, allOf(contains('A clay shop.$cfNoText'), contains('name="width"')));
    final got = (await (await ui.instantiateImageCodec(out)).getNextFrame()).image;
    expect((got.width, got.height), (1280, 1024));
  });

  test('chosen model: JSON body, raw image bytes accepted', () async {
    final seen = <http.Request>[], img = await _plain(1024, 832);
    gptClient = MockClient((r) async {
      seen.add(r);
      return seen.length == 1 ? http.Response('{"result":{"response":"A shop."}}', 200) : http.Response.bytes(img, 200, headers: {'content-type': 'image/png'});
    });
    final out = await cfMakeImage(GptSettings(cloudImage: true, cfAccount: s.cfAccount, cfToken: s.cfToken, cfImageModel: '@cf/leonardo/phoenix-1.0'), 'Bài mẫu');
    expect(seen[1].url.path, endsWith('/ai/run/@cf/leonardo/phoenix-1.0'));
    expect(jsonDecode(seen[1].body), {'prompt': 'A shop.$cfNoText', 'width': 1024, 'height': 832, 'num_steps': 25, 'negative_prompt': cfNegative});
    expect((await (await ui.instantiateImageCodec(out)).getNextFrame()).image.width, 1280);
  });

  test('writes the post; a cut-off answer is written again by the second model', () async {
    final seen = <http.Request>[], cf = GptSettings(cloudText: true, cfAccount: 'a' * 32, cfToken: 'token_token_token_token');
    expect(cf.cloudImage, isTrue);
    gptClient = MockClient((r) async {
      seen.add(r);
      final result = seen.length == 1
          ? {'choices': [{'message': {'content': 'Bài dở'}, 'finish_reason': 'length'}]}
          : {'response': '```\nBài đủ dấu\n```'};
      return http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'result': result})), 200);
    });
    expect(await gptWritePost(cf, topic: 'Quán vắng'), 'Bài đủ dấu');
    expect(seen.map((r) => r.url.path.split('/ai/run/').last), [cfWriteModel, cfTextModel]);
    expect(jsonDecode(seen[0].body)['messages'][0]['content'], allOf(contains('Quán vắng'), contains(safePostRules), endsWith(cfNoWeb)));
  });

  test('daily quota is not retried, busy is', () async {
    var n = 0;
    gptClient = MockClient((_) async => http.Response('{"success":false,"errors":[{"code":3036,"message":"daily"}]}', (n++, 429).$2));
    await expectLater(cfMakeImage(s, 'x'), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('7 giờ sáng'))));
    expect(n, 1);
    n = 0;
    gptClient = MockClient((_) async => ++n == 1 ? http.Response('{"errors":[{"code":3040}]}', 429) : http.Response('{"errors":[{"code":10000,"message":"Authentication error"}]}', 401));
    await expectLater(cfMakeImage(s, 'x'), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('mã API'))));
    expect(n, 2);
  });

  test('bad keys never reach the network', () async {
    gptClient = MockClient((_) async => fail('called'));
    expect(cfConfigError('abc', 'x'), contains('32 ký tự'));
    await expectLater(cfMakeImage(GptSettings(cloudImage: true), 'x'), throwsA(isA<GptError>()));
  });

  test('caption is drawn at the bottom only', () async {
    final f = FontLoader('Be Vietnam Pro')..addFont(rootBundle.load('fonts/BeVietnamPro-ExtraBold.ttf'));
    await f.load();
    final img = (await (await ui.instantiateImageCodec(await captionImage(await _plain(640, 512), 'Ba cách giữ khách quen quay lại quán mỗi tuần', '0899779488'))).getNextFrame()).image;
    final px = (await img.toByteData())!;
    int at(int x, int y) => px.getUint32((y * 1280 + x) * 4);
    expect(at(640, 100), 0x3388CCFF);
    expect(at(1270, 1010), isNot(0x3388CCFF));
  });
}
