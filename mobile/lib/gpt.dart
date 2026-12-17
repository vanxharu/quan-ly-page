// Tạo bài và ảnh bằng ChatGPT: mặc định dùng tài khoản ChatGPT đăng nhập trong app (gptweb.dart);
// tuỳ chọn dùng OpenAI API bằng khoá API của người dùng (lưu trong bộ nhớ an toàn của máy).
// Prompt mặc định giống Studio AI bản PC (extension/chatgpt-connector/protocol.js).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const openaiBase = 'https://api.openai.com/v1';

const defaultPostPrompt =
    'Viết một bài đăng tiếng Việt cho Fanpage. Tự chọn góc nhìn, giọng văn, cấu trúc và độ dài để bài cuốn hút, tự nhiên, '
    'có giá trị thực tế và mang góc nhìn riêng, kèm hashtag phù hợp. Rà soát chính tả và tuân thủ chính sách Facebook; '
    'không bịa số liệu hay cam kết kết quả.';

const defaultImagePrompt =
    'Tự sáng tạo một ảnh ngang tỉ lệ 5:4 cho bài viết. Chủ động chọn ý tưởng thị giác, phong cách, bố cục và màu sắc phù hợp nhất '
    'với thông điệp bài; có số điện thoại 0899779488. Ưu tiên chất lượng cao nhất, chữ tiếng Việt rõ và đúng chính tả; '
    'tổng chữ và số dưới 25% diện tích ảnh, tuân thủ chính sách Facebook.';

/// Cài đặt ChatGPT: nguồn (tài khoản ChatGPT / khoá API), khoá API (bộ nhớ an toàn), mô hình và prompt (SharedPreferences).
class GptSettings {
  String apiKey, textModel, imageModel, postPrompt, imagePrompt;
  bool useApi; // false: tài khoản ChatGPT đăng nhập trong app (mặc định)
  GptSettings({
    this.useApi = false,
    this.apiKey = '',
    this.textModel = 'gpt-5-mini',
    this.imageModel = 'gpt-image-2',
    this.postPrompt = defaultPostPrompt,
    this.imagePrompt = defaultImagePrompt,
  });

  static const _secure = FlutterSecureStorage();

  static Future<GptSettings> load() async {
    final p = await SharedPreferences.getInstance();
    String s(String k, String d) => (p.getString(k) ?? '').trim().isEmpty ? d : p.getString(k)!.trim();
    return GptSettings(
      useApi: p.getBool('gptUseApi') ?? false,
      apiKey: (await _secure.read(key: 'openaiKey')) ?? '',
      textModel: s('gptTextModel', 'gpt-5-mini'),
      imageModel: s('gptImageModel', 'gpt-image-2'),
      postPrompt: s('gptPostPrompt', defaultPostPrompt),
      imagePrompt: s('gptImagePrompt', defaultImagePrompt),
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    final key = apiKey.trim();
    key.isEmpty ? await _secure.delete(key: 'openaiKey') : await _secure.write(key: 'openaiKey', value: key);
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
    'Chỉ trả về đúng nội dung bài đăng (kèm hashtag), không lời dẫn, không giải thích, không dùng Markdown như **, #tiêu đề hay khối mã.';

/// Lời nhắn tạo ảnh từ bài viết. [followUp]: gửi tiếp trong đoạn chat vừa viết bài (ChatGPT đã có bài ở trên).
String imageMessage(GptSettings s, String post, {bool followUp = false}) =>
    '${followUp ? 'Bây giờ hãy TẠO MỘT ẢNH bằng công cụ tạo ảnh cho bài viết bạn vừa viết ở trên. ' : ''}${s.imagePrompt}\n'
    'Bài viết:\n${post.length > 3000 ? post.substring(0, 3000) : post}\n'
    'Nếu có nhân vật thì theo phong cách minh hoạ/hoạt hình/3D, không vẽ người giống thật hay giống người nổi tiếng. '
    'Không bịa logo, chứng nhận, số liệu hay nội dung gây hiểu lầm.';

/// Kích thước gần 5:4 mà mô hình nhận: gpt-image-2 nhận kích thước tự do (bội số 16), mô hình cũ chỉ có 1536x1024.
String imageSize(String model) => model.startsWith('gpt-image-1') || model.startsWith('dall-e') ? '1536x1024' : '1280x1024';

http.Client gptClient = http.Client();

Map<String, String> _headers(GptSettings s) => {'authorization': 'Bearer ${s.apiKey.trim()}', 'content-type': 'application/json'};

void _needKey(GptSettings s) {
  if (s.apiKey.trim().isEmpty) throw GptError('Chưa có khoá API ChatGPT. Bấm ⚙ để nhập khoá (lấy ở platform.openai.com › API keys).');
}

/// Viết bài bằng ChatGPT.
Future<String> gptWritePost(GptSettings s, {String topic = '', String pageName = ''}) async {
  _needKey(s);
  final r = await gptClient
      .post(
        Uri.parse('$openaiBase/chat/completions'),
        headers: _headers(s),
        body: jsonEncode({
          'model': s.textModel,
          'messages': [
            {'role': 'system', 'content': 'Bạn là trợ lý soạn nội dung Fanpage bằng tiếng Việt.'},
            {'role': 'user', 'content': postMessages(s, topic, pageName)},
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

/// Tạo ảnh cho bài viết bằng ChatGPT. Trả về bytes PNG.
Future<Uint8List> gptMakeImage(GptSettings s, String post) async {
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
