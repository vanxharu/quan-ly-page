// Phần dùng chung cho màn Đăng bài (post.dart) khi đăng thêm Threads / Instagram và tự bình luận nối tiếp (chuỗi 1/2, 2/2…):
// mẫu prompt, tách câu trả lời BÀI / BÌNH LUẬN n, kiểm tra giới hạn từng nơi, tải ảnh cho máy chủ. Giống js/social.js của bản PC.
import 'dart:typed_data';

import 'api.dart';
import 'gpt.dart';
import 'pageapi.dart';
import 'post.dart';

const socialNets = {'facebook': 'Facebook', 'threads': 'Threads', 'instagram': 'Instagram'};
const socialTextLimit = {'facebook': 63206, 'threads': 500, 'instagram': 2200};
const _commentLimit = {'facebook': 8000, 'threads': 500, 'instagram': 2200};
const maxSocialComments = 5;
const _voice = 'Bạn là người viết nội dung mạng xã hội tiếng Việt, giọng gần gũi, tự nhiên như người thật chia sẻ, không sáo rỗng, tối đa 2 emoji và 2 hashtag.\n';

class SocialPrompt {
  final String id, name, text;
  const SocialPrompt(this.id, this.name, this.text);
  Map<String, String> toJson() => {'id': id, 'name': name, 'text': text};
}

/// Kịch bản riêng từng nơi: thêm vào mọi mẫu, giống js/social.js.
const socialStyle = {
  'facebook':
      'bài 4 đến 8 dòng, câu đầu gây tò mò, kể một tình huống thật hoặc nêu lợi ích cụ thể, cuối bài mời bình luận hoặc nhắn tin. Không đặt link trong bài: mọi link nằm trong bình luận, bắt đầu từ bình luận 1, kèm một câu giới thiệu (nếu không có bình luận nào thì đặt link ở cuối bài).',
  'threads':
      'câu ngắn, giọng trò chuyện như nhắn cho bạn bè, bài và từng bình luận dưới 450 ký tự, tối đa 1 hashtag. Link đặt ngay trong bài trên một dòng riêng; các bình luận là phần viết tiếp của bài, mỗi phần một ý hoặc một link.',
  'instagram':
      'câu đầu thật ngắn, bắt mắt, gợi tới hình ảnh của bài; các dòng sau ngắn, cách dòng cho dễ đọc; cuối bài 3 đến 5 hashtag. Không ghi địa chỉ link ở bài hay bình luận (Instagram không bấm được link), có link thì nói "link ở trang cá nhân". Bình luận là câu hỏi hoặc lời mời tương tác, không lặp lại bài.',
};

const defaultSocialPrompts = [
  SocialPrompt(
    'tang',
    'Tặng tài liệu / link (chuỗi kiểu Threads)',
    '${_voice}Viết một chuỗi bài cho {nền tảng} về: {chủ đề}, đúng kiểu chuỗi Threads: bài chính rồi chính tác giả trả lời nối tiếp.\nBài chính: 1 câu ngắn mời nhận (dưới 120 ký tự), xuống dòng ghi link thứ nhất trên một dòng riêng, rồi 1 câu ngắn kêu gọi (lưu lại, ưu đãi nếu chủ đề có nói). Tổng dưới 300 ký tự.\nViết {số bình luận} bình luận nối tiếp, mỗi bình luận: 1 dòng tiêu đề ngắn giới thiệu, xuống dòng ghi một link trên dòng riêng. Có nhiều link thì mỗi bình luận dùng link tiếp theo; hết link thì nhắc lại link thứ nhất kèm lời mời ngắn khác.\nLink: {link}\nKhông viết đoạn dài, không chèn mẹo hay giải thích, không đặt link giữa câu.\nVí dụ cách trình bày (chỉ là ví dụ, thay bằng link thật ở trên; không có link thì bỏ dòng link):\nTặng mọi người bộ đề mini test N5 nha\nhttps://link-1\nAi cần thì lưu lại dùng dần nhé ^^\n---\nWeb luyện dịch tiếng Nhật miễn phí\nhttps://link-2',
  ),
  SocialPrompt(
    'ban',
    'Bán hàng / giới thiệu sản phẩm',
    '${_voice}Viết bài bán hàng cho {nền tảng} về: {chủ đề}.\nBài chính dưới 450 ký tự: nêu vấn đề khách hay gặp, sản phẩm giải quyết thế nào, một lợi ích nổi bật, mời nhắn tin. Không tự bịa giá hay khuyến mãi.\nViết {số bình luận} bình luận tác giả tự đăng dưới bài: bình luận 1 có link xem / mua {link} và một câu chốt ngắn; các bình luận sau trả lời câu khách hay hỏi (giao hàng, đổi trả, cách dùng).',
  ),
  SocialPrompt(
    'hoi',
    'Hỏi đáp tăng tương tác',
    '${_voice}Viết bài cho {nền tảng} về: {chủ đề}, dạng câu hỏi mở để mọi người bình luận trả lời, dưới 300 ký tự.\nViết {số bình luận} bình luận tác giả tự đăng dưới bài: chia sẻ câu trả lời của chính mình hoặc gợi ý thêm, kèm link {link} nếu có.',
  ),
];

