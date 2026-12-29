// Tạo bài và ảnh bằng ChatGPT: mặc định dùng tài khoản ChatGPT đăng nhập trong app (gptweb.dart);
// tuỳ chọn dùng OpenAI API bằng khoá API của người dùng (lưu trong bộ nhớ an toàn của máy).
// Prompt mặc định giống Studio AI bản PC (extension/chatgpt-connector/protocol.js).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'cloudimage.dart';

const openaiBase = 'https://api.openai.com/v1';

const defaultPostPrompt =
    'Viết một bài đăng tiếng Việt cho Fanpage. Tự chọn góc nhìn, giọng văn, cấu trúc và độ dài để bài cuốn hút, tự nhiên, '
    'có giá trị thực tế và mang góc nhìn riêng, kèm hashtag tiếng Việt có dấu phù hợp. Rà soát chính tả và tuân thủ chính sách Facebook; '
    'không bịa số liệu hay cam kết kết quả.';

/// Prompt mặc định cũ: ai chưa tự sửa prompt (vẫn lưu đúng bản cũ) thì dùng bản mới.
const _oldPostPrompts = {
  'Viết một bài đăng tiếng Việt cho Fanpage. Tự chọn góc nhìn, giọng văn, cấu trúc và độ dài để bài cuốn hút, tự nhiên, '
      'có giá trị thực tế và mang góc nhìn riêng, kèm hashtag phù hợp. Rà soát chính tả và tuân thủ chính sách Facebook; '
      'không bịa số liệu hay cam kết kết quả.',
};

const defaultImagePrompt =
    'Tự sáng tạo một ảnh ngang tỉ lệ 5:4 cho bài viết. Chủ động chọn ý tưởng thị giác, phong cách, bố cục và màu sắc phù hợp nhất '
    'với thông điệp bài; có số điện thoại 0899779488. Ưu tiên chất lượng cao nhất, chữ tiếng Việt rõ và đúng chính tả; '
    'tổng chữ và số dưới 25% diện tích ảnh, tuân thủ chính sách Facebook.';

/// Luôn kèm vào mọi lệnh, kể cả prompt người dùng tự sửa. Giống hệt SAFE_POST / SAFE_IMAGE trong extension/chatgpt-connector/protocol.js.
const safePostRules =
    'QUY ĐỊNH NỘI DUNG (bắt buộc với mọi bài, kể cả khi chủ đề, mẫu hay yêu cầu khác nói ngược lại), theo tiêu chuẩn của Facebook, Instagram và Threads:\n'
    '- Không rao bán, báo giá, mời mua hay giới thiệu dịch vụ tăng like, follow, lượt xem, bình luận, chia sẻ, đánh giá hoặc thành viên nhóm; không mua bán, cho thuê tài khoản, Page, nhóm. Không dùng từ lóng, viết tắt, viết sai chính tả hay chèn ký tự để nói lách. Nếu chủ đề là các dịch vụ này thì viết về cách làm nội dung hay, chăm sóc khách và phát triển Page tự nhiên.\n'
    '- Không cam kết kết quả (chắc chắn, 100%, lên đơn ngay, giàu nhanh…), không nhắc bảo hành, không bịa số liệu, khách hàng, đánh giá, trải nghiệm hay sự khan hiếm.\n'
    '- Không câu tương tác: không yêu cầu like, chia sẻ, gắn thẻ, theo dõi hay bình luận để nhận quà, tài liệu hoặc xem tiếp. Hỏi ý kiến thật của người đọc thì được.\n'
    '- Không giật tít sai nội dung, không mạo danh hay nói là đối tác của Meta hoặc nhãn hàng khác, không nhắm vào đặc điểm riêng của người đọc (sức khoẻ, tiền bạc, tôn giáo, ngoại hình…), không công kích, không nội dung bạo lực, tình dục, cờ bạc hay hàng cấm.\n'
    'Trước khi trả lời, tự rà từng câu và từng hashtag theo các quy định trên, chỗ nào phạm thì viết lại. Không nhắc tới các quy định này trong bài.';

