// Thêm › Đăng 3 nền tảng: soạn một bài, đăng ngay hoặc hẹn giờ lên Page Facebook, Threads, Instagram một lượt, rồi tự bình luận
// dưới bài (Threads: trả lời nối tiếp thành chuỗi 1/2, 2/2…). Giống tab Đăng bài › Đăng 3 nền tảng của bản PC (js/social.js):
// cùng máy chủ (social_*, fb_comment_later), cùng mẫu prompt và khung trả lời BÀI / BÌNH LUẬN n.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'gpt.dart';
import 'gptweb.dart';
import 'main.dart';
import 'pageapi.dart';
import 'post.dart';
import 'posts.dart';
import 'theme.dart';

const socialNets = {'facebook': 'Facebook', 'threads': 'Threads', 'instagram': 'Instagram'};
const _textLimit = {'facebook': 63206, 'threads': 500, 'instagram': 2200};
const _commentLimit = {'facebook': 8000, 'threads': 500, 'instagram': 2200};
const maxSocialComments = 5;
const _voice = 'Bạn là người viết nội dung mạng xã hội tiếng Việt, giọng gần gũi, tự nhiên như người thật chia sẻ, không sáo rỗng, tối đa 2 emoji và 2 hashtag.\n';

class SocialPrompt {
  final String id, name, text;
  const SocialPrompt(this.id, this.name, this.text);
  Map<String, String> toJson() => {'id': id, 'name': name, 'text': text};
}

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
  return '$body\n\nTrả lời đúng mẫu dưới đây, không thêm lời dẫn hay giải thích:\nBÀI:\n<nội dung bài>\n$cm';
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

// ── Bản nháp: bài (AI viết hoặc tự gõ), bình luận, ảnh, nơi đăng, Page, giờ… lưu trên máy tới khi đăng xong hoặc xoá. ──
const socialDraftKey = 'socialDraft';
Future<Directory> socialDraftDir() async => Directory('${(await getApplicationSupportDirectory()).path}/social-draft');

/// Nháp không có gì đáng giữ (chưa có bài, ý tưởng hay ảnh; ô bình luận mặc định không tính): xoá thay vì lưu.
bool socialDraftEmpty(Map d) => '${d['text'] ?? ''}'.trim().isEmpty && '${d['idea'] ?? ''}'.trim().isEmpty && d['images'] != true;

/// Ghi nháp (chữ vào SharedPreferences, ảnh vào thư mục riêng). [images] null = giữ ảnh đang có trên đĩa.
Future<void> writeSocialDraft(Map<String, Object?> d, List<Uint8List>? images) async {
  final p = await SharedPreferences.getInstance();
  final dir = await socialDraftDir();
  if (socialDraftEmpty(d)) {
    await p.remove(socialDraftKey);
    if (await dir.exists()) await dir.delete(recursive: true);
    return;
  }
  if (images != null) {
    await dir.create(recursive: true);
    await writeDraftImages(dir, images);
  }
  await p.setString(socialDraftKey, jsonEncode(d));
}