/// Nhiều link (cách nhau dấu cách): đánh số để AI đặt link 1 vào bài, link 2, 3… vào từng bình luận.
String _linkList(String l) {
  final a = l.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
  if (a.isEmpty) return '(không có link, bỏ qua phần link)';
  return a.length == 1 ? a.first : [for (var i = 0; i < a.length; i++) 'link ${i + 1}: ${a[i]}'].join('; ');
}

/// Điền mẫu prompt, luôn thêm khung trả lời BÀI / BÌNH LUẬN n để tự tách được (sửa mẫu không làm hỏng việc tách).
String fillSocialPrompt(String tpl, {String topic = '', String link = '', List<String> nets = const [], int parts = 0}) {
  final names = nets.isEmpty ? 'mạng xã hội' : nets.map((n) => socialNets[n] ?? n).join(', ');
  final body = tpl
      .replaceAll('{chủ đề}', topic.trim().isEmpty ? '(tự chọn chủ đề phù hợp)' : topic.trim())
      .replaceAll('{link}', _linkList(link))
      .replaceAll('{nền tảng}', names)
      .replaceAll('{số bình luận}', '$parts');
  final cm = [for (var i = 1; i <= parts; i++) 'BÌNH LUẬN $i:\n<nội dung bình luận $i>\n'].join();
  final style = nets.isEmpty
      ? ''
      : '\n\nPhong cách riêng từng nơi (chỗ nào khác yêu cầu ở trên thì làm theo phần này):\n${nets.map((n) => '- ${socialNets[n]}: ${socialStyle[n]}').join('\n')}'
            '${nets.length > 1 ? '\nViết riêng cho từng nơi, không chép lại câu chữ của nhau.' : ''}';
  final frame = 'BÀI:\n<nội dung bài>\n$cm';
  final rules = body.contains(safePostRules) ? '' : '\n\n$safePostRules'; // postMessages đã kèm sẵn
  return '$body$style$rules\n\nTrả lời đúng mẫu dưới đây, không thêm lời dẫn hay giải thích:\n'
      '${nets.length > 1 ? nets.map((n) => '=== ${socialNets[n]!.toUpperCase()} ===\n$frame').join('\n') : frame}';
}

final _label = RegExp(r'^\s*[#*_>\s]*(BÀI(?:\s*(?:ĐĂNG|CHÍNH))?|BÌNH\s*LUẬN(?:\s*\d+)?)\s*[*_]*\s*[:：]\s*[*_]*\s?(.*)$', caseSensitive: false, unicode: true);

/// Tách câu trả lời của AI thành bài + các bình luận (chịu được **BÀI:**, ### Bình luận 2: …). Không có nhãn thì cả đoạn là bài.
({String post, List<String> comments}) parseSocialAnswer(String raw) {
  var post = '';
  final comments = <String>[], buf = <String>[];
  String? cur;
  void flush() {
    if (cur == null) return;
    final t = buf.join('\n').trim();
    if (cur == 'post') {
      post = t;
    } else if (t.isNotEmpty) {
      comments.add(t);
    }
    buf.clear();
  }

  for (final line in raw.replaceAll('\r', '').split('\n')) {
    final m = _label.firstMatch(line);
    if (m != null) {
      flush();
      cur = m[1]!.toUpperCase().startsWith('BÀI') ? 'post' : 'cm';
      if ((m[2] ?? '').isNotEmpty) buf.add(m[2]!);
    } else if (cur != null) {
      buf.add(line);
    }
  }
  flush();
  if (post.isEmpty && comments.isEmpty) post = raw.trim();
  return (post: post, comments: comments);
}

typedef SocialText = ({String post, List<String> comments});
final _netLabel = RegExp(r'^[\s=*_>-]*(?:#+\s+)?[\s=*_]*(FACEBOOK|THREADS|INSTAGRAM)[\s=*_:：-]*$', caseSensitive: false);

/// Câu trả lời viết riêng từng nơi (=== THREADS === …) → bài của từng nơi trong [nets]. Nhiều nơi mà không có nhãn nơi nào → rỗng.
Map<String, SocialText> parseSocialNets(String raw, List<String> nets) {
  final buf = <String, List<String>>{};
  var cur = '';
  for (final line in raw.replaceAll('\r', '').split('\n')) {
    final m = _netLabel.firstMatch(line);
    if (m != null) {
      buf[cur = m[1]!.toLowerCase()] = [];
    } else if (cur.isNotEmpty) {
      buf[cur]!.add(line);
    }
  }
  if (cur.isEmpty && nets.length == 1) buf[nets.first] = [raw];
  // Link trên Instagram không bấm được: AI lỡ ghi thì đổi thành lời dẫn về trang cá nhân.
  String bio(String t) => t.replaceAll(RegExp(r'(?:link\s*:?\s*)?https?://\S+', caseSensitive: false), 'link ở trang cá nhân');
  final out = <String, SocialText>{};
  for (final n in nets) {
    if (buf[n] == null) continue;
    final r = parseSocialAnswer(buf[n]!.join('\n'));
    out[n] = n == 'instagram' ? (post: bio(r.post), comments: [for (final c in r.comments) bio(c)]) : r;
  }
  return out;
}