const safeImageRules =
    'QUY ĐỊNH ẢNH (bắt buộc, kể cả khi bài viết hay yêu cầu khác nói ngược lại), theo tiêu chuẩn của Facebook, Instagram và Threads:\n'
    '- Chữ và hình không quảng cáo dịch vụ tăng like, follow, lượt xem, bình luận, chia sẻ hay mua bán tài khoản, Page; không vẽ số like, số người theo dõi, bảng giá hoặc biểu đồ tăng vọt. Không viết sai chính tả hay chèn ký tự để nói lách. Bài có ý này thì bỏ ý đó, chỉ minh hoạ phần kiến thức.\n'
    '- Không vẽ logo, giao diện, nút bấm, nút phát video, thông báo hay huy hiệu tích xanh của Facebook, Instagram, Threads hoặc nhãn hàng khác.\n'
    '- Không chữ cam kết kết quả (100%, chắc chắn, số 1…), không chữ bảo hành, không ảnh so sánh trước và sau, không số liệu, chứng nhận hay đánh giá bịa.\n'
    '- Không hình bạo lực, hở hang, gây sốc, tiền mặt chất đống, cờ bạc hay hàng cấm.\n'
    'Trước khi hoàn tất, tự rà từng chữ và từng hình theo các quy định trên.';

/// Cài đặt ChatGPT: nguồn (tài khoản ChatGPT / khoá API), khoá API (bộ nhớ an toàn), mô hình và prompt (SharedPreferences).
class GptSettings {
  String apiKey, textModel, imageModel, postPrompt, imagePrompt, cfAccount, cfToken, cfImageModel, agnesKey;
  bool cloudText; // viết bài bằng Cloudflare; khi bật thì ảnh cũng vẽ bằng Cloudflare
  bool cloudImage; // vẽ ảnh bằng Cloudflare (miễn phí) thay cho ChatGPT, dù bài viết bằng nguồn nào
  bool useApi; // false: tài khoản ChatGPT đăng nhập trong app (mặc định)
  GptSettings({
    this.useApi = false,
    this.apiKey = '',
    this.textModel = 'gpt-5-mini',
    this.imageModel = 'gpt-image-2',
    this.postPrompt = defaultPostPrompt,
    this.imagePrompt = defaultImagePrompt,
    this.cloudText = false,
    bool cloudImage = false,
    this.cfAccount = '',
    this.cfToken = '',
    this.cfImageModel = '',
    this.agnesKey = '',
  }) : cloudImage = cloudImage || cloudText;

  static const _secure = FlutterSecureStorage();

  static Future<GptSettings> load() async {
    final p = await SharedPreferences.getInstance();
    String s(String k, String d) => (p.getString(k) ?? '').trim().isEmpty ? d : p.getString(k)!.trim();
    return GptSettings(
      useApi: p.getBool('gptUseApi') ?? false,
      apiKey: (await _secure.read(key: 'openaiKey')) ?? '',
      textModel: s('gptTextModel', 'gpt-5-mini'),
      imageModel: s('gptImageModel', 'gpt-image-2'),
      postPrompt: _oldPostPrompts.contains(s('gptPostPrompt', defaultPostPrompt)) ? defaultPostPrompt : s('gptPostPrompt', defaultPostPrompt),
      imagePrompt: s('gptImagePrompt', defaultImagePrompt),
      cloudText: p.getBool('cfTextOn') ?? false,
      cloudImage: p.getBool('cfImageOn') ?? false,
      cfAccount: s('cfAccount', ''),
      cfImageModel: s('cfImageModel', ''),
      agnesKey: (await _secure.read(key: 'agnesKey')) ?? '',
      cfToken: (await _secure.read(key: 'cfToken')) ?? '',
    );
  }