Future<Map<String, Object?>> readSocialDraft() async {
  try {
    final d = jsonDecode((await SharedPreferences.getInstance()).getString(socialDraftKey) ?? '{}');
    if (d is Map) return {for (final e in d.entries) '${e.key}': e.value};
  } catch (_) {}
  return {};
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
    if (text.length > _textLimit[p]!) return '${socialNets[p]} cho tối đa ${_textLimit[p]} ký tự (bài đang có ${text.length}). Rút ngắn bài hoặc bỏ chọn ${socialNets[p]}.';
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

class SocialScreen extends StatefulWidget {
  const SocialScreen({super.key});
  @override
  State<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends State<SocialScreen> with WidgetsBindingObserver {
  final text = TextEditingController(), idea = TextEditingController(), paste = TextEditingController();
  final pName = TextEditingController(), pText = TextEditingController();
  late List<TextEditingController> comments = [_cm()];
  Set<String> nets = {'facebook', 'threads'};
  Set<String> fbPages = {};
  bool autoComment = true, story = false, busy = false, aiBusy = false, loaded = false;
  String defaultPrompt = 'tang';
  List<PostImage> images = [];
  DateTime? at;
  List<SocialPrompt> prompts = defaultSocialPrompts;
  String promptId = 'tang';
  List<Map> accounts = [], posts = [];
  final log = <(bool, String)>[];
  GptSettings gpt = GptSettings();
  Map<String, String> fbDone = {}; // Page đã lên bài này (bấm lại chỉ gửi Page còn lỗi), khoá theo nội dung
  Timer? _draftTimer;
  bool _draftLoaded = false; // chưa đọc xong nháp thì không lưu: rời màn sớm sẽ ghi nháp rỗng đè mất bài
  List<PostImage>? _savedImages; // ảnh đã ghi nháp lần trước (chỉ gõ chữ thì khỏi ghi lại ảnh)
  // Lượt đăng / AI viết còn chạy sau khi rời màn: mở lại màn chờ xong mới đọc nháp (không hiện lại bài đang đăng, không ghi đè bài AI vừa viết).
  static Future<void>? _sending, _writing;

  String get token => session.token ?? '';
  SocialPrompt get prompt => prompts.firstWhere((p) => p.id == promptId, orElse: () => prompts.first);
  List<String> get commentTexts => autoComment ? comments.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList() : [];
  void toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (session.pages.isNotEmpty) fbPages = {session.pages.first.id};
    GptSettings.load().then((g) => gpt = g);
    loadSaved().then((_) => loadDraft()).then((_) => refresh());
  }

  // Mọi thay đổi trên màn (bài AI viết, ảnh, nơi đăng, Page, giờ…) đều đi qua setState: lưu nháp ngay sau đó.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    saveDraftSoon();
  }

  void saveDraftSoon() {
    if (!_draftLoaded) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 600), saveDraft);
  }

  Map<String, Object?> draftJson() => {
    'text': text.text,
    'idea': idea.text,
    'comments': [for (final c in comments) c.text],
    'autoComment': autoComment,
    'nets': nets.toList(),
    'fbPages': fbPages.toList(),
    'at': at?.millisecondsSinceEpoch,
    'story': story,
    'prompt': promptId,
    'images': images.isNotEmpty,
  };

  Future<void> saveDraft() async {
    if (!_draftLoaded) return;
    final d = draftJson(), cur = images; // chụp trước khi chờ: dispose() cũng gọi hàm này
    final changed = !identical(cur, _savedImages);
    _savedImages = cur;
    await writeSocialDraft(d, changed ? [for (final i in cur) i.bytes] : null);
  }

  Future<void> loadDraft() async {
    for (final run in [_sending, _writing]) {
      if (run == null) continue;
      if (mounted) setState(() => busy = true);
      await run.catchError((_) {});
      if (!mounted) return;
      setState(() => busy = false);
    }
    try {
      final d = await readSocialDraft();
      if (socialDraftEmpty(d)) return;
      final imgs = d['images'] == true ? await readDraftImages(await socialDraftDir()) : <Uint8List>[];
      if (!mounted) return;
      text.text = '${d['text'] ?? ''}';
      idea.text = '${d['idea'] ?? ''}';
      if (d['comments'] is List) setComments([for (final c in d['comments'] as List) '$c']);
      autoComment = d['autoComment'] != false;
      if (d['nets'] is List) nets = {for (final n in d['nets'] as List) '$n'};
      if (d['fbPages'] is List) fbPages = {for (final id in d['fbPages'] as List) '$id'}.where((id) => session.pageById(id) != null).toSet();
      at = d['at'] is int ? DateTime.fromMillisecondsSinceEpoch(d['at'] as int) : null;
      story = d['story'] == true;
      if (prompts.any((p) => p.id == d['prompt'])) promptId = '${d['prompt']}';
      syncPromptEditor();
      images = [for (final (i, b) in imgs.indexed) (bytes: b, name: 'anh-${i + 1}.${isPng(b) ? 'png' : 'jpg'}')];
      _savedImages = images; // vừa đọc từ đĩa, khỏi ghi lại
    } catch (_) {
    } finally {
      _draftLoaded = true;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    saveDraft();
    WidgetsBinding.instance.removeObserver(this);
    for (final c in [text, idea, paste, pName, pText, ...comments]) {
      c.dispose();
    }
    super.dispose();
  }

  // Quay lại app sau khi đăng nhập Threads / Instagram ở trình duyệt: tải lại tài khoản.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) refresh();
  }

  Future<void> loadSaved() async {
    final p = await SharedPreferences.getInstance();
    try {
      final l = (jsonDecode(p.getString('socialPrompts') ?? '[]') as List).whereType<Map>().map((m) => SocialPrompt('${m['id']}', '${m['name']}', '${m['text']}')).toList();
      if (l.isNotEmpty) prompts = l;
    } catch (_) {}
    try {
      final d = jsonDecode(p.getString('socialDefaults') ?? '{}') as Map;
      if (d['nets'] is List) nets = {...(d['nets'] as List).map((e) => '$e')};
      if (d['fbPages'] is List) fbPages = {...(d['fbPages'] as List).map((e) => '$e').where((id) => session.pageById(id) != null)};
      autoComment = d['autoComment'] != false;
      story = d['story'] == true;
      promptId = defaultPrompt = '${d['prompt'] ?? promptId}';
      final cm = (d['comments'] as List?)?.map((e) => '$e').toList() ?? const [];
      if (cm.isNotEmpty) setComments(cm);
    } catch (_) {}
    syncPromptEditor();
    if (mounted) setState(() {});
  }

  void setComments(List<String> l) {
    for (final c in comments) {
      c.dispose();
    }
    comments = [for (final t in (l.isEmpty ? [''] : l.take(maxSocialComments))) _cm(t)];
  }

  /// Ô bình luận: gõ vào là lưu nháp.
  TextEditingController _cm([String t = '']) => TextEditingController(text: t)..addListener(saveDraftSoon);

  void syncPromptEditor() {
    pName.text = prompt.name;
    pText.text = prompt.text;
  }

  Future<void> saveDefaults() async {
    final cm = comments.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList();
    await (await SharedPreferences.getInstance()).setString(
      'socialDefaults',
      jsonEncode({'nets': nets.toList(), 'fbPages': fbPages.toList(), 'autoComment': autoComment, 'story': story, 'prompt': promptId, 'comments': cm}),
    );
    toast('Đã lưu làm mặc định.');
  }

  Future<void> savePrompts() async => (await SharedPreferences.getInstance()).setString('socialPrompts', jsonEncode(prompts.map((p) => p.toJson()).toList()));

  Future<void> refresh() async {
    if (token.isEmpty) return;
    try {
      final r = await server('social_list', {'userToken': token});
      if (!mounted) return;
      setState(() {
        accounts = (r['accounts'] as List? ?? []).whereType<Map>().toList();
        posts = (r['posts'] as List? ?? []).whereType<Map>().toList();
        loaded = true;
        // Threads / Instagram chưa kết nối: bỏ chọn, khỏi bấm đăng rồi mới báo lỗi.
        nets.removeWhere((n) => n != 'facebook' && !connected(n));
      });
    } catch (e) {
      if (mounted) toast(friendlyError(e));
    }
  }

  bool connected(String p) => accounts.any((a) => a['provider'] == p);

  Future<void> connect(String p) async {
    try {
      final r = await server('social_start', {'userToken': token, 'provider': p});
      await launchUrl(Uri.parse('${r['url']}'), mode: LaunchMode.externalApplication);
      toast('Đăng nhập ${socialNets[p]} ở trình duyệt, xong quay lại app.');
    } catch (e) {
      toast(friendlyError(e));
    }
  }

  String filledPrompt() => fillSocialPrompt(prompt.text, topic: splitIdea(idea.text).topic, link: splitIdea(idea.text).link, nets: socialNets.keys.where(nets.contains).toList(), parts: autoComment ? comments.length : 0);

  void fill(({String post, List<String> comments}) r) {
    setState(() {
      text.text = r.post;
      if (r.comments.isNotEmpty) {
        setComments(r.comments);
        autoComment = true;
      }
    });
    toast('Đã điền bài${r.comments.isNotEmpty ? ' và ${r.comments.length.clamp(0, maxSocialComments)} bình luận' : ''}. Sửa lại nếu cần rồi bấm đăng.');
  }

  Future<void> write() async {
    if (_writing != null) return;
    final run = _write();
    _writing = run;
    try {
      await run;
    } finally {
      _writing = null;
    }
  }

  Future<void> _write() async {
    setState(() {
      aiBusy = true;
      if (splitIdea(idea.text).link.isNotEmpty) autoComment = true; // có link: đặt link vào bình luận
      final nLinks = splitIdea(idea.text).link.split(' ').where((x) => x.isNotEmpty).length; // mỗi link sau link đầu một bình luận
      while (comments.length < nLinks - 1 && comments.length < maxSocialComments) {
        comments.add(TextEditingController());
      }
    });
    try {
      String? answer;
      if (gpt.useApi) {
        answer = await gptWritePost(gpt, prompt: filledPrompt());
      } else {
        final r = await Navigator.push<GptWebResult>(context, MaterialPageRoute(builder: (_) => GptWebScreen(settings: gpt, postPrompt: filledPrompt())));
        answer = r?.text;
      }
      if (!mounted) {
        // Đã rời màn khi AI viết xong: cất bài + bình luận vào nháp, mở lại Đăng 3 nền tảng là thấy.
        if ((answer ?? '').trim().isEmpty) return;
        final r = parseSocialAnswer(answer!), d = await readSocialDraft();
        d['text'] = r.post;
        if (r.comments.isNotEmpty) {
          d['comments'] = r.comments.take(maxSocialComments).toList();
          d['autoComment'] = true;
        }
        await writeSocialDraft(d, null);
        return;
      }
      if ((answer ?? '').trim().isEmpty) return toast('ChatGPT chưa trả về gì.');
      fill(parseSocialAnswer(answer!));
    } catch (e) {
      if (mounted) toast(friendlyError(e));
    } finally {
      if (mounted) setState(() => aiBusy = false);
    }
  }

  Future<void> pickImages() async {
    final files = await ImagePicker().pickMultiImage();
    final add = <PostImage>[];
    for (final f in files) {
      add.add((bytes: await f.readAsBytes(), name: f.name));
    }
    if (mounted) setState(() => images = [...images, ...add].take(maxPostImages).toList());
  }

  Future<void> pickTime() async {
    final t = await pickPostTime(context, at, pageIds: fbPages);
    if (t != null && mounted) setState(() => at = t);
  }

  // Ảnh cho Threads / Instagram: Meta tải từ link công khai, nên tải lên kho "social" của máy chủ trước (link ký một lần).
  Future<Map<String, String>> upload(PostImage img) async {
    final r = await server('social_upload', {'userToken': token, 'ext': isPng(img.bytes) ? 'png' : 'jpg'});
    final base = fbAdmin.substring(0, fbAdmin.indexOf('/functions/'));
    final put = await client
        .put(
          Uri.parse('$base/storage/v1/object/upload/sign/social/${r['path']}').replace(queryParameters: {'token': '${r['token']}'}),
          headers: {'content-type': isPng(img.bytes) ? 'image/png' : 'image/jpeg', 'apikey': supabaseKey},
          body: img.bytes,
        )
        .timeout(const Duration(seconds: 90));
    if (put.statusCode >= 400) throw ApiError('Tải ảnh lên chưa được (${put.statusCode}).');
    return {'url': '${r['url']}', 'type': 'image'};
  }

  Future<void> send() async {
    if (_sending != null) return;
    final run = _send();
    _sending = run;
    try {
      await run;
    } finally {
      _sending = null;
    }
  }

  Future<void> _send() async {
    final body = text.text.trim(), cm = commentTexts;
    final bad = checkSocialPost(nets: nets, text: body, comments: cm, images: [for (final i in images) i.bytes], fbPages: fbPages.length, at: at, story: story);
    if (bad.isNotEmpty) return toast(bad);
    setState(() {
      busy = true;
      log.clear();
    });
    var fails = 0;
    void say(bool ok, String m) => setState(() => log.add((ok, m)));
    // Threads + Instagram: máy chủ đăng, rồi bình luận khi bài lên (kể cả bài hẹn giờ, tắt app vẫn chạy).
    final srv = ['threads', 'instagram'].where(nets.contains).toList();
    if (srv.isNotEmpty) {
      try {
        final media = [for (final i in images) await upload(i)];
        final r = await server('social_post', {
          'userToken': token,
          'providers': srv,
          'text': body,
          'media': media,
          'kind': story ? 'story' : 'feed',
          'at': at?.toUtc().toIso8601String() ?? '',
          'comments': cm,
        }, timeout: const Duration(seconds: 90));
        for (final p in (r['posts'] as List? ?? []).whereType<Map>()) {
          final name = socialNets[p['provider']] ?? '${p['provider']}';
          if (p['status'] == 'error') {
            fails++;
            say(false, '$name: ${p['error']}');
            continue;
          }
          nets.remove(p['provider']); // bấm lại chỉ gửi nơi còn lỗi
          final cs = '${p['comment_state'] ?? ''}';
          if (cs == 'error') fails++;
          final note = cs == 'done' ? ', đã bình luận' : cs == 'error' ? ', bình luận lỗi: ${p['comment_error']}' : cs == 'pending' ? ', bình luận sẽ lên ngay sau bài' : '';
          say(cs != 'error', '$name: ${at != null ? 'đã hẹn ${fmtWhen(at!)}' : p['status'] == 'published' ? 'đã đăng' : 'Meta đang xử lý, bài sẽ tự lên'}$note');
        }
      } catch (e) {
        fails++;
        say(false, 'Threads / Instagram: ${friendlyError(e)}');
      }
    }
    // Facebook: đăng lên từng Page; bình luận ngay (đăng ngay) hoặc máy chủ giữ tới giờ (hẹn giờ).
    if (nets.contains('facebook')) {
      final key = [body, '$at', ...images.map((i) => '${i.name}${i.bytes.length}')].join('|');
      for (final id in fbPages.toList()) {
        final page = session.pageById(id);
        if (page == null || fbDone[id] == key) continue;
        try {
          final postId = images.length > 1
              ? await guardDuplicate(page, body, at, () => publishMultiPhotoPost(page, body, images, at: at))
              : await publishPost(page, body, image: images.firstOrNull?.bytes, filename: images.firstOrNull?.name ?? 'bai-viet.jpg', button: false, at: at);
          fbDone[id] = key;
          var note = at != null ? 'đã hẹn ${fmtWhen(at!)}' : 'đã đăng';
          var ok = true;
          if (cm.isNotEmpty && postId.isEmpty) {
            note += ', Facebook không trả mã bài nên chưa bình luận';
            ok = false;
          } else if (cm.isNotEmpty && at != null) {
            try {
              await server('fb_comment_later', {'userToken': token, 'pageId': id, 'postId': postId, 'at': at!.toUtc().toIso8601String(), 'comments': cm});
              note += ', bình luận sẽ lên khi bài lên';
            } catch (e) {
              note += ', chưa giữ được bình luận: ${friendlyError(e)}';
              ok = false;
            }
          } else if (cm.isNotEmpty) {
            var n = 0;
            try {
              for (final m in cm) {
                await fbPost('/$postId/comments', page.token, {'message': m});
                n++;
              }
              note += ', đã bình luận $n phần';
            } catch (e) {
              note += ', bình luận ${n + 1} lỗi: ${friendlyError(e)}';
              ok = false;
            }
          }
          if (!ok) fails++;
          say(ok, 'Facebook · ${page.name}: $note');
        } catch (e) {
          fails++;
          say(false, 'Facebook · ${page.name}: ${postError(e)}');
        }
      }
      if (fbPages.every((id) => fbDone[id] == key)) nets.remove('facebook');
    }
    if (!mounted) {
      // Rời màn khi đang đăng: đăng xong hết thì bỏ nháp (không thì mở lại tưởng chưa đăng, bấm ra 2 bài).
      if (fails == 0 && '${(await readSocialDraft())['text'] ?? ''}'.trim() == body) await writeSocialDraft({}, null);
      return;
    }
    setState(() => busy = false);
    toast(fails > 0 ? 'Có chỗ chưa xong, xem các dòng bên dưới. Bấm lại chỉ gửi nơi còn lỗi.' : at != null ? 'Đã hẹn giờ hết.' : 'Đã đăng hết.');
    if (fails == 0) {
      text.clear();
      idea.clear();
      images = [];
      at = null;
      fbDone = {};
      await writeSocialDraft({}, null); // đăng xong: bỏ nháp ngay (tắt app liền sau đó cũng không hiện lại bài đã đăng)
      await loadSaved();
    }
    refresh();
  }

  Widget _section(String t) => SectionHeader(t);

  /// Tệp ghi nhớ Page đã chọn ngay khi đổi (khỏi phải bấm Lưu làm mặc định).
  Future<void> _rememberPages() async {
    final p = await SharedPreferences.getInstance();
    try {
      final d = jsonDecode(p.getString('socialDefaults') ?? '{}') as Map;
      await p.setString('socialDefaults', jsonEncode({...d, 'fbPages': fbPages.toList()}));
    } catch (_) {}
  }

  /// Chọn Page Facebook trong bảng trượt lên: danh sách ngắn gọn, Chọn tất cả / Bỏ hết, nhớ lựa chọn.
  Future<void> pickPages() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          void toggle(Set<String> v) {
            set(() {});
            setState(() => fbPages = v);
          }

          final all = session.pages;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * .75),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: Text('Page Facebook (${fbPages.length}/${all.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                    trailing: TextButton(
                      onPressed: () => toggle(fbPages.length == all.length ? {} : {for (final p in all) p.id}),
                      child: Text(fbPages.length == all.length ? 'Bỏ hết' : 'Chọn tất cả'),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final p in all)
                          CheckboxListTile(
                            dense: true,
                            value: fbPages.contains(p.id),
                            secondary: avatar(p.picture, p.name, r: 16),
                            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('ID ${p.id}', style: const TextStyle(fontSize: 11)),
                            onChanged: (v) => toggle(v == true ? {...fbPages, p.id} : ({...fbPages}..remove(p.id))),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Xong'))),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    await _rememberPages();
  }

  /// Bảng trượt lên dùng chung: tiêu đề + nội dung cuộn được, đẩy lên khi bàn phím mở.
  Future<void> sheet(String title, List<Widget> children) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * .85),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)), const SizedBox(height: 8), ...children],
          ),
        ),
      ),
    ),
  );

  /// Kiểu bài: chọn trong bảng trượt lên (mặc định app tự chọn theo ô ý tưởng).
  Future<void> pickType() => sheet('Kiểu bài', [
    for (final p in prompts)
      RadioListTile<String>(
        dense: true,
        value: p.id,
        groupValue: promptId,
        title: Text(p.name),
        onChanged: (v) {
          setState(() {
            promptId = v ?? promptId;
            syncPromptEditor();
          });
          Navigator.pop(context);
        },
      ),
  ]);

  List<Widget> _advanced() => [
      OutlinedButton(
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: filledPrompt()));
          toast('Đã chép prompt. Dán vào ChatGPT, rồi chép câu trả lời về ô bên dưới.');
        },
        child: const Text('Sao chép prompt'),
      ),
      TextField(controller: paste, minLines: 2, maxLines: 6, decoration: const InputDecoration(labelText: 'Dán câu trả lời của ChatGPT (BÀI: … BÌNH LUẬN 1: …)')),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () {
            if (paste.text.trim().isEmpty) return toast('Dán câu trả lời của AI vào ô trước.');
            fill(parseSocialAnswer(paste.text));
            paste.clear();
            Navigator.pop(context); // đóng bảng Tuỳ chỉnh để thấy bài vừa điền
          },
          child: const Text('Điền vào bài'),
        ),
      ),
      const Text('Chỗ trống tự điền: {chủ đề}, {link}, {nền tảng}, {số bình luận}. Khung trả lời BÀI / BÌNH LUẬN luôn được thêm ở cuối.', style: TextStyle(fontSize: 12)),
      TextField(controller: pName, decoration: const InputDecoration(labelText: 'Tên mẫu')),
      TextField(controller: pText, minLines: 4, maxLines: 10, decoration: const InputDecoration(labelText: 'Nội dung mẫu')),
      Wrap(
        spacing: 6,
        children: [
          TextButton(
            onPressed: () async {
              if (pName.text.trim().isEmpty || pText.text.trim().isEmpty) return toast('Nhập tên và nội dung mẫu.');
              setState(() => prompts = [for (final p in prompts) p.id == promptId ? SocialPrompt(p.id, pName.text.trim(), pText.text.trim()) : p]);
              await savePrompts();
              toast('Đã lưu mẫu prompt.');
            },
            child: const Text('Lưu mẫu'),
          ),
          TextButton(
            onPressed: () async {
              if (pName.text.trim().isEmpty || pText.text.trim().isEmpty) return toast('Nhập tên và nội dung mẫu.');
              final id = 'pr${DateTime.now().millisecondsSinceEpoch}';
              setState(() {
                prompts = [...prompts, SocialPrompt(id, pName.text.trim(), pText.text.trim())];
                promptId = id;
              });
              await savePrompts();
            },
            child: const Text('Thêm thành mẫu mới'),
          ),
          TextButton(
            onPressed: prompts.length < 2
                ? null
                : () async {
                    setState(() {
                      prompts = prompts.where((p) => p.id != promptId).toList();
                      promptId = prompts.first.id;
                      syncPromptEditor();
                    });
                    await savePrompts();
                  },
            child: const Text('Xoá mẫu'),
          ),
          TextButton(
            onPressed: () async {
              setState(() {
                prompts = defaultSocialPrompts;
                promptId = 'tang';
                syncPromptEditor();
              });
              await savePrompts();
            },
            child: const Text('Khôi phục mẫu gốc'),
          ),
        ],
      ),
    ];

  bool _off(String n) => loaded && n != 'facebook' && !connected(n);

  @override
  Widget build(BuildContext context) {
    final pages = session.pages;
    String short(String n) => n.length > 18 ? '${n.substring(0, 17)}…' : n;
    final fbLabel = fbPages.isEmpty ? 'Facebook: chọn Page' : fbPages.length == 1 ? 'FB: ${short(session.pageById(fbPages.first)?.name ?? '1 Page')}' : 'FB: ${fbPages.length} Page';
    final typeName = prompt.name.split(' (').first.split(' / ').first;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Đăng 3 nền tảng'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'ai') sheet('Tuỳ chỉnh AI', _advanced());
              if (v == 'save') saveDefaults();
              if (v == 'reset') loadSaved();
              if (v == 'reload') refresh();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'ai', child: Text('Tuỳ chỉnh AI, ChatGPT ngoài')),
              PopupMenuItem(value: 'save', child: Text('Lưu làm mặc định')),
              PopupMenuItem(value: 'reset', child: Text('Về mặc định')),
              PopupMenuItem(value: 'reload', child: Text('Tải lại')),
            ],
          ),
        ],
      ),
      // Thanh đăng luôn ở đáy màn: hẹn giờ + đăng, không phải cuộn tìm nút.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : (at == null ? pickTime : () => setState(() => at = null)),
                icon: Icon(at == null ? Icons.schedule : Icons.close, size: 18),
                label: Text(at == null ? 'Hẹn giờ' : fmtWhen(at!)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: busy ? null : send,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(busy ? 'Đang gửi…' : '${at == null ? 'Đăng ngay' : 'Hẹn giờ'}${nets.length > 1 ? ' · ${nets.length} nơi' : ''}'),
                ),
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          TextField(
            controller: idea,
            minLines: 1,
            maxLines: 3,
            onChanged: (v) => setState(() {
              promptId = pickTemplate(v, prompts.map((p) => p.id).toList(), defaultPrompt);
              syncPromptEditor();
            }),
            decoration: const InputDecoration(hintText: 'Bạn muốn đăng gì? Chủ đề, sản phẩm hoặc dán link'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: aiBusy ? null : write,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            icon: const Icon(Icons.auto_awesome),
            label: Text(aiBusy ? 'Đang viết…' : 'Viết bằng AI'),
          ),
          const SizedBox(height: 8),
          // Nơi đăng gọn trên một hàng: chạm FB để chọn Page.
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilterChip(
                visualDensity: VisualDensity.compact,
                label: Text(fbLabel),
                selected: nets.contains('facebook'),
                onSelected: (v) async {
                  if (v && fbPages.isEmpty && pages.isNotEmpty) await pickPages();
                  setState(() => v && fbPages.isNotEmpty ? nets.add('facebook') : nets.remove('facebook'));
                },
              ),
              if (nets.contains('facebook')) ActionChip(visualDensity: VisualDensity.compact, avatar: const Icon(Icons.tune, size: 16), label: const Text('Page'), onPressed: pickPages),
              for (final n in ['threads', 'instagram'])
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(_off(n) ? '${n == 'threads' ? 'Threads' : 'IG'} · chưa nối' : (n == 'threads' ? 'Threads' : 'Instagram')),
                  selected: nets.contains(n),
                  onSelected: _off(n) ? null : (v) => setState(() => v ? nets.add(n) : nets.remove(n)),
                ),
              ActionChip(visualDensity: VisualDensity.compact, avatar: const Icon(Icons.style_outlined, size: 16), label: Text(typeName), onPressed: pickType),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            controller: text,
            minLines: 4,
            maxLines: 12,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Nội dung bài (AI điền vào đây, sửa thoải mái)',
              helperText: socialNets.keys.where(nets.contains).map((p) => '${p == 'instagram' ? 'IG' : socialNets[p]} ${text.text.length}/${_textLimit[p]}').join(' · '),
            ),
          ),
          Row(
            children: [
              Expanded(child: Text(autoComment ? 'Tự bình luận sau khi đăng (${comments.length} phần)' : 'Không tự bình luận', style: const TextStyle(fontWeight: FontWeight.w600))),
              Switch(value: autoComment, onChanged: (v) => setState(() => autoComment = v)),
            ],
          ),
          if (autoComment) ...[
            for (var i = 0; i < comments.length; i++)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
                  child: Row(
                    children: [
                      Text('${i + 2}/${comments.length + 1}', style: const TextStyle(fontSize: 12)), // đánh số như chuỗi Threads: bài chính là 1
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: comments[i],
                          minLines: 1,
                          maxLines: 5,
                          decoration: InputDecoration(border: InputBorder.none, hintText: i == 0 ? 'Bình luận đầu: link, mã giảm giá…' : 'Phần nối tiếp…'),
                        ),
                      ),
                      if (comments.length > 1)
                        IconButton(tooltip: 'Bỏ bình luận ${i + 1}', icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => comments.removeAt(i).dispose())),
                    ],
                  ),
                ),
              ),
            if (comments.length < maxSocialComments)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: () => setState(() => comments.add(_cm())), icon: const Icon(Icons.add, size: 18), label: const Text('Thêm phần nối tiếp')),
              ),
          ],
          Row(
            children: [
              TextButton.icon(onPressed: pickImages, icon: const Icon(Icons.image_outlined, size: 18), label: Text(images.isEmpty ? 'Thêm ảnh' : '${images.length} ảnh')),
              if (images.isNotEmpty) TextButton(onPressed: () => setState(() => images = []), child: const Text('Bỏ ảnh')),
              if (nets.contains('instagram')) ...[
                const Spacer(),
                const Text('IG Story', style: TextStyle(fontSize: 12)),
                Switch(value: story, onChanged: (v) => setState(() => story = v)),
              ],
            ],
          ),
          if (images.isNotEmpty)
            SizedBox(
              height: 64,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [for (final i in images) Padding(padding: const EdgeInsets.only(right: 6), child: Image.memory(i.bytes, height: 60, width: 60, fit: BoxFit.cover))],
              ),
            ),
          for (final (ok, m) in log)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${ok ? '✓' : '✗'} $m', style: TextStyle(color: ok ? Bs.green : Bs.red)),
            ),
          _section('Tài khoản Threads & Instagram'),
          for (final p in ['threads', 'instagram'])
            Builder(
              builder: (_) {
                final a = accounts.where((x) => x['provider'] == p).firstOrNull;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(socialNets[p]!),
                  subtitle: Text(a == null ? 'Chưa kết nối' : '@${a['username']}'),
                  trailing: TextButton(onPressed: () => connect(p), child: Text(a == null ? 'Kết nối' : 'Kết nối lại')),
                );
              },
            ),
          _section('Bài Threads & Instagram'),
          if (posts.isEmpty) const Text('Chưa có bài.'),
          for (final p in posts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${socialNets[p['provider']] ?? p['provider']}${p['kind'] == 'story' ? ' Story' : ''} · ${_status(p)}',
              ),
              subtitle: Text(
                [
                  '${p['text'] ?? ''}'.isEmpty ? '(${(p['media'] as List? ?? []).length} ảnh / video)' : '${p['text']}',
                  if ('${p['error'] ?? ''}'.isNotEmpty) '${p['error']}',
                  if (_commentLine(p).isNotEmpty) _commentLine(p),
                ].join('\n'),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(fmtWhen(DateTime.tryParse('${p['publish_at']}')?.toLocal() ?? DateTime.now()), style: const TextStyle(fontSize: 12)),
              onTap: '${p['permalink'] ?? ''}'.isEmpty ? null : () => launchUrl(Uri.parse('${p['permalink']}'), mode: LaunchMode.externalApplication),
            ),
        ],
      ),
    );
  }

  static String _status(Map p) => const {'pending': 'Chờ đăng', 'processing': 'Meta đang xử lý', 'published': 'Đã đăng', 'error': 'Lỗi', 'cancelled': 'Đã huỷ'}[p['status']] ?? '${p['status']}';
  static String _commentLine(Map p) => switch (p['comment_state']) {
    'done' => 'Bình luận: đã đăng ${(p['comment_ids'] as List? ?? []).length} phần',
    'pending' => 'Bình luận: ${(p['comments'] as List? ?? []).length} phần chờ đăng',
    'error' => 'Bình luận lỗi: ${p['comment_error']}',
    _ => '',
  };
}