/// Ô ý tưởng: tách link (nếu có) khỏi chủ đề.
({String topic, String link}) splitIdea(String raw) {
  final links = [for (final m in RegExp(r'https?://\S+').allMatches(raw)) m[0]!];
  final topic = links.fold(raw, (t, l) => t.replaceFirst(l, ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();
  return (topic: topic, link: links.join(' '));
}

final _saleWords = RegExp(r'(?<![\p{L}\d])(bán|giá|mua|order|ship|sale|khuyến mãi|giảm giá|sản phẩm|shop|inbox|đặt hàng)(?![\p{L}\d])', caseSensitive: false, unicode: true);
final _askStart = RegExp(r'^(hỏi|mọi người|có ai|ai đã)(?![\p{L}\d])', caseSensitive: false, unicode: true);

/// Tự chọn kiểu bài theo ý tưởng: bán hàng → mẫu bán, câu hỏi → hỏi đáp, có link → tặng tài liệu / link; còn lại giữ mẫu mặc định.
String pickTemplate(String raw, List<String> ids, String fallback) {
  final i = splitIdea(raw);
  String has(String id) => ids.contains(id) ? id : fallback;
  if (_saleWords.hasMatch(i.topic)) return has('ban');
  if (RegExp(r'\?\s*$').hasMatch(i.topic) || _askStart.hasMatch(i.topic)) return has('hoi');
  if (i.link.isNotEmpty) return has('tang');
  return fallback;
}

bool isJpeg(List<int> b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

/// Kiểm tra trước khi đăng, báo rõ theo từng nền tảng (máy chủ kiểm lại lần nữa). '' = được.
String checkSocialPost({
  required Set<String> nets,
  required String text,
  required List<String> comments,
  required List<Uint8List> images,
  required int fbPages,
  DateTime? at,
  bool story = false,
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  if (nets.isEmpty) return 'Chọn ít nhất một nơi đăng.';
  if (at != null && at.isBefore(n.subtract(const Duration(minutes: 1)))) return 'Giờ đăng đã qua.';
  if (comments.length > maxSocialComments) return 'Tối đa $maxSocialComments bình luận nối tiếp.';
  for (final p in socialNets.keys.where(nets.contains)) {
    if (text.length > socialTextLimit[p]!) return '${socialNets[p]} cho tối đa ${socialTextLimit[p]} ký tự (bài đang có ${text.length}). Rút ngắn bài hoặc bỏ chọn ${socialNets[p]}.';
    final i = comments.indexWhere((c) => c.length > _commentLimit[p]!);
    if (i >= 0) return '${socialNets[p]}: bình luận ${i + 1} dài ${comments[i].length} ký tự, tối đa ${_commentLimit[p]}.';
  }
  if (nets.contains('facebook')) {
    if (fbPages == 0) return 'Facebook: chọn ít nhất một Page.';
    if (text.isEmpty && images.isEmpty) return 'Facebook cần chữ hoặc ảnh.';
    if (at != null && at.isBefore(n.add(const Duration(minutes: 10)))) return 'Facebook: giờ hẹn phải sau hiện tại ít nhất 10 phút.';
  }
  if (nets.contains('threads') && text.isEmpty && images.isEmpty) return 'Bài Threads cần chữ hoặc ảnh.';
  if (nets.contains('instagram')) {
    if (images.isEmpty) return 'Instagram bắt buộc có ảnh. Thêm ảnh hoặc bỏ chọn Instagram.';
    if (story && images.length != 1) return 'Story Instagram chỉ đăng 1 ảnh.';
    if (images.any((b) => !isJpeg(b))) return 'Instagram chỉ nhận ảnh JPG. Chọn ảnh chụp (JPG) thay cho ảnh chụp màn hình (PNG), hoặc bỏ chọn Instagram.';
  }
  if (images.length > maxPostImages) return 'Tối đa $maxPostImages ảnh mỗi bài.';
  return '';
}

/// Ảnh cho Threads / Instagram: Meta tải từ link công khai, nên tải lên kho "social" của máy chủ trước (link ký một lần).
Future<Map<String, String>> uploadSocialImage(String token, PostImage img) async {
  final png = isPng(img.bytes);
  final r = await server('social_upload', {'userToken': token, 'ext': png ? 'png' : 'jpg'});
  final base = fbAdmin.substring(0, fbAdmin.indexOf('/functions/'));
  final put = await client
      .put(
        Uri.parse('$base/storage/v1/object/upload/sign/social/${r['path']}').replace(queryParameters: {'token': '${r['token']}'}),
        headers: {'content-type': png ? 'image/png' : 'image/jpeg', 'apikey': supabaseKey},
        body: img.bytes,
      )
      .timeout(const Duration(seconds: 90));
  if (put.statusCode >= 400) throw ApiError('Tải ảnh lên chưa được (${put.statusCode}).');
  return {'url': '${r['url']}', 'type': 'image'};
}