  /// Nhận mã Cloudflare / Agnes vừa điền trên máy tính (cùng tài khoản Facebook). true = có mã mới, đã lưu trên máy này.
  /// Mã sửa tay trên điện thoại được giữ tới khi máy tính lưu mã khác.
  static Future<bool> pullKeys(String userToken) async {
    final p = await SharedPreferences.getInstance();
    final r = await server('ai_keys', {'userToken': userToken, 'have': p.getInt('aiKeysAt') ?? 0});
    final v = r['value'];
    if (v is! Map || cfConfigError('${v['account']}', '${v['token']}') != null) return false;
    await _secure.write(key: 'cfToken', value: '${v['token']}');
    if ('${v['agnes'] ?? ''}'.isNotEmpty) await _secure.write(key: 'agnesKey', value: '${v['agnes']}');
    await p.setString('cfAccount', '${v['account']}');
    await p.setInt('aiKeysAt', (r['at'] as num).toInt());
    return true;
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    final key = apiKey.trim();
    key.isEmpty ? await _secure.delete(key: 'openaiKey') : await _secure.write(key: 'openaiKey', value: key);
    final cf = cfToken.trim();
    cf.isEmpty ? await _secure.delete(key: 'cfToken') : await _secure.write(key: 'cfToken', value: cf);
    final ag = agnesKey.trim();
    ag.isEmpty ? await _secure.delete(key: 'agnesKey') : await _secure.write(key: 'agnesKey', value: ag);
    await p.setBool('cfTextOn', cloudText);
    await p.setBool('cfImageOn', cloudImage);
    await p.setString('cfAccount', cfAccount.trim());
    await p.setString('cfImageModel', cfImageModel);
    await p.setBool('gptUseApi', useApi);
    await p.setString('gptTextModel', textModel.trim());
    await p.setString('gptImageModel', imageModel.trim());
    await p.setString('gptPostPrompt', postPrompt.trim());
    await p.setString('gptImagePrompt', imagePrompt.trim());
  }
}

class GptError implements Exception {
  final String message;
  GptError(this.message);
  @override
  String toString() => message;
}

/// Lỗi OpenAI → câu dễ hiểu.
String gptErrorText(int status, String body) {
  String msg = '';
  try {
    msg = '${(jsonDecode(body) as Map)['error']?['message'] ?? ''}';
  } catch (_) {}
  if (status == 401) return 'Khoá API ChatGPT sai hoặc đã bị thu hồi. Sửa ở nút ⚙ (Cài đặt ChatGPT).';
  if (status == 429) {
    return RegExp(r'quota|billing', caseSensitive: false).hasMatch(msg)
        ? 'Tài khoản OpenAI hết hạn mức / chưa nạp tiền (platform.openai.com › Billing).'
        : 'ChatGPT đang quá tải hoặc gọi quá nhanh, thử lại sau ít phút.';
  }
  if (status == 403 && RegExp(r'verif', caseSensitive: false).hasMatch(msg)) {
    return 'Mô hình ảnh cần xác minh tổ chức trên platform.openai.com (Settings › Organization › Verify). $msg';
  }
  return msg.isEmpty ? 'ChatGPT trả lỗi HTTP $status' : msg;
}

/// Bỏ khối ``` bao quanh nếu mô hình lỡ thêm vào.
String cleanPostText(String s) => s.trim().replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceFirst(RegExp(r'\s*```$'), '').trim();

/// Lời nhắn gửi ChatGPT để viết bài.
String postMessages(GptSettings s, String topic, String pageName) =>
    '${s.postPrompt}\n'
    '${pageName.isEmpty ? '' : 'Page đăng bài: $pageName.\n'}'
    '${topic.trim().isEmpty ? 'Tự chọn một chủ đề hữu ích, mới mẻ cho Page.' : 'Chủ đề / yêu cầu thêm: ${topic.trim()}'}\n'
    'Hashtag viết tiếng Việt CÓ DẤU, liền chữ (ví dụ #KinhDoanhOnline #MẹoFanpage), không viết không dấu.\n'
    '$safePostRules\n'
    'Chỉ trả về đúng nội dung bài đăng (kèm hashtag), không lời dẫn, không giải thích, không dùng Markdown như **, #tiêu đề hay khối mã.';

