import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Material, MaterialApp;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/cflog.dart';
import 'package:quanlypage/cloudimage.dart';
import 'package:quanlypage/gpt.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Uint8List> _plain(int w, int h) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawColor(const ui.Color(0xFF3388CC), ui.BlendMode.src);
  return (await (await rec.endRecording().toImage(w, h)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

/// Trả lời riêng lượt đặt tiêu đề (chạy song song với lúc vẽ), các lượt khác giao cho [f].
final _titles = <String>[];
MockClient _cf(Future<http.Response> Function(http.Request) f) => MockClient((r) async {
      if (!r.body.contains('Đặt tiêu đề')) return f(r);
      _titles.add(jsonDecode(r.body)['messages'][0]['content'] as String);
      return http.Response.bytes(utf8.encode('{"result":{"response":"Khách *đi đâu*?"}}'), 200);
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final s = GptSettings(cloudImage: true, cfAccount: 'a' * 32, cfToken: 'token_token_token_token');
  tearDown(() => gptClient = http.Client());

  test('headline and phone', () {
    expect(imageHeadline('🔥 #MẹoHay\n✨ **Ba cách giữ khách quen** 🎉 #KinhDoanh\nNội dung'), 'Ba cách giữ khách quen');
    expect(imageHeadline('Đừng vội giảm giá khi quán vắng. ${'Hãy hỏi khách trước. ' * 6}'), 'Đừng vội giảm giá khi quán vắng.');
    final long = imageHeadline('chữ tiếng Việt ' * 20);
    expect(long.length, lessThanOrEqualTo(61));
    expect(long, endsWith('…'));
    expect(imageHeadline('#mot #hai'), '');
    expect(['**Tiêu đề: Đăng đều *vẫn ế*?**', '"Đăng đều **vẫn ế**"\nGiải thích', 'Đăng *đều', 'dài ' * 30, '123'].map(imageTitleOf), ['Đăng đều *vẫn ế*?', 'Đăng đều *vẫn ế*', 'Đăng đều', '', '']);
    expect(imagePhone(defaultImagePrompt), '0899779488');
    expect(imagePhone('mã 10899779488123'), '');
  });

  test('sends the whole post with the content rules straight to the image model', () async {
    final seen = <http.Request>[], img = await _plain(1280, 1024);
    gptClient = _cf((r) async {
      seen.add(r);
      return http.Response(jsonEncode({'success': true, 'result': {'image': base64Encode(img)}}), 200);
    });
    final out = await gptMakeImage(s, 'Bài mẫu');
    expect(seen.map((r) => r.url.path.split('/ai/run/').last), [cfImageModels.first.$1]);
    expect(_titles.single, allOf(startsWith(cfTitleAsk), contains('Bài mẫu'), endsWith(safePostRules)));
    expect(seen.every((r) => r.headers['authorization'] == 'Bearer token_token_token_token'), isTrue);
    expect(seen[0].headers['content-type'], startsWith('multipart/form-data'));
    expect(utf8.decode(seen[0].bodyBytes), allOf(contains('Bài mẫu'), contains(cfWholeRules), contains(safeImageRules), contains('name="width"')));
    final got = (await (await ui.instantiateImageCodec(out)).getNextFrame()).image;
    expect((got.width, got.height), (1280, 1024));
  });

  test('chosen model: JSON body, raw image bytes accepted', () async {
    final seen = <http.Request>[], img = await _plain(1024, 832);
    gptClient = _cf((r) async {
      seen.add(r);
      return http.Response.bytes(img, 200, headers: {'content-type': 'image/png'});
    });
    final leo = GptSettings(cloudImage: true, cfAccount: s.cfAccount, cfToken: s.cfToken, cfImageModel: '@cf/leonardo/phoenix-1.0', imagePrompt: 'Màu nước');
    final out = await cfMakeImage(leo, 'Bài mẫu');
    expect(seen.length, 1); // gửi thẳng cả bài, không qua bước tả cảnh
    expect(cfWholePost(leo, 'Bài mẫu'), allOf(contains(cfWholeRules), contains('${cfWholeStyle}Màu nước'), contains('Bài mẫu'), endsWith(safeImageRules)));
    expect(cfWholePost(s, 'Bài mẫu'), isNot(contains('0899779488')));
    expect(seen[0].url.path, endsWith('/ai/run/@cf/leonardo/phoenix-1.0'));
    expect(jsonDecode(seen[0].body), {'prompt': cfWholePost(leo, 'Bài mẫu'), 'width': 1024, 'height': 832, 'num_steps': 25, 'negative_prompt': cfNegative});
    expect((await (await ui.instantiateImageCodec(out)).getNextFrame()).image.width, 1280);
  });

  test('paid model: GPT gets the full image prompt, the picture is downloaded from the returned link', () async {
    final seen = <http.Request>[], img = await _plain(1280, 1024);
    gptClient = _cf((r) async {
      seen.add(r);
      return seen.length == 1 ? http.Response('{"result":{"image":"https://x.example/a.jpg"},"state":"Completed"}', 200) : http.Response.bytes(img, 200);
    });
    final gpt = GptSettings(cloudImage: true, cfAccount: s.cfAccount, cfToken: s.cfToken, cfImageModel: 'openai/gpt-image-2.6-flare');
    final out = (await (await ui.instantiateImageCodec(await cfMakeImage(gpt, 'Bài mẫu'))).getNextFrame()).image;
    expect(seen[0].url.path, endsWith('/ai/run'));
    final body = jsonDecode(seen[0].body);
    expect((body['model'], body['input']['size'], body['input']['quality']), ('openai/gpt-image-2.6-flare', '1280x1024', 'medium'));
    expect(body['input']['prompt'], allOf(contains('Bài mẫu'), contains(safeImageRules), contains(imageMatchRules), endsWith(cfDirect)));
    expect(seen[1].headers['authorization'], isNull); // không gửi mã cho nơi chứa ảnh
    expect((await out.toByteData())!.getUint32((1010 * 1280 + 640) * 4), 0x3388CCFF); // app không viết chữ đè lên
    gptClient = MockClient((_) async => http.Response('{"errors":[{"code":2052,"message":"Insufficient"}]}', 402));
    await expectLater(cfMakeImage(gpt, 'x'), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('nạp tiền'))));
  });

  test('Seedream and Kling: own input, picture taken from the images list, headline by the app', () async {
    final img = await _plain(1136, 912);
    for (final (model, input) in [
      ('bytedance/seedream-5.5', {'size': '1136x912', 'output_format': 'jpeg', 'background': 'opaque', 'watermark': false}),
      ('klingai/kling-v4-image', {'aspect_ratio': '4:3', 'resolution': '2k', 'n': 1}),
    ]) {
      final seen = <http.Request>[];
      gptClient = _cf((r) async {
        seen.add(r);
        return seen.length == 1 ? http.Response('{"result":{"images":["https://y.example/a.jpg"]},"state":"Completed"}', 200) : http.Response.bytes(img, 200);
      });
      final g = GptSettings(cloudImage: true, cfAccount: s.cfAccount, cfToken: s.cfToken, cfImageModel: model);
      expect((await (await ui.instantiateImageCodec(await cfMakeImage(g, 'Bài mẫu'))).getNextFrame()).image.width, 1280);
      expect(jsonDecode(seen[0].body), {'model': model, 'input': {'prompt': cfWholePost(g, 'Bài mẫu'), ...input}});
    }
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
    gptClient = _cf((_) async => http.Response('{"success":false,"errors":[{"code":3036,"message":"daily"}]}', (n++, 429).$2));
    await expectLater(cfMakeImage(s, 'x'), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('7 giờ sáng'))));
    expect(n, 1);
    n = 0;
    gptClient = _cf((_) async => ++n == 1 ? http.Response('{"errors":[{"code":3040}]}', 429) : http.Response('{"errors":[{"code":10000,"message":"Authentication error"}]}', 401));
    await expectLater(cfMakeImage(s, 'x'), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('mã API'))));
    expect(n, 2);
  });

  testWidgets('log shows what was sent and received, never the token', (t) async {
    final cf = GptSettings(cloudText: true, cfAccount: 'a' * 32, cfToken: 'token_token_token_token');
    gptClient = MockClient((_) async => http.Response.bytes(utf8.encode('{"result":{"response":"Dòng một\\nDòng hai","image":"${'A' * 4096}"}}'), 200));
    await gptWritePost(cf, topic: 'Quán vắng');
    final saved = (await SharedPreferences.getInstance()).getStringList('cfLog')!;
    expect(saved.single, allOf(contains('Quán vắng'), contains('[ảnh 3 KB]'), isNot(contains('token_token')), isNot(contains('AAAAAAAA'))));
    await t.pumpWidget(const MaterialApp(home: CfLogScreen()));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Viết bài'));
    await t.pumpAndSettle();
    expect(find.textContaining('Dòng một\nDòng hai'), findsOneWidget);
  });

  testWidgets('live panel: waiting while the request runs, then the answer', (t) async {
    cfLive.value = [];
    final answer = Completer<http.Response>();
    gptClient = MockClient((_) => answer.future);
    await t.pumpWidget(const MaterialApp(home: Material(child: CfLivePanel())));
    final run = gptWritePost(GptSettings(cloudText: true, cfAccount: 'a' * 32, cfToken: 'token_token_token_token'), prompt: 'Lời nhắc riêng');
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Viết bài: đang chờ'), findsOneWidget);
    expect(find.textContaining('Gửi: Cách viết riêng cho bài này'), findsOneWidget);
    answer.complete(http.Response.bytes(utf8.encode('{"result":{"response":"Bài xong"}}'), 200));
    await run;
    await t.pump();
    expect(find.text('Nhận: Bài xong'), findsOneWidget);
    await t.tap(find.text('Nhận: Bài xong'));
    await t.pumpAndSettle();
    expect(find.text('AI trả về'), findsOneWidget);
    expect(find.textContaining('Lời nhắc riêng'), findsOneWidget);
    cfLive.value = [];
  });

  test('Agnes: own key, whole post, no-text caption by the app; falls back to Cloudflare except on a bad key', () async {
    final seen = <http.Request>[];
    var img = await _plain(1152, 864);
    var status = 200;
    gptClient = _cf((r) async {
      seen.add(r);
      if (r.url.host == 'apihub.agnes-ai.com') {
        return http.Response(status == 200 ? jsonEncode({'data': [{'url': null, 'b64_json': base64Encode(img)}]}) : '{"error":{"message":"x"}}', status);
      }
      return http.Response(jsonEncode({'result': r.url.path.endsWith(cfWriteModel) ? {'response': 'A shop.'} : {'image': base64Encode(img)}}), 200);
    });
    final g = GptSettings(cloudImage: true, cfAccount: s.cfAccount, cfToken: s.cfToken, cfImageModel: 'agnes-image-2.5-flash', agnesKey: 'agnes_key_123456');
    Future<ui.Image> draw() async => (await (await ui.instantiateImageCodec(await cfMakeImage(g, 'Bài mẫu'))).getNextFrame()).image;
    expect((await draw()).width, 1280);
    expect(seen.length, 1);
    expect(seen[0].headers['authorization'], 'Bearer agnes_key_123456');
    expect(jsonDecode(seen[0].body), {'model': 'agnes-image-2.5-flash', 'prompt': cfWholePost(g, 'Bài mẫu'), 'size': '2K', 'ratio': '4:3', 'return_base64': true});
    // Ảnh 2K nặng vài MB: ghi nhật ký không được làm hỏng lượt vẽ. Ảnh hỏng thì có dòng đỏ nói lý do.
    img = Uint8List.fromList([...img, ...List.generate(6 << 20, (i) => i * i % 251)]);
    seen.clear();
    await draw();
    final row = cfLive.value.firstWhere((x) => x.step == 'Vẽ ảnh bằng Agnes');
    expect((seen.length, row.ok, row.gotBrief), (1, true, 'Ảnh'));
    expect(row.got, contains('KB]'));
    final good = img;
    img = Uint8List.fromList([1, 2, 3]);
    await expectLater(draw(), throwsA(anything));
    expect(cfLive.value.where((x) => x.step == 'Mở ảnh Agnes trả về' && x.ok == false && x.gotBrief.startsWith('Không mở được ảnh')), hasLength(1));
    img = good;
    status = 429;
    seen.clear();
    expect((await draw()).width, 1280);
    expect(seen.last.url.path, endsWith(cfImageModels.first.$1));
    expect(cfLive.value.first.step, 'Agnes lỗi, vẽ bằng Cloudflare');
    status = 401;
    await expectLater(draw(), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('Agnes không nhận mã'))));
    expect((await SharedPreferences.getInstance()).getStringList('cfLog')!.join(), isNot(contains('agnes_key_123456')));
    g.agnesKey = '';
    seen.clear();
    await expectLater(draw(), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('cần mã API Agnes'))));
    expect(seen, isEmpty);
    cfLive.value = [];
  });

  test('ModelScope: own key, waits for the task, the Chinese site after a 401, Cloudflare when the task fails', () async {
    msPollEvery = Duration.zero;
    final seen = <http.Request>[], img = await _plain(1472, 1104);
    var state = 'SUCCEED', polls = 0, bad = false;
    gptClient = _cf((r) async {
      seen.add(r);
      final u = r.url;
      if (bad || u.host == 'api-inference.modelscope.ai') return http.Response('{"errors":{"message":"bind Alibaba Cloud"}}', 401);
      if (u.path == '/v1/images/generations') return http.Response('{"task_id":"t1"}', 200);
      if (u.path == '/v1/tasks/t1') return http.Response('{"task_status":"${polls++ == 0 ? 'PENDING' : state}","output_images":["http://z.example/a.png"]}', 200);
      if (u.host == 'z.example') return http.Response.bytes(img, 200);
      return http.Response(jsonEncode({'result': {'image': base64Encode(img)}}), 200);
    });
    final g = GptSettings(cloudImage: true, cfAccount: s.cfAccount, cfToken: s.cfToken, cfImageModel: 'Qwen/Qwen-Image-2512', msKey: 'ms-key-1234567');
    Future<int> width() async => (await (await ui.instantiateImageCodec(await cfMakeImage(g, 'Bài mẫu'))).getNextFrame()).image.width;
    expect(await width(), 1280);
    expect(seen.map((r) => '${r.url}'), ['https://api-inference.modelscope.ai/v1/images/generations', 'https://api-inference.modelscope.cn/v1/images/generations', ...List.filled(2, 'https://api-inference.modelscope.cn/v1/tasks/t1'), 'https://z.example/a.png']);
    expect(jsonDecode(seen[1].body), {'model': 'Qwen/Qwen-Image-2512', 'prompt': cfWholePost(g, 'Bài mẫu'), 'size': '1472x1104'});
    expect(seen.take(4).every((r) => r.headers['authorization'] == 'Bearer ms-key-1234567'), isTrue);
    expect(seen.last.headers['authorization'], isNull);
    state = 'FAILED';
    expect(await width(), 1280);
    expect(seen.last.url.path, endsWith(cfImageModels.first.$1));
    bad = true;
    await expectLater(width(), throwsA(isA<GptError>().having((e) => e.message, 'message', allOf(contains('ModelScope không nhận mã'), contains('bind Alibaba')))));
    expect((await SharedPreferences.getInstance()).getStringList('cfLog')!.join(), isNot(contains('ms-key-1234567')));
    g.msKey = '';
    await expectLater(width(), throwsA(isA<GptError>().having((e) => e.message, 'message', contains('cần mã API ModelScope'))));
    cfLive.value = [];
  });

  test('keys typed on the PC arrive once; keys edited on the phone stay until the PC changes them', () async {
    FlutterSecureStorage.setMockInitialValues({'cfToken': 'old', 'agnesKey': 'agnes_on_phone'});
    final asked = <Map>[], old = client;
    addTearDown(() => client = old);
    client = MockClient((r) async {
      final b = jsonDecode(r.body) as Map;
      asked.add(b);
      return http.Response(jsonEncode(b['have'] == 5 ? {'at': 5} : {'at': 5, 'value': {'account': 'b' * 32, 'token': 'token_from_the_computer', 'modelscope': 'ms_from_the_computer'}}), 200);
    });
    expect(await GptSettings.pullKeys('fb'), isTrue);
    final g = await GptSettings.load();
    expect((g.cfAccount, g.cfToken, g.agnesKey, g.msKey), ('b' * 32, 'token_from_the_computer', 'agnes_on_phone', 'ms_from_the_computer'));
    expect(await GptSettings.pullKeys('fb'), isFalse);
    expect(asked.map((b) => (b['action'], b['userToken'], b['have'])), [('ai_keys', 'fb', 0), ('ai_keys', 'fb', 5)]);
  });

  test('bad keys never reach the network', () async {
    gptClient = MockClient((_) async => fail('called'));
    expect(cfConfigError('abc', 'x'), contains('32 ký tự'));
    await expectLater(cfMakeImage(GptSettings(cloudImage: true), 'x'), throwsA(isA<GptError>()));
  });

  test('headline block on top, phone tag at the bottom, the middle of the picture untouched', () async {
    final f = FontLoader('Be Vietnam Pro')..addFont(rootBundle.load('fonts/BeVietnamPro-ExtraBold.ttf'));
    await f.load();
    final img = (await (await ui.instantiateImageCodec(await captionImage(await _plain(640, 512), '*Đăng đều* vẫn không ai mua?', '0899779488'))).getNextFrame()).image;
    final px = (await img.toByteData())!;
    int at(int x, int y) => px.getUint32((y * 1280 + x) * 4);
    expect(at(60, 70), 0xFFD23FFF); // khối màu sau từ nhấn mạnh
    expect(at(640, 600), 0x3388CCFF);
    expect(at(1270, 1010), 0x3388CCFF);
    expect(at(70, 900), 0x0B1530FF);
  });
}
