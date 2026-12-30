// Tạo ảnh và viết bài miễn phí bằng Cloudflare Workers AI (tài khoản Cloudflare của người dùng).
// Bản PC: extension/chatgpt-connector/cloud-image.js, giữ giống nhau.
// Viết bài: Gemma, lỗi thì Llama. Ảnh: gửi thẳng cả bài viết kèm yêu cầu cho model ảnh, không chữ; AI viết bài đặt tiêu đề ngắn, app viết tiêu đề + số điện thoại lên ảnh để không sai dấu.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'cflog.dart';
import 'gpt.dart';

const cfWriteModel = '@cf/google/gemma-4-26b-a4b-it';
const cfTextModel = '@cf/meta/llama-4-scout-17b-16e-instruct';

/// id, tên, ghi chú, rộng, cao, số bước (0 = mặc định). Giá 29/12/2026: developers.cloudflare.com/workers-ai/platform/pricing;
/// 10.000 neuron miễn phí mỗi ngày, 0,011 USD / 1.000 neuron.
const cfImageModels = [
  // Không đưa FLUX.2 Klein 4B vào lại: nhận cả bài thì nó chép bài lên ảnh thành chữ rối (thử 29/12/2026).
  ('@cf/black-forest-labs/flux-2-klein-9b', 'FLUX.2 Klein 9B', 'Vẽ đẹp, đọc được cả bài tiếng Việt · miễn phí khoảng 6 ảnh/ngày · mua thêm khoảng 400đ/ảnh', 1280, 1024, 0),
  ('@cf/leonardo/phoenix-1.0', 'Leonardo Phoenix', 'Bám sát mô tả · miễn phí khoảng 4 ảnh/ngày · mua thêm khoảng 700đ/ảnh', 1024, 832, 25),
  ('@cf/leonardo/lucid-origin', 'Leonardo Lucid Origin', 'Hợp ảnh quảng cáo · miễn phí khoảng 3 ảnh/ngày · mua thêm khoảng 800đ/ảnh', 1024, 832, 25),
  ('@cf/black-forest-labs/flux-2-dev', 'FLUX.2 Dev', 'Nhiều chi tiết, vẽ lâu nhất · miễn phí khoảng 3 ảnh/ngày · mua thêm khoảng 900đ/ảnh', 1024, 832, 20),
  // Agnes AI (wiki.agnes-ai.com/en/docs/pricing): đang 0đ, giá niêm yết 0,010-0,018 USD/ảnh, có thể thu tiền bất cứ lúc nào.
  ('agnes-image-2.5-flash', 'Agnes Image 2.5 Flash', 'Bản mới nhất của Agnes AI · đang miễn phí (dùng thử) · cần mã API Agnes, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0),
  ('agnes-image-2.1-flash', 'Agnes Image 2.1 Flash', 'Bản trước, hợp ảnh nhiều chi tiết · đang miễn phí (dùng thử) · cần mã API Agnes, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0),
  ('agnes-image-2.0-flash', 'Agnes Image 2.0 Flash', 'Bản cũ, ảnh nhỏ hơn · đang miễn phí (dùng thử) · cần mã API Agnes, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0),
  // ModelScope của Alibaba: 200 xu tặng mỗi ngày, 1 xu một ảnh (free-llm.com/provider/modelscope, 29/12/2026).
  ('Qwen/Qwen-Image-2512', 'Qwen Image 2512', 'Của Alibaba · miễn phí khoảng 200 ảnh/ngày · cần mã API ModelScope, lỗi thì tự vẽ bằng Cloudflare', 1472, 1104, 0),
  ('Qwen/Qwen-Image-2.1-Turbo', 'Qwen Image 2.1 Turbo', 'Bản mới hơn của Alibaba, có thể chưa mở qua API · miễn phí khoảng 200 ảnh/ngày · cần mã API ModelScope, lỗi thì tự vẽ bằng Cloudflare', 1472, 1104, 0),
  ('Tongyi-MAI/Z-Image', 'Z-Image', 'Của Alibaba, nhẹ hơn Qwen · miễn phí khoảng 200 ảnh/ngày · cần mã API ModelScope, lỗi thì tự vẽ bằng Cloudflare', 1280, 1024, 0),
  // Model hãng khác qua Cloudflare (developers.cloudflare.com/ai/models): trừ tiền nạp trước. Giá GPT và Nano Banana tính theo token nên chỉ là ước tính.
  ('meta/muse-image-2.0', 'Meta Muse Image 2', 'Rẻ nhất trong nhóm trả phí · trả phí khoảng 270đ/ảnh · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0),
  // 1136x912 vừa dưới 1024x1024 điểm ảnh để Seedream tính giá mức 1K (0,016 USD), không phải 2K (0,028 USD).
  ('bytedance/seedream-5.5', 'Seedream 5.5', 'Của ByteDance (TikTok) · trả phí khoảng 420đ/ảnh · cần nạp tiền vào Cloudflare trước', 1136, 912, 0),
  ('klingai/kling-v4-image', 'Kling Image 4.0', 'Của Kuaishou, ảnh 2K · trả phí khoảng 1.650đ/ảnh · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0),
  ('google/nano-banana-3', 'Google Nano Banana 3', 'AI tự viết chữ lên ảnh · trả phí khoảng 1.000đ/ảnh (ước tính) · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0),
  ('openai/gpt-image-2.6-flare', 'GPT Image 2.6 Flare', 'AI tự viết chữ lên ảnh như ChatGPT · trả phí khoảng 1.100đ/ảnh (ước tính) · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0),
  ('openai/gpt-image-2.6-sunburst', 'GPT Image 2.6 Sunburst', 'Bản GPT mạnh nhất, chất lượng cao · trả phí khoảng 1.300đ/ảnh (ước tính) · cần nạp tiền vào Cloudflare trước', 1280, 1024, 0),
];
typedef CfImageModel = (String, String, String, int, int, int);
CfImageModel cfModel(String id) => cfImageModels.firstWhere((m) => m.$1 == id, orElse: () => cfImageModels.first);

bool cfIsAgnes(String model) => model.startsWith('agnes-');
bool cfIsModelScope(String model) => model.startsWith('Qwen/') || model.startsWith('Tongyi-MAI/');

/// Hãng vẽ ảnh theo model.
String cfPainter(String model) => cfIsAgnes(model) ? 'Agnes' : cfIsModelScope(model) ? 'ModelScope' : 'Cloudflare';

const _w = 1280, _h = 1024;

const cfDirect = '\nChữ tiếng Việt trên ảnh phải đúng dấu.';

// Viết yêu cầu theo hướng nên vẽ gì: thử 30/12/2026, dặn "không có bóng đèn, bong bóng chat" thì model vẽ đúng những thứ đó.
const cfWholeRules =
    'Yêu cầu:\n- Ý tưởng là một phép ẩn dụ bất ngờ: đồ vật quen thuộc ở tỉ lệ hoặc tình huống khác thường, nhìn vào hiểu ngay ý chính của bài.\n- Đúng cảm xúc của bài. Nếu cần có người thì đó là nhân vật hoạt hình 3D đang ở trong tình huống ẩn dụ ấy.\n- Bố cục: một phần ba phía trên khung là nền trơn một màu, để trống hoàn toàn. Toàn bộ hình khối và nhân vật nằm gọn trong hai phần ba phía dưới, cụm chính thật nổi bật và lệch phải.\n- Bảng màu tươi, tương phản mạnh, ánh sáng studio, chất liệu 3D tinh xảo như quảng cáo đoạt giải.\n- Ảnh thuần hình phủ kín khung, hoàn toàn không có chữ và số.';

const cfTitleAsk =
    'Đặt tiêu đề để in thật to lên ảnh quảng cáo của bài viết bên dưới.\n- Từ 3 đến 7 từ tiếng Việt đúng dấu, đọc lướt là hiểu ý chính.\n- Có sức gợi: chạm đúng nỗi lo của người đọc hoặc nói ngược điều họ đang nghĩ. Viết câu mới, không chép câu mở đầu.\n- Đặt 1 đến 3 từ quan trọng nhất giữa hai dấu sao, ví dụ: Khách quen *đi đâu* hết?\nChỉ trả về đúng một dòng tiêu đề.\n\nBài viết:\n';

const cfWholeStyle = '\n- Phong cách theo lời dặn sau, bỏ qua phần nói về chữ và số điện thoại: ';

/// Cả bài viết kèm yêu cầu, cho model vẽ không chữ.
String cfWholePost(GptSettings s, String post) {
  final own = s.imagePrompt.trim(), style = own.isEmpty || own == defaultImagePrompt ? '' : '$cfWholeStyle${own.length > 1500 ? own.substring(0, 1500) : own}';
  return 'Thiết kế phần hình của một áp phích quảng cáo sáng tạo cho bài viết bên dưới. Đọc cả bài, nắm ý chính, rồi nghĩ ra một ý tưởng hình ảnh độc đáo chỉ hợp với riêng bài này.\n$cfWholeRules$style${s.promo == null ? '' : '\n- ${s.promo!.image}'}\n\nBài viết:\n${post.length > 3000 ? post.substring(0, 3000) : post}\n\n$safeImageRules';
}

const cfNegative = 'text, letters, numbers, watermark, logo, blurry, low quality, deformed hands, extra fingers';
const cfNoWeb =
    '\nBạn không truy cập được web: không nói đã đọc Reddit hay trang nào, không dẫn nguồn, không bịa số liệu; nếu có mục sources thì để danh sách rỗng.';

/// Account ID / mã API có đúng dạng không; null là dùng được.
String? cfConfigError(String account, String token) {
  if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(account.trim())) return 'Account ID Cloudflare gồm 32 ký tự (chữ a-f và số). Kiểm tra lại.';
  if (!RegExp(r'^[\w-]{20,200}$').hasMatch(token.trim())) return 'Chưa có mã API Cloudflare, hoặc mã dán bị thừa/thiếu ký tự.';
  return null;
}

/// Model đang chọn có cần mã Agnes mà chưa có không; null là dùng được.
String? agnesKeyError(String model, String key) =>
    cfIsAgnes(model) && !RegExp(r'^[\x21-\x7e]{10,300}$').hasMatch(key.trim()) ? 'Model Agnes cần mã API Agnes. Dán mã, hoặc chọn model khác.' : null;

/// Như [agnesKeyError], cho model ModelScope.
String? msKeyError(String model, String key) =>
    cfIsModelScope(model) && !RegExp(r'^[\x21-\x7e]{10,300}$').hasMatch(key.trim()) ? 'Model này cần mã API ModelScope. Dán mã, hoặc chọn model khác.' : null;

(int, String) _cfError(String body) {
  try {
    final e = ((jsonDecode(body) as Map)['errors'] as List).first as Map;
    return (int.tryParse('${e['code']}') ?? 0, '${e['message'] ?? ''}');
  } catch (_) {
    return (0, '');
  }
}

String cfErrorText(int status, String body) {
  final (code, msg) = _cfError(body);
  if (code == 3036) return 'Cloudflare hết lượt miễn phí hôm nay. Có lượt mới lúc 7 giờ sáng (giờ Việt Nam).';
  if (status == 402 || const [2021, 2049, 2052].contains(code)) {
    return 'Model này cần nạp tiền trước vào Cloudflare (trang AI Gateway, mục Credits). Nạp xong thử lại, hoặc chọn model miễn phí.';
  }
  if (status == 401 || status == 403 && code != 5035 || const [9109, 10000, 10001].contains(code)) {
    return 'Cloudflare không nhận mã API hoặc Account ID. Kiểm tra lại ở nút ⚙ (mã cần quyền Workers AI).';
  }
  if (status == 429) return 'Cloudflare đang quá tải, thử lại sau ít phút.';
  return 'Cloudflare báo lỗi: ${msg.isEmpty ? 'HTTP $status' : msg}';
}

/// Dòng đầu có chữ của bài, bỏ Markdown, hashtag và biểu tượng; dài quá thì cắt ở ranh giới từ. Chỉ dùng khi AI không đặt được tiêu đề.
String imageHeadline(String text) {
  final junk = RegExp(r'[\p{Extended_Pictographic}\u{1F3FB}-\u{1F3FF}\u{1F1E6}-\u{1F1FF}\u200D\uFE0F*_#`]', unicode: true);
  for (final line in text.split('\n')) {
    final t = line.replaceAll(RegExp(r'#[\p{L}\p{N}_]+', unicode: true), '').replaceAll(junk, '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (!RegExp(r'\p{L}', unicode: true).hasMatch(t)) continue;
    if (t.length <= 60) return t;
    final first = RegExp(r'^.{12,60}?[.!?…,:](?=\s)', unicode: true).firstMatch(t);
    return first?[0]!.replaceFirst(RegExp(r'[,:]$'), '') ?? '${t.substring(0, 60).replaceFirst(RegExp(r'\s+\S*$'), '')}…';
  }
  return '';
}

/// Dòng tiêu đề AI trả về; '' là không dùng được (dài quá, không có chữ).
String imageTitleOf(String answer) {
  final line = answer.split('\n').firstWhere(RegExp(r'\p{L}', unicode: true).hasMatch, orElse: () => '');
  final t = line
      .trim()
      .replaceFirstMapped(RegExp(r'^\*\*(.*)\*\*$'), (m) => m[1]!)
      .replaceFirst(RegExp(r'^\s*(tiêu đề|headline)\s*:\s*', caseSensitive: false, unicode: true), '')
      .replaceAll(RegExp(r'["“”#_`]|\p{Extended_Pictographic}', unicode: true), '')
      .replaceAll(RegExp(r'\*+'), '*')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final plain = t.replaceAll('*', '');
  return plain.length > 60 ? '' : t.split('*').length.isOdd ? t : plain; // dấu sao lẻ thì bỏ hết
}

/// Số điện thoại viết lên ảnh: số nằm trong prompt tạo ảnh; bỏ số khỏi prompt thì ảnh không có số.
String imagePhone(String prompt) => RegExp(r'(?<!\d)0\d{9}(?!\d)').firstMatch(prompt)?[0] ?? '';

Future<dynamic> _run(GptSettings s, String model, http.BaseRequest Function(Uri) build, {int seconds = 90, required String step}) async {
  for (var attempt = 0; ; attempt++) {
    final req = build(Uri.parse('https://api.cloudflare.com/client/v4/accounts/${s.cfAccount.trim()}/ai/run${model.isEmpty ? '' : '/$model'}'));
    req.headers['authorization'] = 'Bearer ${s.cfToken.trim()}';
    final Object? sent = req is http.Request ? req.body : (req as http.MultipartRequest).fields;
    final log = cfStart(attempt == 0 ? step : '$step (thử lại lần $attempt)', model.isEmpty ? '${(jsonDecode('$sent') as Map)['model']}' : model, sent);
    final http.Response r;
    try {
      r = await (() async => http.Response.fromStream(await gptClient.send(req)))().timeout(Duration(seconds: seconds));
    } catch (e) {
      await log.done(e is TimeoutException ? 'Không trả lời sau $seconds giây.' : 'Lỗi mạng: $e');
      if (e is! TimeoutException) rethrow;
      throw GptError('Cloudflare quá $seconds giây không trả lời, thử lại.');
    }
    if (r.statusCode < 400 && (r.headers['content-type'] ?? '').startsWith('image/')) {
      await log.done('Ảnh ${r.bodyBytes.length ~/ 1024} KB', ok: true); // Phoenix trả thẳng tệp ảnh
      return r.bodyBytes;
    }
    final body = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode < 400) {
      try {
        final j = jsonDecode(body);
        if (j is Map && j['success'] != false) {
          await log.done(body, ok: true);
          return j['result'] ?? j;
        }
      } catch (_) {}
    }
    await log.done('HTTP ${r.statusCode} ${_cfError(body).$2}\n$body');
    if (r.statusCode == 429 && _cfError(body).$1 != 3036 && attempt < 2) {
      await Future.delayed(Duration(seconds: 2 * (attempt + 1)));
      continue;
    }
    throw GptError(cfErrorText(r.statusCode, body));
  }
}

Future<String> _chat(GptSettings s, String model, Map body, String step) async {
  final j = await _run(
    s,
    model,
    (u) => http.Request('POST', u)
      ..headers['content-type'] = 'application/json'
      ..body = jsonEncode(body),
    step: step,
  );
  final choice = j is Map ? (j['choices'] as List?)?.firstOrNull as Map? : null;
  final text = '${(j is Map ? j['response'] : null) ?? choice?['message']?['content'] ?? ''}'.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
  if (text.isEmpty || choice?['finish_reason'] == 'length') throw GptError('Cloudflare chưa viết xong, thử lại.');
  return text;
}

void _needConfig(GptSettings s) {
  final bad = cfConfigError(s.cfAccount, s.cfToken) ?? (s.cloudImage ? agnesKeyError(s.cfImageModel, s.agnesKey) ?? msKeyError(s.cfImageModel, s.msKey) : null);
  if (bad != null) throw GptError('$bad Sửa ở nút ⚙.');
}

Future<String> _ask(GptSettings s, List<Map> messages, int tokens, String step) async {
  try {
    return await _chat(s, cfWriteModel, {
      'messages': messages,
      'max_completion_tokens': tokens,
      'temperature': 0.8,
      'chat_template_kwargs': {'enable_thinking': false},
    }, step);
  } catch (e) {
    if (e is GptError && RegExp('hết lượt|không nhận mã').hasMatch(e.message)) rethrow;
    return _chat(s, cfTextModel, {'messages': messages, 'max_tokens': tokens, 'temperature': 0.8}, '$step (model dự phòng)');
  }
}

/// Viết bài theo [prompt] (đã kèm quy định nội dung).
Future<String> cfWritePost(GptSettings s, String prompt) async {
  _needConfig(s);
  return _ask(s, [
    {'role': 'user', 'content': '$prompt$cfNoWeb'},
  ], 4096, 'Viết bài');
}

/// Tiêu đề ngắn in lên ảnh, từ quan trọng nằm giữa hai dấu sao. Không bao giờ ném lỗi: AI không đặt được thì lấy dòng đầu của bài.
Future<String> _makeTitle(GptSettings s, String post) async {
  var title = '';
  try {
    title = imageTitleOf(await _ask(s, [
      {'role': 'user', 'content': '$cfTitleAsk${post.length > 3000 ? post.substring(0, 3000) : post}\n\n$safePostRules'},
    ], 200, 'Đặt tiêu đề trên ảnh'));
  } catch (_) {}
  return title.isEmpty ? imageHeadline(post) : title;
}

/// Mã của Agnes / ModelScope sai: báo để sửa, không vẽ thay bằng Cloudflare.
class _KeyError extends GptError {
  _KeyError(super.message);
}

/// Agnes gọi thẳng máy chủ của hãng bằng mã riêng; gửi cả bài viết kèm yêu cầu.
Future<String> _agnes(GptSettings s, String model, String prompt) async {
  final body = jsonEncode({
    'model': model,
    'prompt': prompt,
    if (model.contains('-2.0-')) 'size': '1024x768' else ...{'size': '2K', 'ratio': '4:3'},
    'return_base64': true,
  });
  final log = cfStart('Vẽ ảnh bằng Agnes', model, body);
  final http.Response r;
  try {
    r = await gptClient
        .post(
          Uri.parse('https://apihub.agnes-ai.com/v1/images/generations'),
          headers: {'content-type': 'application/json', 'authorization': 'Bearer ${s.agnesKey.trim()}'},
          body: body,
        )
        .timeout(const Duration(seconds: 180));
  } catch (e) {
    await log.done(e is TimeoutException ? 'Agnes quá 180 giây không trả lời.' : 'Lỗi mạng: $e');
    rethrow;
  }
  final text = utf8.decode(r.bodyBytes, allowMalformed: true);
  String? image;
  try {
    final d = ((jsonDecode(text) as Map)['data'] as List).first as Map;
    image = (d['b64_json'] ?? d['url']) as String?;
  } catch (_) {}
  final ok = r.statusCode < 400 && (image ?? '').isNotEmpty;
  await log.done(ok ? text : 'HTTP ${r.statusCode}\n$text', ok: ok);
  if (r.statusCode == 401) throw _KeyError('Agnes không nhận mã API. Kiểm tra lại mã Agnes ở nút ⚙.');
  if (!ok) throw GptError('Agnes lỗi HTTP ${r.statusCode}');
  return image!;
}

/// Khoảng cách giữa hai lần hỏi ModelScope; test đổi cho nhanh.
Duration msPollEvery = const Duration(seconds: 3);

/// ModelScope: gửi yêu cầu, nhận mã việc rồi hỏi lại tới khi có ảnh. Mã tạo ở trang quốc tế (.ai) hay trang Trung Quốc (.cn) đều thử.
Future<String> _modelScope(GptSettings s, String model, String prompt, int width, int height) async {
  final body = jsonEncode({'model': model, 'prompt': prompt, 'size': '${width}x$height'});
  final log = cfStart('Vẽ ảnh bằng ModelScope', model, body), end = DateTime.now().add(const Duration(seconds: 180));
  final head = {'content-type': 'application/json', 'authorization': 'Bearer ${s.msKey.trim()}'};
  late http.Response r;
  Map j = {};
  Future<void> read(Future<http.Response> f) async {
    r = await f.timeout(const Duration(seconds: 60));
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true)) as Map;
    } catch (_) {
      j = {};
    }
  }

  try {
    var host = '';
    for (host in const ['ai', 'cn']) {
      await read(gptClient.post(Uri.parse('https://api-inference.modelscope.$host/v1/images/generations'), headers: {...head, 'x-modelscope-async-mode': 'true'}, body: body));
      if (r.statusCode != 401) break;
    }
    final id = r.statusCode < 400 ? j['task_id'] : null;
    while (id != null && j['task_status'] != 'SUCCEED' && j['task_status'] != 'FAILED' && DateTime.now().isBefore(end)) {
      await Future.delayed(msPollEvery);
      await read(gptClient.get(Uri.parse('https://api-inference.modelscope.$host/v1/tasks/${Uri.encodeComponent('$id')}'), headers: {...head, 'x-modelscope-task-type': 'image_generation'}));
    }
  } catch (e) {
    await log.done(e is TimeoutException ? 'ModelScope không trả lời.' : 'Lỗi mạng: $e');
    rethrow;
  }
  final image = j['task_status'] == 'SUCCEED' ? (j['output_images'] as List?)?.firstOrNull as String? : null;
  final nested = j['errors'] ?? j['error'];
  var why = '${(nested is Map ? nested['message'] : null) ?? j['message'] ?? ''}';
  if (why.length > 200) why = why.substring(0, 200);
  await log.done(image != null ? jsonEncode(j) : 'HTTP ${r.statusCode} $why\n${jsonEncode(j)}', ok: image != null);
  if (r.statusCode == 401) {
    throw _KeyError('ModelScope không nhận mã API. Kiểm tra lại mã và việc liên kết tài khoản Alibaba Cloud.${why.isEmpty ? '' : ' ModelScope báo: $why'}');
  }
  if (image == null) throw GptError('ModelScope không vẽ được ảnh.');
  return image.replaceFirst(RegExp('^http:'), 'https:');
}

/// Ảnh trả về dạng link hoặc base64.
Future<Uint8List> _bytesOf(String image) async {
  if (!image.startsWith('https:')) return base64Decode(image.replaceFirst(RegExp(r'^data:[^,]*,'), ''));
  final log = cfStart('Tải ảnh về', Uri.parse(image).host, image);
  final http.Response r;
  try {
    r = await gptClient.get(Uri.parse(image)).timeout(const Duration(seconds: 60));
  } catch (e) {
    await log.done('Lỗi mạng: $e');
    rethrow;
  }
  await log.done(r.statusCode < 400 ? 'Ảnh ${r.bodyBytes.length ~/ 1024} KB' : 'HTTP ${r.statusCode}', ok: r.statusCode < 400);
  if (r.statusCode >= 400) throw GptError('Ảnh đã vẽ xong nhưng không tải về được (HTTP ${r.statusCode}), thử lại.');
  return r.bodyBytes;
}

/// Tạo ảnh cho bài viết. Trả về bytes PNG đã có tiêu đề + số điện thoại.
Future<Uint8List> cfMakeImage(GptSettings s, String post) async {
  _needConfig(s);
  var (model, _, _, width, height, steps) = cfModel(s.cfImageModel);
  final painter = cfPainter(model), own = painter != 'Cloudflare', paid = !own && !model.startsWith('@cf/');
  // GPT và Nano Banana viết đúng chữ tiếng Việt nên nhận nguyên prompt ảnh như ChatGPT; model khác vẽ không chữ, app viết chữ lên.
  final direct = model.startsWith('openai/') || model.startsWith('google/');
  final prompt = direct
      ? imageMessage(s, post) + cfDirect
      : cfWholePost(s, post);
  final title = direct ? Future.value('') : s.promo != null ? Future.value(s.promo!.title) : _makeTitle(s, post); // chạy song song với lúc vẽ
  http.Request json(Uri u, Map body) => http.Request('POST', u)
    ..headers['content-type'] = 'application/json'
    ..body = jsonEncode(body);
  if (own) {
    // Hết lượt, nghẽn hay mất mạng: vẽ bằng model Cloudflare đầu danh sách. Mã sai thì báo để sửa.
    String? image;
    try {
      image = painter == 'Agnes' ? await _agnes(s, model, prompt) : await _modelScope(s, model, prompt, width, height);
      return await captionImage(await _bytesOf(image), await title, imagePhone(s.imagePrompt));
    } on _KeyError {
      rethrow;
    } catch (e) {
      if (image != null) await cfStart('Mở ảnh $painter trả về', model, image).done('Không mở được ảnh: $e');
    }
    (model, _, _, width, height, steps) = cfImageModels.first;
  }
  final drawn = await _run(
    s,
    paid ? '' : model,
    seconds: paid ? 180 : 90,
    step: own ? '$painter lỗi, vẽ bằng Cloudflare' : 'Vẽ ảnh',
    (u) {
      if (paid) {
        return json(u, {
          'model': model,
          'input': {
            'prompt': prompt,
            if (model.startsWith('bytedance/')) ...{'size': '${width}x$height', 'output_format': 'jpeg', 'background': 'opaque', 'watermark': false}
            else if (model.startsWith('klingai/')) ...{'aspect_ratio': '4:3', 'resolution': '2k', 'n': 1}
            else if (model.startsWith('google/')) ...{'aspect_ratio': '5:4', 'resolution': '1K', 'output_format': 'jpg'} else ...{'size': '${width}x$height', 'output_format': 'jpeg'},
            if (model.startsWith('openai/')) 'quality': model.endsWith('sunburst') ? 'high' : 'medium',
            if (model.startsWith('meta/')) 'n': 1,
          },
        });
      }
      if (model.startsWith('@cf/leonardo/')) {
        return json(u, {'prompt': prompt, 'width': width, 'height': height, 'num_steps': steps, if (model.contains('phoenix')) 'negative_prompt': cfNegative});
      }
      return http.MultipartRequest('POST', u)..fields.addAll({'prompt': prompt, 'width': '$width', 'height': '$height', if (steps > 0) 'steps': '$steps'});
    },
  );
  final image = drawn is Map ? drawn['image'] ?? (drawn['images'] as List?)?.firstOrNull : null; // Seedream chỉ trả về danh sách images
  final Uint8List bytes;
  if (drawn is Uint8List) {
    bytes = drawn;
  } else if (image is! String || image.isEmpty) {
    throw GptError('Cloudflare không trả về ảnh, thử lại.');
  } else {
    bytes = await _bytesOf(image);
  }
  return captionImage(bytes, await title, direct ? '' : imagePhone(s.imagePrompt));
}

/// Viết [title] thật to phía trên, nền lấy đúng màu của ảnh nên chữ liền với hình; từ nằm giữa hai dấu sao có khối màu. [phone] là nhãn nhỏ góc dưới.
Future<Uint8List> captionImage(Uint8List bytes, String title, String phone) async {
  final img = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
  final w = _w.toDouble(), h = _h.toDouble();
  // Khác tỉ lệ thì cắt bớt mép, không kéo méo.
  final k = min(img.width / w, img.height / h);
  final src = ui.Rect.fromCenter(center: ui.Offset(img.width / 2, img.height / 2), width: w * k, height: h * k);
  void picture(ui.Canvas c) => c.drawImageRect(img, src, ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..filterQuality = ui.FilterQuality.high);
  final rec = ui.PictureRecorder(), c = ui.Canvas(rec);
  picture(c);
  const pad = 64.0, navy = ui.Color(0xFF0B1530), white = ui.Color(0xFFFFFFFF);
  ui.Paragraph text(String t, double size, ui.Color color) {
    final b = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Be Vietnam Pro', fontWeight: ui.FontWeight.w800, fontSize: size, height: 1.3))
      ..pushStyle(ui.TextStyle(color: color))
      ..addText(t);
    return b.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  // Cụm nhấn mạnh đi liền một khối cùng dấu câu, dài quá thì thôi nhấn.
  final parts = title.replaceAllMapped(RegExp(r'\*([^*]+)\*([.,!?…:;]+)'), (m) => '*${m[1]}${m[2]}*').split('*');
  final words = [
    for (final (i, part) in parts.indexed)
      for (final t in i.isOdd && part.length <= 22 ? [part.trim()] : part.split(' '))
        if (t.isNotEmpty) (t, i.isOdd && part.length <= 22),
  ];
  if (words.isNotEmpty) {
    var size = 104.0;
    late List<List<(String, bool, double, double)>> lines; // chữ, nhấn mạnh, x, rộng
    for (; ; size -= 8) {
      lines = [];
      var x = 0.0, fits = true;
      for (final (t, hot) in words) {
        final tw = text(t, size, white).maxIntrinsicWidth;
        if (lines.isEmpty || x + tw > w - pad * 2) {
          lines.add([]);
          x = 0;
        }
        lines.last.add((t, hot, x, tw));
        x += tw + size * 0.26;
        fits = fits && tw <= w - pad * 2;
      }
      if (fits && lines.length <= 2 || size <= 56) break;
    }
    final step = size * 1.3, end = (pad + lines.length * step).round();
    // Màu trung bình của vùng đặt chữ.
    final small = ui.PictureRecorder();
    picture(ui.Canvas(small));
    final px = (await (await small.endRecording().toImage(_w, end)).toByteData())!;
    var r = 0, g = 0, b = 0, n = 0;
    for (var i = 0; i + 3 < px.lengthInBytes; i += 4 * 97, n++) {
      r += px.getUint8(i);
      g += px.getUint8(i + 1);
      b += px.getUint8(i + 2);
    }
    r ~/= n;
    g ~/= n;
    b ~/= n;
    final light = r * 0.3 + g * 0.59 + b * 0.11 > 140, yellow = r > 190 && g > 150 && b < 130;
    c.drawRect(
      ui.Rect.fromLTWH(0, 0, w, end + 70),
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, end + 70), [
          ui.Color.fromRGBO(r, g, b, 0.75),
          ui.Color.fromRGBO(r, g, b, 0.6),
          ui.Color.fromRGBO(r, g, b, 0),
        ], const [0, 0.65, 1]),
    );
    double top(int i) => pad * 0.75 + step * i;
    final block = ui.Paint()..color = yellow ? const ui.Color(0xFFD81E3A) : const ui.Color(0xFFFFD23F);
    for (final (i, l) in lines.indexed) {
      for (final (_, hot, x, tw) in l) {
        if (hot) c.drawRect(ui.Rect.fromLTWH(x + pad - size * 0.12, top(i) + step / 2 - size * 0.58, tw + size * 0.24, size * 1.16), block);
      }
    }
    for (final (i, l) in lines.indexed) {
      for (final (t, hot, x, _) in l) {
        c.drawParagraph(text(t, size, hot ? (yellow ? white : navy) : (light ? navy : white)), ui.Offset(x + pad, top(i)));
      }
    }
  }
  if (phone.isNotEmpty) {
    final tel = text('☎ $phone', 40, white);
    c.drawRect(ui.Rect.fromLTWH(pad, h - pad - 72, tel.maxIntrinsicWidth + 56, 72), ui.Paint()..color = navy);
    c.drawParagraph(tel, ui.Offset(pad + 28, h - pad - 36 - tel.height / 2));
  }
  final out = await (await rec.endRecording().toImage(_w, _h)).toByteData(format: ui.ImageByteFormat.png);
  return out!.buffer.asUint8List();
}