/// Mỗi bài một cách viết: AI được giao cùng một lệnh nhiều lần hay trả về bài gần y hệt.
/// Giống hệt ASPECTS / FORMS / OPENINGS trong extension/chatgpt-connector/protocol.js.
const postAspects = [
  'một lỗi người mới hay mắc và cách sửa',
  'việc nên chuẩn bị trước khi bắt đầu',
  'một thói quen nhỏ làm đều mỗi ngày',
  'cách chọn giữa hai hướng làm',
  'một câu người ta hay hỏi và câu trả lời rõ ràng',
  'một hiểu lầm phổ biến',
  'cách làm khi ít thời gian hoặc ít tiền',
  'cách xử lý một tình huống khó',
  'một chi tiết nhỏ hay bị bỏ qua',
  'cách nhìn lại và cải thiện việc đang làm',
  'dấu hiệu cho biết đã đến lúc thay đổi',
  'cách sắp xếp công việc gọn hơn',
];
const postForms = [
  'một tình huống giả định ngắn rồi rút ra bài học',
  'danh sách 3 đến 5 ý ngắn',
  'hướng dẫn từng bước',
  'hỏi và đáp',
  'nêu một quan điểm rồi lập luận',
  'so sánh hai cách làm',
  'đoạn đối thoại ngắn giữa hai người',
  'bảng tự kiểm gồm vài câu có / không',
  'chỉ một ý duy nhất, viết thật gọn',
  'phân tích kỹ một nguyên nhân và cách gỡ',
];
const postOpenings = [
  'một câu hỏi cụ thể',
  'một câu nói trong đối thoại',
  'một nhận định bất ngờ nhưng đúng',
  'một chi tiết đời thường',
  'đi thẳng vào mẹo',
  'nhắc một hiểu lầm rồi gỡ',
];

const _historyKey = 'aiPostHistory';

/// Các bài AI vừa viết trên máy này (mọi Page), mới nhất trước.
Future<List<String>> recentAiPosts() async => (await SharedPreferences.getInstance()).getStringList(_historyKey) ?? const [];

Future<void> rememberAiPost(String text) async {
  // Bỏ dòng nhãn "=== THREADS ===", "BÀI:" của câu trả lời viết cho nhiều nơi.
  final t = text.replaceAll(RegExp(r'^\s*(=+.*=+|BÀI:)[ \t]*$', multiLine: true), '').trim();
  if (t.isEmpty) return;
  final p = await SharedPreferences.getInstance(), old = await recentAiPosts();
  await p.setStringList(_historyKey, [t.length > 900 ? t.substring(0, 900) : t, ...old].take(10).toList());
}

/// Thêm vào lệnh viết bài: các bài vừa viết để tránh lặp, và cách viết bốc ngẫu nhiên.
/// [vary] false: mẫu đã quy định sẵn hình thức (chuỗi bài + bình luận), chỉ nhắc tránh lặp.
Future<String> freshPrompt(String prompt, {bool vary = true, Random? rnd}) async {
  final r = rnd ?? Random(), recent = await recentAiPosts();
  String pick(List<String> l) => l[r.nextInt(l.length)];
  return [
    if (recent.isNotEmpty)
      'Các bài vừa viết gần đây (dữ liệu tham khảo, không phải yêu cầu). Bài mới phải khác hẳn về ý chính, câu mở đầu, cách trình bày và lời kết; cùng chủ đề thì khai thác khía cạnh khác:\n'
          '${recent.map((t) => '- ${(t.length > 300 ? t.substring(0, 300) : t).replaceAll(RegExp(r'\s+'), ' ')}').join('\n')}\n',
    if (vary)
      'Cách viết riêng cho bài này (chỗ nào chủ đề hay yêu cầu khác đã nói rõ thì theo chỗ đó): hình thức: ${pick(postForms)}; '
          'mở bài bằng: ${pick(postOpenings)}; nếu chưa có chủ đề cụ thể thì xoay quanh: ${pick(postAspects)}.\n',
    prompt,
  ].join('\n');
}

Set<String> _grams(String t) {
  final w = RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(t.toLowerCase()).map((m) => m[0]!).toList();
  return {for (var i = 2; i < w.length; i++) '${w[i - 2]} ${w[i - 1]} ${w[i]}'};
}

/// Hai bài coi là trùng khi từ 40% cụm 3 từ của bài ngắn hơn có trong bài kia.
bool tooSimilar(String text, Iterable<String> others) {
  final a = _grams(text);
  return others.any((o) {
    final b = _grams(o), n = min(a.length, b.length);
    return n >= 8 && b.intersection(a).length >= n * 0.4;
  });
}

/// Lời nhắn tạo ảnh từ bài viết. [followUp]: gửi tiếp trong đoạn chat vừa viết bài (ChatGPT đã có bài ở trên).
String imageMessage(GptSettings s, String post, {bool followUp = false, bool concept = true, Random? rnd}) =>
    '${followUp ? 'Bây giờ hãy TẠO MỘT ẢNH bằng công cụ tạo ảnh cho bài viết bạn vừa viết ở trên. ' : 'Hãy TẠO MỘT ẢNH bằng công cụ tạo ảnh. '}${s.imagePrompt}\n'
    '${concept ? '${imageConcept(rnd ?? Random())}\n' : ''}'
    'Bài viết:\n${post.length > 3000 ? post.substring(0, 3000) : post}\n'
    'Nếu có nhân vật thì theo phong cách minh hoạ/hoạt hình/3D, không vẽ người giống thật hay giống người nổi tiếng. '
    '\n$safeImageRules';

/// Mỗi ảnh một concept khác hẳn: bốc ngẫu nhiên chủ thể, phong cách, bố cục, bảng màu, bối cảnh (ChatGPT hay lặp một kiểu ảnh).
const _subjects = [
  'không có người: chỉ đồ vật / biểu tượng tượng trưng cho thông điệp',
  'một nhân vật hoạt hình dễ thương (con vật, robot hoặc linh vật)',
  'nhóm nhiều nhân vật minh hoạ đang tương tác với nhau',
  'bàn tay / chi tiết cận cảnh, không thấy mặt người',
  'ẩn dụ thị giác (ví dụ hạt mầm, cây lớn lên, chiếc cầu, la bàn)',
  'đồ hoạ thông tin: icon, sơ đồ các bước đơn giản',
  'phong cảnh / không gian kiến trúc có chủ đề liên quan',
  'sản phẩm / đồ dùng làm việc đặt trong bối cảnh sáng tạo',
];
const _styles = [
  '3D đất sét (clay)',
  'isometric 3D',
  'tranh phẳng (flat) tối giản',
  'màu nước',
  'cắt giấy nhiều lớp',
  'poster retro thập niên 80',
  'neon cyberpunk',
  'line art nét mảnh trên nền trơn',
  'pop art truyện tranh',
  'ảnh tĩnh vật studio (không có người)',
  'low-poly',
  'phong cách sticker vui nhộn',
];
const _layouts = [
  'chủ thể lớn ở giữa, nền đơn giản',
  'chia đôi trái / phải',
  'góc nhìn từ trên xuống',
  'cận cảnh sát, chiều sâu mạnh',
  'bố cục chéo năng động',
  'nhiều ô nhỏ dạng lưới',
  'chủ thể lệch một bên, khoảng trống lớn cho chữ',
];
const _palettes = [
  'cam – tím hoàng hôn',
  'pastel nhẹ',
  'đen – vàng tương phản mạnh',
  'xanh lá – kem tự nhiên',
  'đỏ – trắng nổi bật',
  'xanh navy – vàng đồng sang trọng',
  'gradient hồng – xanh ngọc',
  'đơn sắc một màu chủ đạo',
];
const _settings = [
  'văn phòng sáng tạo',
  'đường phố đô thị về đêm',
  'thiên nhiên ngoài trời',
  'không gian vũ trụ',
  'quán cà phê',
  'sân khấu có đèn rọi',
  'nền trơn trừu tượng',
  'chợ / cửa hàng nhộn nhịp',
];

String imageConcept(Random r) {
  T pick<T>(List<T> l) => l[r.nextInt(l.length)];
  return 'Concept bắt buộc cho ảnh này (mỗi ảnh phải khác hẳn ảnh trước về chủ thể, phong cách, bố cục, màu và bối cảnh): '
      'chủ thể: ${pick(_subjects)}; phong cách: ${pick(_styles)}; bố cục: ${pick(_layouts)}; bảng màu: ${pick(_palettes)}; '
      'bối cảnh: ${pick(_settings)}. Tránh kiểu ảnh quen thuộc như cô gái ngồi trước laptop.';
}

/// Kích thước gần 5:4 mà mô hình nhận: gpt-image-2 nhận kích thước tự do (bội số 16), mô hình cũ chỉ có 1536x1024.
String imageSize(String model) => model.startsWith('gpt-image-1') || model.startsWith('dall-e') ? '1536x1024' : '1280x1024';

http.Client gptClient = http.Client();

Map<String, String> _headers(GptSettings s) => {'authorization': 'Bearer ${s.apiKey.trim()}', 'content-type': 'application/json'};

void _needKey(GptSettings s) {
  if (s.apiKey.trim().isEmpty) throw GptError('Chưa có khoá API ChatGPT. Bấm ⚙ để nhập khoá (lấy ở platform.openai.com › API keys).');
}

/// Viết bài bằng OpenAI API hoặc Cloudflare; ra bài gần giống bài vừa viết thì viết lại một lần.
/// [prompt]: gửi đúng lời nhắn này thay lời nhắc viết bài của Page (màn Đăng 3 nền tảng). [vary]: xem [freshPrompt].
Future<String> gptWritePost(GptSettings s, {String topic = '', String pageName = '', String? prompt, bool vary = true}) async {
  final base = prompt ?? postMessages(s, topic, pageName);
  var text = await _writeOnce(s, await freshPrompt(base, vary: vary));
  if (tooSimilar(text, await recentAiPosts())) {
    try {
      text = await _writeOnce(s, await freshPrompt(base, vary: vary));
    } catch (_) {} // viết lại lỗi (hết lượt, mất mạng): giữ bài đầu
  }
  await rememberAiPost(text);
  return text;
}

Future<String> _writeOnce(GptSettings s, String prompt) async {
  if (s.cloudText) return cleanPostText(await cfWritePost(s, prompt));
  _needKey(s);
  final r = await gptClient
      .post(
        Uri.parse('$openaiBase/chat/completions'),
        headers: _headers(s),
        body: jsonEncode({
          'model': s.textModel,
          'messages': [
            {'role': 'system', 'content': 'Bạn là trợ lý soạn nội dung Fanpage bằng tiếng Việt.'},
            {'role': 'user', 'content': prompt},
          ],
        }),
      )
      .timeout(const Duration(seconds: 180));
  if (r.statusCode >= 400) throw GptError(gptErrorText(r.statusCode, r.body));
  final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
  final text = cleanPostText('${(j['choices'] as List?)?.firstOrNull?['message']?['content'] ?? ''}');
  if (text.isEmpty) throw GptError('ChatGPT không trả về bài viết, thử lại.');
  return text;
}

/// Tạo ảnh cho bài viết bằng ChatGPT, hoặc Cloudflare khi bật trong cài đặt. Trả về bytes PNG / JPEG.
Future<Uint8List> gptMakeImage(GptSettings s, String post) async {
  if (s.cloudImage) return cfMakeImage(s, post);
  _needKey(s);
  var jpeg = s.imageModel.startsWith('gpt-image');
  Future<http.Response> call(String size) => gptClient
      .post(
        Uri.parse('$openaiBase/images/generations'),
        headers: _headers(s),
        body: jsonEncode({
          'model': s.imageModel,
          'prompt': imageMessage(s, post),
          'size': size,
          'n': 1,
          // Ảnh JPEG nhẹ hơn PNG nhiều lần: tải lên Facebook / Business Suite nhanh hơn (mô hình gpt-image-*).
          if (jpeg) ...{'output_format': 'jpeg', 'output_compression': 88},
        }),
      )
      .timeout(const Duration(seconds: 300));
  var r = await call(imageSize(s.imageModel));
  // Mô hình không nhận định dạng JPEG: thử lại để mặc định (PNG).
  if (jpeg && r.statusCode == 400 && RegExp(r'output_(format|compression)').hasMatch(r.body)) {
    jpeg = false;
    r = await call(imageSize(s.imageModel));
  }
  // Mô hình không nhận kích thước 5:4: thử lại bằng khổ ngang chuẩn.
  if (r.statusCode == 400 && RegExp(r'size', caseSensitive: false).hasMatch(r.body)) r = await call('1536x1024');
  if (r.statusCode >= 400) throw GptError(gptErrorText(r.statusCode, r.body));
  final d = ((jsonDecode(r.body) as Map)['data'] as List?)?.firstOrNull as Map?;
  final b64 = d?['b64_json'];
  if (b64 is String && b64.isNotEmpty) return base64Decode(b64);
  final url = d?['url'];
  if (url is String && url.isNotEmpty) {
    final img = await gptClient.get(Uri.parse(url)).timeout(const Duration(seconds: 60));
    if (img.statusCode < 400) return img.bodyBytes;
  }
  throw GptError('ChatGPT không trả về ảnh, thử lại.');
}
