import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'activity.dart';
import 'api.dart';
import 'assets.dart' show AutoOwnStore, autoOrderNewPost;
import 'bulkpost.dart';
import 'crm.dart' show businessSuitePackage, openInFacebook;
import 'cflog.dart';
import 'cloudimage.dart';
import 'gpt.dart';
import 'gptaccounts.dart';
import 'gptweb.dart';
import 'main.dart';
import 'msgbutton.dart';
import 'notify.dart' show pickPageHint, plainAlert;
import 'pageapi.dart';
import 'posts.dart';
import 'social.dart';
import 'taskbar.dart';
import 'promo.dart';
import 'theme.dart';
import 'ticket.dart' show NetLogo;

/// Link mở Messenger của Page (khách bấm là nhắn được ngay).
String messengerLink(String pageId) => 'https://m.me/${Uri.encodeComponent(pageId)}';

/// Số Zalo ghi ở cuối mọi bài đăng, sửa ở [ZaloTile] ('' = không ghi). Giống App.zaloPhone bên PC, mỗi máy nhớ riêng.
String zaloPhone = defaultZaloPhone;
const defaultZaloPhone = '0899779488', zaloPhoneKey = 'postZaloPhone';

Future<void> loadZaloPhone() async => zaloPhone = (await SharedPreferences.getInstance()).getString(zaloPhoneKey) ?? defaultZaloPhone;

/// Số người dùng gõ → dạng 0xxxxxxxxx; '' = để trống; null = sai số.
String? cleanZaloPhone(String s) {
  if (s.trim().isEmpty) return '';
  final d = s.replaceAll(RegExp(r'[\s.\-()+]'), '').replaceFirst(RegExp(r'^84'), '0');
  return RegExp(r'^0\d{9}$').hasMatch(d) ? d : null;
}

/// Thêm dòng Zalo cuối bài. [link] = false: chỉ ghi số (Instagram không bấm được link trong bài).
String withZaloLine(String text, {bool link = true}) {
  final t = text.trimRight();
  if (zaloPhone.isEmpty || t.contains(link ? 'zalo.me/$zaloPhone' : zaloPhone)) return text;
  final gap = t.isEmpty ? '' : RegExp(r'https://m\.me/\S+$').hasMatch(t) ? '\n' : '\n\n';
  return '$t$gap📱 Zalo: ${link ? 'https://zalo.me/' : ''}$zaloPhone';
}

/// Dòng cài đặt số Zalo cuối bài (màn Đăng bài và Tạo nhiều bài).
class ZaloTile extends StatefulWidget {
  const ZaloTile({super.key, this.enabled = true, this.padding, this.onChanged});
  final EdgeInsets? padding;
  final bool enabled;
  final VoidCallback? onChanged;
  @override
  State<ZaloTile> createState() => _ZaloTileState();
}

class _ZaloTileState extends State<ZaloTile> {
  Future<void> edit() async {
    final box = TextEditingController(text: zaloPhone);
    String? error;
    final v = await bsDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Số Zalo ở cuối bài'),
          content: TextField(
            controller: box,
            autofocus: true,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: 'Số Zalo', helperText: 'Để trống nếu không muốn ghi Zalo.', errorText: error),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
            FilledButton(
              onPressed: () {
                final n = cleanZaloPhone(box.text);
                n == null ? set(() => error = 'Số Zalo gồm 10 số, bắt đầu bằng 0.') : Navigator.pop(c, n);
              },
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );
    if (v == null) return;
    zaloPhone = v;
    await (await SharedPreferences.getInstance()).setString(zaloPhoneKey, v);
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: widget.padding,
    enabled: widget.enabled,
    onTap: edit,
    title: const Text('Link Zalo ở cuối bài'),
    subtitle: Text(zaloPhone.isEmpty ? 'Đang tắt. Chạm để nhập số Zalo' : '$zaloPhone, thêm vào mọi bài đăng'),
    trailing: const Icon(Icons.edit_outlined, size: 20),
  );
}

/// Bài Facebook nào không gắn được / không bật nút Gửi tin nhắn cũng có dòng link m.me ở cuối, kèm dòng Zalo (giống bản PC, App.withMessengerLine).
String withMessengerLine(String pageId, String text) {
  final link = messengerLink(pageId), t = text.trimRight();
  return withZaloLine(t.contains('m.me/${Uri.encodeComponent(pageId)}') ? t : '$t${t.isEmpty ? '' : '\n\n'}💬 Nhắn tin cho Page: $link');
}

/// Lỗi thiếu quyền đăng bài (token cũ chưa có pages_manage_posts) → câu dễ hiểu.
String postError(Object e) {
  final m = friendlyError(e); // lỗi mạng / che access_token trong URL
  return RegExp(r'pages_manage_posts|#200|permission', caseSensitive: false).hasMatch(m)
      ? 'Chưa có quyền đăng bài. Vào Cài đặt › Đăng xuất rồi đăng nhập Facebook lại, cho phép "Đăng bài" (pages_manage_posts).'
      : m;
}

/// Link bài vừa đăng: mã "PAGEID_POSTID" → /PAGEID/posts/POSTID; chỉ có mã ảnh → photo.php?fbid=.
/// Link facebook.com/{mã} mở trong app Facebook chỉ hiện Bảng feed, nên dùng link bài đầy đủ.
String postLink(String id) {
  final m = RegExp(r'^(\d+)_(\d+)$').firstMatch(id);
  return m != null ? 'https://www.facebook.com/${m[1]}/posts/${m[2]}' : 'https://www.facebook.com/photo.php?fbid=$id';
}

/// Đăng 1 bài lên Page. [button]: gắn nút "Gửi tin nhắn" thật (bài chữ: call_to_action MESSAGE_PAGE; bài ảnh / hẹn giờ: qua tài khoản quảng cáo).
/// Tắt nút hoặc không gắn được: thêm dòng link m.me cuối bài. [at]: hẹn giờ, máy chủ bot đăng (null = đăng ngay). Trả về mã bài.
/// Ghi chú của lần [publishPost] gần nhất khi chưa gắn được nút Gửi tin nhắn thật ('' = gắn được hoặc không cần).
String buttonNote = '';

Future<String> publishPost(FbPage p, String text, {List<int>? image, String filename = 'bai-viet.jpg', bool button = true, DateTime? at}) async {
  buttonNote = '';
  if (at != null) await checkSchedulable(session.token ?? '');
  // Bài ảnh / bài hẹn giờ + nút: Graph bỏ nút, nên tạo bài qua tài khoản quảng cáo (như bản PC). Không được thì đăng cách cũ + dòng m.me.
  if (button && (image != null || at != null)) {
    try {
      return await publishWithButton(p, session.token ?? '', withZaloLine(text), image: image, filename: filename, at: at);
    } on ButtonUnavailable catch (e) {
      buttonNote = 'Chưa gắn được nút Gửi tin nhắn, đã thêm dòng link nhắn tin: ${e.message}';
    }
  }
  // Hẹn giờ: tạo bài ẩn (chưa đăng), máy chủ bot đăng đúng giờ. Không dùng lịch hẹn của Facebook.
  final msg = withMessengerLine(p.id, text);
  final sched = at == null ? <String, dynamic>{} : {'published': false};
  if (image != null && at != null) {
    // /photos chưa đăng chỉ ra ảnh, không ra bài: gắn ảnh vào bài ẩn như bài nhiều ảnh.
    return guardDuplicate(p, text, at, () => publishMultiPhotoPost(p, msg, [(bytes: Uint8List.fromList(image), name: filename)], at: at));
  }
  if (image != null) {
    final req = http.MultipartRequest('POST', Uri.parse('$graph/${p.id}/photos').replace(queryParameters: {'access_token': p.token}))
      ..fields['message'] = msg
      ..files.add(http.MultipartFile.fromBytes('source', image, filename: filename));
    return guardDuplicate(p, text, at, () async {
      final r = await http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 90)));
      final j = graphResult(r);
      return '${j['post_id'] ?? j['id'] ?? ''}';
    });
  }
  if (!button) return guardDuplicate(p, text, at, () async => '${(await fbPost('/${p.id}/feed', p.token, {'message': msg, ...sched}))['id'] ?? ''}');
  final link = messengerLink(p.id);
  try {
    final r = await guardDuplicate(
      p,
      text,
      at,
      () => fbPost('/${p.id}/feed', p.token, {
        ...sched,
        // Có nút Gửi tin nhắn thật vẫn ghi thêm dòng link nhắn tin cho chắc.
        'message': msg,
        'link': link,
        'call_to_action': {
          'type': 'MESSAGE_PAGE',
          'value': {'app_destination': 'MESSENGER', 'link': link},
        },
      }).then((r) => '${r['id'] ?? ''}'),
    );
    return r;
  } on ApiError catch (e) {
    if (e.tokenExpired || RegExp(r'pages_manage_posts|#200', caseSensitive: false).hasMatch(e.message)) rethrow;
    // Facebook có thể báo lỗi dù bài đã lên (lỗi tạm thời): có bài cùng nội dung vừa đăng thì dùng bài đó, không đăng thêm bài thứ hai.
    if (at == null) {
      final dup = await recentSamePost(p, text);
      if (dup != null) return dup;
    }
    // Facebook không nhận nút cho bài này: đăng kèm link m.me thay vì báo lỗi.
    return guardDuplicate(p, text, at, () async => '${(await fbPost('/${p.id}/feed', p.token, {'message': msg, ...sched}))['id'] ?? ''}');
  }
}

/// Đăng ngay ([at] null) mà rớt mạng / hết giờ chờ: Facebook có thể đã nhận bài. Có bài cùng nội dung vừa lên thì dùng bài đó
/// (bấm Đăng lại không ra 2 bài, QA-016); chưa thấy thì báo "có thể đã lên" thay vì "thử lại". Lỗi Facebook đã trả lời thì báo nguyên.
/// Bài hẹn giờ ([at]): [send] tạo bài ẩn (chưa đăng) rồi máy chủ bot giữ lịch, tới giờ đăng. Rớt mạng lúc tạo thì bài ẩn
/// (nếu có) không ai thấy và không bao giờ lên, nên báo lỗi để hẹn lại, không lo ra 2 bài.
Future<String> guardDuplicate(FbPage p, String text, DateTime? at, Future<String> Function() send) async {
  if (at != null) {
    await checkSchedulable(session.token ?? '');
    final id = await send();
    await serverSchedule(p, session.token ?? '', id, at);
    return id;
  }
  try {
    return await send();
  } catch (e) {
    if (e is ApiError || !isNetworkError(e)) rethrow;
    final dup = await recentSamePost(p, text);
    if (dup != null) return dup;
    throw PostUncertain();
  }
}

/// Bài cùng nội dung Page vừa đăng (trong 5 phút): mã bài, hoặc null. Lỗi khi đọc → null.
Future<String?> recentSamePost(FbPage p, String text) async {
  try {
    final r = await fbGet('/${p.id}/feed', p.token, {'fields': 'id,message,created_time', 'limit': '10'});
    return samePostId(r['data'] as List? ?? const [], text, DateTime.now());
  } catch (_) {
    return null;
  }
}

// ── Đăng qua Business Suite: bài lên từ app Business Suite nên app này không biết. Bước 2 ghi lại lần gửi; quay lại app thì tìm bài trên Page để bỏ nháp. ──
const bsSentKey = 'postBsSent';

/// Có bài [text] trong [feed] (đã đăng hoặc đã hẹn) tạo từ lúc gửi sang Business Suite: so 40 ký tự đầu (bỏ khoảng trắng),
/// vì khi dán trong Business Suite có thể thêm dòng nhắn tin hoặc sửa cuối bài.
bool bsPostMatch(List feed, String text, DateTime since) {
  String n(String s) => s.replaceAll(RegExp(r'\s+'), '');
  final want = n(text);
  if (want.isEmpty) return false;
  final head = want.substring(0, want.length < 40 ? want.length : 40);
  return feed.any((x) {
    if (x is! Map) return false;
    final t = DateTime.tryParse('${x['created_time'] ?? ''}');
    return !(t?.isBefore(since.subtract(const Duration(minutes: 2))) ?? false) && n('${x['message'] ?? ''}').contains(head);
  });
}

/// Bài [text] đã lên Page (feed) hoặc đã lên lịch (scheduled_posts) sau [since]. Lỗi khi đọc → coi như chưa thấy.
Future<bool> bsPostFound(FbPage p, String text, DateTime since) async {
  for (final edge in ['feed', 'scheduled_posts']) {
    try {
      final r = await fbGet('/${p.id}/$edge', p.token, {'fields': 'message,created_time', 'limit': '10'});
      if (bsPostMatch(r['data'] as List? ?? const [], text, since)) return true;
    } catch (_) {}
  }
  return false;
}

/// Tìm trong [feed] bài có nội dung bắt đầu bằng [text] (bỏ khoảng trắng), tạo trong 5 phút trước [now].
String? samePostId(List feed, String text, DateTime now) {
  String n(String s) => s.replaceAll(RegExp(r'\s+'), '');
  final want = n(text);
  if (want.isEmpty) return null;
  for (final x in feed) {
    if (x is! Map) continue;
    final t = DateTime.tryParse('${x['created_time'] ?? ''}');
    if (t == null || now.difference(t).inMinutes.abs() > 5) continue;
    if (n('${x['message'] ?? ''}').startsWith(want)) return '${x['id']}';
  }
  return null;
}

const _native = MethodChannel('quanlypage/update');

/// Gửi chữ + ảnh sang Meta Business Suite để app đó tự điền bài; chữ luôn được chép sẵn để dán nếu app bỏ qua. Trả "ok" / "missing" / "nolink" / "error".
/// Không có Business Suite nhận chia sẻ thì [fallback] mở bảng chọn app (Facebook, Business Suite web…).
Future<String> shareToBusinessSuite(String text, Uint8List? image, {bool fallback = true, String hint = ''}) async {
  // Có bản Business Suite bỏ qua chữ được chia sẻ: chép sẵn để dán.
  await Clipboard.setData(ClipboardData(text: text));
  String? path;
  if (image != null) {
    final dir = Directory('${(await getTemporaryDirectory()).path}/share')..createSync(recursive: true);
    final f = File('${dir.path}/bai-viet-${DateTime.now().millisecondsSinceEpoch}.${isPng(image) ? 'png' : 'jpg'}');
    for (final old in dir.listSync()) {
      try {
        old.deleteSync();
      } catch (_) {}
    }
    await f.writeAsBytes(image);
    path = f.path;
  }
  Future<String> send(String pkg) async {
    try {
      return '${await _native.invokeMethod('shareTo', {'package': pkg, 'text': text, 'path': path, 'hint': hint})}';
    } catch (_) {
      return 'error';
    }
  }

  final r = await send(businessSuitePackage);
  if (r == 'nolink' && fallback) return await send('') == 'ok' ? 'chooser' : r;
  return r;
}

/// Ảnh PNG (ảnh ChatGPT) hay JPG (ảnh thư viện).
bool isPng(List<int> b) => b.length > 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;

class PostScreen extends StatefulWidget {
  const PostScreen({super.key, this.page, this.promo = false});
  final bool promo; // mở từ thông báo tới dịp khuyến mãi: điền sẵn dịp
  final FbPage? page; // chọn sẵn Page này (mở từ Thông tin chi tiết), null = Page đầu tiên
  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> with WidgetsBindingObserver {
  final text = TextEditingController(), topic = TextEditingController();
  final chosen = <String>{};
  List<PostImage> images = []; // tối đa [maxPostImages] ảnh; 1 ảnh đăng như cũ, nhiều ảnh đăng bài attached_media
  Uint8List? get image => images.firstOrNull?.bytes;
  String get imageName => images.firstOrNull?.name ?? 'bai-viet.jpg';
  bool button = true, busy = false, viaBs = false;
  String step = ''; // đăng nhiều Page: "2/4" trên nút đăng
  DateTime? at; // hẹn giờ đăng (Đăng từ app), null = đăng ngay
  String gptBusy = ''; // "" | "text" | "image" | "both"
  String gptWhat = ''; // việc đã bấm (gptBusy đổi sang "image" khi tới bước vẽ ảnh)
  GptSettings gpt = GptSettings();
  final promo = PromoForm();
  String gptAccount = ''; // tài khoản ChatGPT đã đăng nhập trong app ('' = chưa)
  // Đăng thêm Threads / Instagram (máy chủ đăng) và tự bình luận sau khi đăng (gộp từ màn Đăng 3 nền tảng).
  Set<String> extra = {};
  List<Map> socialAccounts = [];
  bool socialLoaded = false, autoComment = false;
  List<TextEditingController> comments = [TextEditingController()];
  // Bài riêng từng nơi: null = mọi nơi dùng chung ô soạn; có thì ô soạn (text, comments) đang mở bài của nơi [cur].
  Map<String, SocialText>? by;
  String cur = 'facebook';
  /// Các nơi đang chọn đăng. Business Suite chỉ đăng Facebook và không tự bình luận được.
  List<String> get nets => viaBs ? const ['facebook'] : [if (chosen.isNotEmpty) 'facebook', for (final n in const ['threads', 'instagram']) if (extra.contains(n)) n];
  bool get withComments => autoComment && !viaBs;
  SocialText get _editing => (post: text.text, comments: [for (final c in comments) c.text]);
  SocialText content(String n) => by == null || n == cur ? _editing : by![n] ?? _editing;

  /// Mở bài của nơi [n] vào ô soạn, cất bài đang sửa.
  void showNet(String n) {
    if (by == null || n == cur) return;
    final next = content(n);
    by![cur] = _editing;
    cur = n;
    text.text = next.post;
    setComments(next.comments);
  }

  void splitNets() {
    by = {for (final n in socialNets.keys) n: _editing};
    cur = nets.firstOrNull ?? 'facebook';
  }

  bool socialOn(String p) => socialAccounts.any((a) => a['provider'] == p);

  @override
  void initState() {
    super.initState();
    if (widget.promo) promo.set(on: true);
    if (widget.page ?? session.pages.firstOrNull case final p?) chosen.add(p.id);
    GptSettings.load().then((g) => mounted ? setState(() => gpt = g) : null);
    pullKeys();
    refreshAccount();
    loadDraft();
    loadCmLeft();
    loadSocial();
    text.addListener(saveDraftSoon);
    topic.addListener(saveDraftSoon);
    WidgetsBinding.instance.addObserver(this);
  }

  // Quay lại app (từ Business Suite): bài đã lên thì bỏ nháp.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.resumed) return;
    checkBsPosted();
    pullKeys();
    if (_linking.isNotEmpty) loadSocial(); // vừa đăng nhập Threads / Instagram ở trình duyệt
  }

  Future<void> pullKeys() async {
    try {
      if (session.token == null || !await GptSettings.pullKeys(session.token!)) return;
      final g = await GptSettings.load();
      if (!mounted) return;
      setState(() => gpt = g);
      toast('Đã nhận mã API AI điền trên máy tính');
    } catch (_) {} // máy chủ khoá / mất mạng: lần mở sau nhận
  }

  bool _bsChecking = false;
  String _linking = ''; // đang kết nối mạng này ở trình duyệt, '' = không

  Future<void> loadSocial() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      // Bình luận dưới bài Facebook không cần máy chủ: nhớ lựa chọn cả khi máy chủ đang khoá.
      if (!socialLoaded && _linking.isEmpty) setState(() => autoComment = p.getBool('postAutoComment') ?? false);
      final r = await server('social_list', {'userToken': session.token ?? ''});
      if (!mounted) return;
      setState(() {
        socialAccounts = (r['accounts'] as List? ?? []).whereType<Map>().toList();
        if (!socialLoaded) extra = {...(p.getStringList('postExtraNets') ?? const <String>[])}.where(socialOn).toSet();
        socialLoaded = true;
        if (socialOn(_linking)) _linking = '';
      });
    } catch (e) {
      _socialError = friendlyError(e);
    }
  }

  String _socialError = ''; // vì sao chưa đọc được tài khoản Threads / Instagram (máy chủ khoá, mất mạng)

  /// Chạm nút Threads / Instagram: chưa đọc được tài khoản thì thử lại và nói lý do; chưa kết nối thì mở kết nối;
  /// đang đăng qua Business Suite (chỉ đăng Facebook) thì chuyển về đăng từ app.
  Future<void> tapNet(String n) async {
    if (!socialLoaded) await loadSocial();
    if (!mounted) return;
    if (!socialLoaded) return toast('Chưa đăng được lên ${socialNets[n]}: $_socialError');
    if (!socialOn(n)) return connectSocial(n);
    if (viaBs) {
      setState(() => extra = {n});
      setViaBs(false);
      if (mounted) toast('Đã tắt Đăng qua Business Suite: app đăng thẳng lên Facebook và ${socialNets[n]}.');
    } else {
      setState(() => extra.contains(n) ? extra.remove(n) : extra.add(n));
    }
    await saveSocialChoice();
  }

  Future<void> saveSocialChoice() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('postExtraNets', extra.toList());
    await p.setBool('postAutoComment', autoComment);
  }

  Future<void> connectSocial(String provider) async {
    try {
      final r = await server('social_start', {'userToken': session.token ?? '', 'provider': provider});
      _linking = provider;
      await launchUrl(Uri.parse('${r['url']}'), mode: LaunchMode.externalApplication);
      toast('Đăng nhập ${socialNets[provider]} ở trình duyệt, xong quay lại app.');
    } catch (e) {
      toast(friendlyError(e));
    }
  }

  /// Lời nhắc viết bài: bật tự bình luận thì theo mẫu tự chọn (Tặng link / Bán hàng / Hỏi đáp), không thì theo lời nhắc của Page;
  /// thêm kịch bản riêng từng nơi. null = chỉ đăng Facebook, không bình luận: dùng nguyên lời nhắc của Page.
  String? chainPrompt(String title) {
    final to = nets.isEmpty ? const ['facebook'] : nets;
    if (!withComments) return to.length == 1 && to.first == 'facebook' ? null : fillSocialPrompt(postMessages(gpt, title, pageName), nets: to);
    final i = splitIdea(title);
    if (gpt.promo != null) return fillSocialPrompt('${postMessages(gpt, i.topic, pageName)}\nLink: {link}', link: i.link, nets: to, parts: comments.length);
    final ids = defaultSocialPrompts.map((p) => p.id).toList();
    final tpl = defaultSocialPrompts.firstWhere((p) => p.id == pickTemplate(title, ids, 'tang'));
    final nLinks = i.link.split(' ').where((x) => x.isNotEmpty).length;
    while (comments.length < nLinks - 1 && comments.length < maxSocialComments) {
      comments.add(TextEditingController());
    }
    return fillSocialPrompt(tpl.text, topic: i.topic, link: i.link, nets: to, parts: comments.length);
  }

  /// Câu trả lời ChatGPT → bài của từng nơi (nhiều nơi) hoặc một bài chung ([by] null), kèm bình luận khi bật tự bình luận.
  ({SocialText first, Map<String, SocialText>? by}) _readAnswer(String t) {
    final to = nets.isEmpty ? const ['facebook'] : nets;
    if (!withComments && to.length == 1 && to.first == 'facebook') return (first: (post: t, comments: const []), by: null);
    final got = parseSocialNets(t, to), first = got[to.first] ?? got.values.firstOrNull ?? parseSocialAnswer(t);
    return (first: first, by: to.length > 1 && got.isNotEmpty ? {for (final n in socialNets.keys) n: got[n] ?? first} : null);
  }

  /// Điền câu trả lời vào ô soạn; trả nội dung bài (của nơi đầu tiên).
  String applyGptText(String t) {
    final r = _readAnswer(t);
    by = r.by;
    cur = nets.firstOrNull ?? 'facebook';
    text.text = r.first.post;
    if (r.first.comments.isNotEmpty) setComments(r.first.comments);
    return r.first.post;
  }

  void setComments(List<String> l) {
    for (final c in comments) {
      c.dispose();
    }
    comments = [for (final c in l.isEmpty ? const [''] : l.take(maxSocialComments)) TextEditingController(text: c)];
  }

  /// Đã gửi bài sang Business Suite: tìm bài trên Page, thấy thì bỏ nháp; chưa thấy thì hỏi một lần "đã đăng chưa".
  Future<void> checkBsPosted() async {
    if (_bsChecking || !_draftLoaded || busy) return;
    _bsChecking = true;
    try {
      final p = await SharedPreferences.getInstance();
      Map m;
      try {
        m = jsonDecode(p.getString(bsSentKey) ?? '') as Map;
      } catch (_) {
        return;
      }
      final page = session.pageById('${m['page']}'), sent = '${m['text'] ?? ''}';
      final since = DateTime.fromMillisecondsSinceEpoch((m['at'] as num?)?.toInt() ?? 0);
      // Nháp đã đổi (bài khác) hoặc gửi quá lâu rồi: lần gửi đó không còn liên quan.
      if (page == null || sent != text.text.trim() || DateTime.now().difference(since) > const Duration(days: 2)) {
        await p.remove(bsSentKey);
        return;
      }
      // Vừa bấm Đăng trong Business Suite: bài có thể lên chậm vài giây.
      for (var i = 0; i < 3; i++) {
        if (i > 0) await Future.delayed(const Duration(seconds: 3));
        if (!mounted) return;
        if (sent.isNotEmpty && await bsPostFound(page, sent, since)) {
          await p.remove(bsSentKey);
          if (!mounted || text.text.trim() != sent) return;
          await clearDraft();
          toast('Bài đã lên Page "${page.name}": đã bỏ nháp.');
          return;
        }
      }
      if (!mounted || m['asked'] == true) return;
      await p.setString(bsSentKey, jsonEncode({...m, 'asked': true}));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 12),
          content: Text('Chưa thấy bài trên Page "${page.name}". Nếu đã đăng trong Business Suite, bấm Xoá nháp.'),
          action: SnackBarAction(
            label: 'Xoá nháp',
            onPressed: () async {
              await p.remove(bsSentKey);
              if (mounted) await clearDraft();
            },
          ),
        ),
      );
    } finally {
      _bsChecking = false;
    }
  }

  // Bản nháp: chữ + ảnh được lưu trên máy, thoát màn hình / tắt app không mất bài ChatGPT vừa tạo. Đăng xong thì xoá.
  // Ảnh đầu vẫn ở "post-draft.img" như bản cũ, ảnh sau ở "post-draft-2.img"… (xem draftImageName).
  Timer? _draftTimer;
  Future<Directory> _draftDir() async => getApplicationSupportDirectory();

  static Future<void>? _posting; // lượt đăng đang chạy (kể cả khi đã rời màn hình)
  static Future<void>? _generating; // ChatGPT (khoá API) đang viết / vẽ, kể cả khi đã rời màn hình
  bool _draftLoaded = false; // chưa đọc xong nháp thì không lưu: rời màn sớm sẽ ghi nháp rỗng đè mất bài

  Future<void> loadDraft() async {
    // Rời màn khi đang đăng rồi mở lại: chờ lượt đó xong mới đọc nháp, không hiện lại bài đang đăng (bấm Đăng ra 2 bài).
    if (_posting case final run?) {
      setState(() => (busy = true, step = ' nốt bài trước'));
      await run;
      if (!mounted) return;
      setState(() => (busy = false, step = ''));
    }
    // Rời màn khi ChatGPT đang viết rồi mở lại: chờ viết xong (bài được cất vào nháp) rồi mới đọc, không ghi đè mất bài.
    if (_generating case final run?) {
      setState(() => gptBusy = gptWhat = 'text');
      await run.catchError((_) {});
      if (!mounted) return;
      setState(() => gptBusy = '');
    }
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString('postDraft') ?? '';
      final imgs = await readDraftImages(await _draftDir());
      if (!mounted || (t.isEmpty && imgs.isEmpty)) return;
      Map m = {};
      try {
        m = jsonDecode(p.getString('postDraftMeta') ?? '{}') as Map;
      } catch (_) {}
      setState(() {
        if (text.text.isEmpty) text.text = t;
        if (images.isEmpty && imgs.isNotEmpty) {
          images = [for (final (i, b) in imgs.indexed) (bytes: b, name: '${i == 0 ? 'bai-viet' : 'bai-viet-${i + 1}'}.${isPng(b) ? 'png' : 'jpg'}')];
          _savedImages = images; // vừa đọc từ đĩa, khỏi ghi lại
        }
        if (topic.text.isEmpty) topic.text = '${m['topic'] ?? ''}';
        // Mở từ một Page cụ thể (Thông tin chi tiết) thì giữ Page đó, không lấy Page của nháp.
        // Danh sách rỗng = các Page đều đã đăng, chỉ còn Threads / Instagram lỗi: không tự chọn lại Page nào.
        final saved = m['pages'] as List?, ids = [for (final id in saved ?? const []) '$id'].where((id) => session.pageById(id) != null);
        if (widget.page == null && saved != null && (saved.isEmpty || ids.isNotEmpty)) {
          chosen
            ..clear()
            ..addAll(ids);
        }
        final when = m['at'] is int ? DateTime.fromMillisecondsSinceEpoch(m['at'] as int) : null;
        if (when != null && when.isAfter(DateTime.now())) at = when;
        if (m['button'] is bool) button = m['button'] as bool;
        viaBs = m['viaBs'] == true && (t.isNotEmpty || imgs.isNotEmpty);
        final cm = [for (final c in (m['comments'] as List?) ?? const []) '$c'];
        if (cm.isNotEmpty && comments.every((c) => c.text.isEmpty)) setComments(cm);
        if (m['by'] case final Map b when b.isNotEmpty && text.text == t) {
          by = {for (final e in b.entries) '${e.key}': (post: '${(e.value as Map)['post'] ?? ''}', comments: [for (final c in (e.value['comments'] as List? ?? const [])) '$c'])};
          cur = '${m['cur'] ?? 'facebook'}';
        }
      });
    } finally {
      _draftLoaded = true;
      checkBsPosted(); // mở lại Đăng bài sau khi đã đăng ở Business Suite (app bị tắt giữa chừng)
    }
  }

  void saveDraftSoon() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 600), saveDraft);
  }

  List<PostImage>? _savedImages; // ảnh đã ghi nháp lần trước (danh sách luôn thay mới khi đổi ảnh, không sửa tại chỗ)

  Future<void> saveDraft() async {
    if (!_draftLoaded) return;
    final t = text.text, cur = images; // chụp trước khi chờ: dispose() cũng gọi hàm này
    final meta = jsonEncode({'topic': topic.text, 'pages': chosen.toList(), 'at': at?.millisecondsSinceEpoch, 'button': button, 'viaBs': viaBs, 'comments': [for (final c in comments) c.text], ..._byMeta(by, this.cur)});
    final p = await SharedPreferences.getInstance();
    await p.setString('postDraft', t);
    await p.setString('postDraftMeta', meta);
    // Chỉ gõ chữ thì không ghi lại vài MB ảnh mỗi lần (gõ bài dài khỏi khựng).
    if (identical(cur, _savedImages)) return;
    _savedImages = cur;
    await writeDraftImages(await _draftDir(), [for (final i in cur) i.bytes]);
  }

  static Map<String, dynamic> _byMeta(Map<String, SocialText>? by, String cur) => {
    'by': by == null ? null : {for (final e in by.entries) e.key: {'post': e.value.post, 'comments': e.value.comments}},
    'cur': cur,
  };

  Future<void> clearDraft() async {
    by = null;
    text.clear();
    setState(() {
      images = [];
      viaBs = false;
      setComments(const []); // không để bình luận của bài này dính sang bài sau
    });
    await saveDraft();
  }

  /// Đặt ảnh mới (ChatGPT; null = bỏ hết ảnh) và lưu nháp. Thay toàn bộ ảnh đang chọn bằng ảnh này.
  /// [rest]: các ảnh giữ lại sau ảnh mới (Tạo lại ảnh chỉ thay ảnh đầu).
  void setImage(Uint8List? img, [String name = 'bai-viet.jpg', List<PostImage> rest = const []]) {
    setState(() => images = img == null ? [] : [(bytes: img, name: name), ...rest]);
    saveDraftSoon();
  }

  /// Bỏ một ảnh khỏi bài.
  void removeImage(int i) {
    setState(() => images = [...images]..removeAt(i));
    saveDraftSoon();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draftTimer?.cancel();
    saveDraft();
    text.dispose();
    topic.dispose();
    promo.dispose();
    for (final c in comments) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> refreshAccount() async {
    final a = await savedGptAccount();
    if (mounted) setState(() => gptAccount = a);
  }

  void toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// Chọn ảnh từ thư viện (nhiều ảnh), thêm vào các ảnh đang có, tối đa [maxPostImages].
  Future<void> pick() async {
    final room = maxPostImages - images.length;
    if (room <= 0) return toast('Mỗi bài tối đa $maxPostImages ảnh.');
    final files = await ImagePicker().pickMultiImage(imageQuality: 85, maxWidth: 2048, limit: room > 1 ? room : null);
    if (files.isEmpty) return;
    final picked = <PostImage>[];
    for (final f in files.take(room)) {
      picked.add((bytes: await f.readAsBytes(), name: f.name));
    }
    if (!mounted) return;
    final r = addLimited(images, picked);
    setState(() => images = r.list);
    saveDraftSoon();
    final dropped = r.dropped + files.length - picked.length;
    if (dropped > 0) toast('Mỗi bài tối đa $maxPostImages ảnh: đã bỏ $dropped ảnh.');
  }

  String get pageName => session.pages.where((p) => chosen.contains(p.id)).map((p) => p.name).firstOrNull ?? '';

  /// [what]: "text" viết bài, "image" tạo ảnh cho bài đang có, "both" viết bài rồi tạo ảnh.
  /// [keepRest]: ảnh mới chỉ thay ảnh đầu, giữ các ảnh còn lại.
  Future<void> runGpt(String what, {bool keepRest = false}) async {
    if (gptBusy.isNotEmpty || busy) return;
    if (gpt.useApi && gpt.apiKey.trim().isEmpty && !(what == 'image' && gpt.cloudImage)) {
      await openGptSettings(needKey: true);
      if (!mounted || gpt.useApi && gpt.apiKey.trim().isEmpty) return;
    }
    if (promo.missing case final m?) return toast(m);
    final rest = keepRest ? images.skip(1).toList() : const <PostImage>[];
    final offer = promo.take(); // chụp trước: cài đặt AI có thể được nạp lại trong lúc đang tạo
    if (what == 'image' && text.text.trim().isEmpty) return toast('Viết hoặc tạo bài trước, ảnh sẽ vẽ theo nội dung bài.');
    if (what != 'image' && text.text.trim().isNotEmpty) {
      final ok = await bsDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Thay nội dung đang soạn?'),
          content: const Text('Bài AI viết sẽ thay cho nội dung đang có trong ô.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Thay')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!gpt.useApi && !gpt.cloudText && !(what == 'image' && gpt.cloudImage)) {
      gpt.promo = offer;
      final ask = what == 'image' ? null : await freshPrompt(chainPrompt(topic.text) ?? postMessages(gpt, topic.text, pageName), vary: !withComments && offer == null);
      if (!mounted) return;
      final r = await Navigator.push<GptWebResult>(
        context,
        MaterialPageRoute(
          builder: (_) => GptWebScreen(
            settings: gpt,
            postPrompt: ask,
            makeImage: what != 'text' && !gpt.cloudImage,
            imageFor: what == 'image' ? text.text.trim() : null,
          ),
        ),
      );
      await refreshAccount();
      if (r == null) return;
      if (r.text != null) await rememberAiPost(r.text!);
      if (!mounted) return _stash(r.text, r.image, rest);
      if (r.text != null) applyGptText(r.text!);
      if (r.image != null) setImage(r.image, isPng(r.image!) ? 'chatgpt.png' : 'chatgpt.jpg', rest);
      setState(() {});
      // Ảnh vẽ bằng Cloudflare: ChatGPT chỉ viết bài, xong thì vẽ tiếp ngay tại đây.
      if (what == 'both' && gpt.cloudImage && r.text != null) return runGpt('image');
      toast(
        r.image != null
            ? 'Đã có ${r.text != null ? 'bài + ' : ''}ảnh từ ${gpt.webName}. Xem lại rồi đăng.'
            : r.text != null
            ? (what == 'both' ? 'Đã có bài, chưa có ảnh: bấm Chỉ tạo ảnh để thử lại.' : 'Đã có bài từ ${gpt.webName}.')
            : '${gpt.webName} chưa trả về gì.',
      );
      return;
    }
    cfLive.value = [];
    setState(() => gptBusy = gptWhat = what);
    // Thoát app khi đang tạo vẫn chạy tiếp (thông báo "Đang tạo bài…").
    await GptWebScreenBg.start(what == 'image' ? 'Đang tạo ảnh…' : 'Đang viết bài…');
    final run = Completer<void>();
    _generating = run.future;
    var done = '';
    try {
      var body = text.text.trim(), title = topic.text; // chụp trước: rời màn giữa chừng thì ô soạn đã bị huỷ
      if (what != 'image') {
        gpt.promo = offer;
        final t = await gptWritePost(gpt, topic: title, pageName: pageName, prompt: chainPrompt(title), vary: !withComments && offer == null);
        body = _readAnswer(t).first.post.trim();
        if (mounted) {
          setState(() => applyGptText(t));
          await saveDraft();
        } else {
          await _stash(t, null); // đã rời màn hình: cất bài vào nháp, mở lại Đăng bài là thấy
        }
      }
      if (what != 'text') {
        if (mounted) setState(() => gptBusy = 'image');
        await GptWebScreenBg.update('Đang tạo ảnh…');
        final img = await gptMakeImage(gpt..promo = offer, body);
        if (mounted) {
          setImage(img, isPng(img) ? 'chatgpt.png' : 'chatgpt.jpg', rest);
        } else {
          await _stash(null, img, rest);
        }
      }
      done = what == 'both'
          ? 'Đã tạo xong bài và ảnh. Bấm để mở app.'
          : what == 'image'
          ? 'Đã tạo xong ảnh. Bấm để mở app.'
          : 'Đã viết xong bài. Bấm để mở app.';
    } catch (e) {
      if (mounted) toast(friendlyError(e));
      done = 'Tạo bài bị lỗi. Bấm để mở app xem.';
    } finally {
      _generating = null;
      run.complete();
      if (mounted) setState(() => gptBusy = '');
      await GptWebScreenBg.stop(done);
    }
  }

  /// Tạo lại riêng bài ("text") hoặc riêng ảnh ("image") của bài đang soạn; xong thì cho lấy lại bản cũ.
  Future<void> redo(String what) async {
    final oldText = _editing, oldBy = by == null ? null : {...by!}, oldCur = cur, oldImages = images;
    await runGpt(what, keepRest: true);
    if (!mounted) return;
    final newText = text.text != oldText.post, newImage = !identical(images, oldImages);
    if (!newText && !newImage) return; // huỷ hoặc lỗi: bản cũ còn nguyên
    if (newImage && oldImages.isEmpty) return; // ảnh đầu tiên, không có bản cũ để lấy lại
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 15),
          persist: false,
          content: Text(newText ? 'Đã có bài mới.${images.isEmpty ? '' : ' Ảnh vẫn theo bài cũ, bấm Tạo lại ảnh nếu cần.'}' : 'Đã có ảnh mới.'),
          action: SnackBarAction(
            label: newText ? 'Lấy lại bài cũ' : 'Lấy lại ảnh cũ',
            onPressed: () {
              if (!mounted || busy || gptBusy.isNotEmpty) return;
              setState(() {
                if (newText) {
                  by = oldBy;
                  cur = oldCur;
                  text.text = oldText.post;
                  setComments(oldText.comments);
                } else {
                  images = oldImages;
                }
              });
              saveDraftSoon();
            },
          ),
        ),
      );
  }

  static Future<void> _editMeta(SharedPreferences p, Map change) async {
    Map m = {};
    try {
      m = jsonDecode(p.getString('postDraftMeta') ?? '{}') as Map;
    } catch (_) {}
    await p.setString('postDraftMeta', jsonEncode({...m, ...change}));
  }

  /// Đã rời màn hình khi ChatGPT làm xong: cất bài / ảnh vào nháp, mở lại Đăng bài là thấy.
  Future<void> _stash(String? t, Uint8List? img, [List<PostImage> rest = const []]) async {
    if (t != null) {
      final p = await SharedPreferences.getInstance();
      final r = _readAnswer(t);
      await p.setString('postDraft', r.first.post);
      await _editMeta(p, {
        if (r.first.comments.isNotEmpty) 'comments': r.first.comments.take(maxSocialComments).toList(),
        ..._byMeta(r.by, nets.firstOrNull ?? 'facebook'),
      });
    }
    if (img != null) await writeDraftImages(await _draftDir(), [img, for (final i in rest) i.bytes]);
  }

  /// [needKey]: mở vì bấm tạo bài mà thiếu khoá OpenAI, nói rõ ngay khi mở.
  Future<void> openGptSettings({bool needKey = false}) async {
    final key = TextEditingController(text: gpt.apiKey),
        tm = TextEditingController(text: gpt.textModel),
        im = TextEditingController(text: gpt.imageModel),
        pp = TextEditingController(text: gpt.postPrompt),
        ip = TextEditingController(text: gpt.imagePrompt);
    final cfAcc = TextEditingController(text: gpt.cfAccount), cfTok = TextEditingController(text: gpt.cfToken), agKey = TextEditingController(text: gpt.agnesKey), msKey = TextEditingController(text: gpt.msKey);
    String painterOf(String model) => const {'Agnes': 'agnes', 'ModelScope': 'ms'}[cfPainter(model)] ?? 'cf';
    // Mỗi hãng vẽ ảnh nhớ riêng model đang chọn ở tab của hãng đó.
    final models = {for (final k in const ['cf', 'agnes', 'ms']) k: cfImageModels.where((m) => painterOf(m.$1) == k).toList()};
    final now = cfModel(gpt.cfImageModel), picked = {for (final e in models.entries) e.key: e.value.contains(now) ? now : e.value.first};
    // writer: ai viết bài; painter: ai vẽ ảnh ('' = cùng ChatGPT / OpenAI đang viết bài); tab: đang xem cài đặt của hãng nào, không đổi hãng đang dùng.
    var show = false, writer = gpt.cloudText ? 'cf' : gpt.useApi ? 'api' : gpt.qwen ? 'qwen' : 'gpt', painter = !gpt.cloudImage ? '' : painterOf(now.$1);
    var tab = needKey ? 'api' : painter.isEmpty ? writer : painter;
    const names = {'gpt': 'ChatGPT', 'qwen': 'Qwen', 'api': 'OpenAI', 'cf': 'Cloudflare', 'agnes': 'Agnes', 'ms': 'ModelScope'};
    const noKey = 'Đang chọn OpenAI viết bài nhưng chưa có khoá OpenAI. Dán khoá ở tab OpenAI, hoặc chọn ChatGPT hay Cloudflare viết bài (miễn phí).';
    String? error = needKey ? noKey : null;
    final saved = await bsDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Cài đặt AI'),
          // Lỗi nằm ngoài phần cuộn, ngay trên nút Lưu, để luôn nhìn thấy.
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              spacing: 14,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('writer$writer'),
                        initialValue: writer,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Ai viết bài'),
                        items: [for (final k in const ['gpt', 'qwen', 'api', 'cf']) DropdownMenuItem(value: k, child: Text(names[k]!))],
                        onChanged: (v) => set(() {
                          tab = writer = v!;
                          if (writer == 'cf' && painter.isEmpty) painter = 'cf'; // Cloudflare viết thì ảnh không qua ChatGPT được
                          error = null;
                        }),
                      ),
                    ),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('painter$writer$painter'),
                        initialValue: painter,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Ai vẽ ảnh'),
                        items: [
                          if (writer != 'cf') DropdownMenuItem(value: '', child: Text(names[writer]!)),
                          for (final k in models.keys) DropdownMenuItem(value: k, child: Text(names[k]!)),
                        ],
                        onChanged: (v) => set(() {
                          painter = v!;
                          tab = painter.isEmpty ? writer : painter;
                          error = null;
                        }),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final e in names.entries)
                      Pressable(child: ChoiceChip(label: Text(e.value), labelPadding: const EdgeInsets.symmetric(horizontal: 2), selected: tab == e.key, showCheckmark: false, onSelected: (_) => set(() => tab = e.key))),
                  ],
                ),
                Builder(builder: (_) {
                  final jobs = [if (writer == tab) 'viết bài', if ((painter.isEmpty ? writer : painter) == tab) 'vẽ ảnh'];
                  return Text(
                    jobs.isEmpty ? 'Đang không dùng ${names[tab]}.' : '${names[tab]} đang được chọn để ${jobs.join(' và ')}.',
                    style: TextStyle(fontWeight: FontWeight.w600, color: jobs.isEmpty ? Bs.text2 : Bs.green),
                  );
                }),
                if (tab == 'gpt') ...[
                  const Text(
                    'Dùng tài khoản ChatGPT đăng nhập ngay trong app (miễn phí hoặc Plus, không cần khoá API). '
                    'ChatGPT mở trong app, tự dán lời nhắc và lấy bài + ảnh về. Bản miễn phí bị giới hạn số ảnh mỗi ngày.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  GptAccountsBox(settings: gpt, onChanged: () => refreshAccount().then((_) => set(() {}))),
                ] else if (tab == 'qwen') ...[
                  const Text(
                    'Dùng Qwen Chat (chat.qwen.ai) mở ngay trong app, miễn phí, không cần mã API. Qwen viết bài và vẽ ảnh giống ChatGPT. '
                    'Không đăng nhập vẫn dùng được ở chế độ khách; đăng nhập (nên dùng email; Google có thể chặn đăng nhập trong app) khi Qwen báo hết lượt. '
                    'App gửi lời nhắc và bài viết tới máy chủ của Alibaba.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => GptWebScreen(settings: GptSettings(qwen: true)))),
                      icon: const Icon(Icons.login, size: 18),
                      label: const Text('Mở Qwen để đăng nhập (không bắt buộc)'),
                    ),
                  ),
                ] else if (tab == 'api') ...[
                  const Text(
                    'Dùng khoá API của tài khoản OpenAI (platform.openai.com › API keys, cần nạp tiền). Khoá chỉ lưu trên máy này.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  TextField(
                    controller: key,
                    obscureText: !show,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Khoá API (sk-…)',
                      suffixIcon: IconButton(icon: Icon(show ? Icons.visibility_off : Icons.visibility), onPressed: () => set(() => show = !show)),
                    ),
                  ),
                  TextField(
                    controller: tm,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Mô hình viết bài'),
                  ),
                  TextField(
                    controller: im,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Mô hình tạo ảnh'),
                  ),
                ] else if (tab == 'cf') ...[
                  _imageModelBox(models['cf']!, picked['cf']!, (m) => set(() => picked['cf'] = m)),
                  TextField(controller: cfAcc, autocorrect: false, decoration: const InputDecoration(labelText: 'Account ID')),
                  TextField(
                    controller: cfTok,
                    obscureText: true,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Mã API Cloudflare (token)'),
                  ),
                  const Text(
                    'Lấy mã: mở trang Workers AI, bấm Use REST API, tạo API token rồi chép token và Account ID vào đây. '
                    'Điền ở Studio AI trên máy tính thì app này tự nhận (cùng tài khoản Facebook).',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  _linkButton('Mở trang Workers AI (lấy mã)', 'https://dash.cloudflare.com/?to=/:account/ai/workers-ai'),
                  const Text(
                    'Hết phần miễn phí thì Cloudflare dừng tới 7 giờ sáng hôm sau. Muốn tạo thêm phải tự nâng gói trả phí (5 USD/tháng). '
                    'Model ghi "trả phí" trừ vào tiền nạp trước: mở trang AI Gateway, mục Credits, nạp bằng thẻ (Cloudflare thu thêm 5% khi nạp).',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  _linkButton('Mở trang AI Gateway (nạp tiền)', 'https://dash.cloudflare.com/?to=/:account/ai/ai-gateway'),
                  const Text(
                    'Trừ GPT và Nano Banana, AI chỉ vẽ hình; app tự viết tiêu đề ngắn và số điện thoại (lấy trong Prompt tạo ảnh) lên ảnh.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                ] else if (tab == 'agnes') ...[
                  _imageModelBox(models['agnes']!, picked['agnes']!, (m) => set(() => picked['agnes'] = m)),
                  TextField(
                    controller: agKey,
                    obscureText: true,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Mã API Agnes'),
                  ),
                  const Text(
                    'Lấy mã: mở trang Agnes AI, đăng ký hoặc đăng nhập, vào mục API Key, tạo mã rồi chép ngay (mã chỉ hiện một lần).',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  _linkButton('Mở trang Agnes AI (lấy mã)', 'https://platform.agnes-ai.com'),
                  const Text(
                    'Agnes chỉ vẽ ảnh. Vẫn cần mã ở tab Cloudflare để vẽ thay khi Agnes lỗi. '
                    'Agnes có thể dùng nội dung gửi lên để cải thiện AI của họ; app gửi cả bài viết để ảnh bám sát bài.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                ] else ...[
                  _imageModelBox(models['ms']!, picked['ms']!, (m) => set(() => picked['ms'] = m)),
                  TextField(
                    controller: msKey,
                    obscureText: true,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Mã API ModelScope'),
                  ),
                  const Text(
                    'Lấy mã: đăng nhập modelscope.ai, liên kết tài khoản Alibaba Cloud trong phần cài đặt, rồi mở trang Access Token để tạo và chép mã.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                  _linkButton('Mở trang ModelScope (lấy mã)', 'https://modelscope.ai/my/access/token'),
                  const Text(
                    'ModelScope chỉ vẽ ảnh. Vẫn cần mã ở tab Cloudflare để đặt tiêu đề và vẽ thay khi ModelScope lỗi. App gửi cả bài viết tới máy chủ của Alibaba. '
                    'ModelScope ghi dịch vụ miễn phí này không dành cho mục đích thương mại, nên chỉ hợp để dùng thử.',
                    style: TextStyle(color: Bs.text2, fontSize: 13),
                  ),
                ],
                if (models.containsKey(tab))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const CfLogScreen())),
                      icon: const Icon(Icons.receipt_long, size: 18),
                      label: const Text('Nhật ký: app gửi gì, nhận gì'),
                    ),
                  ),
                TextField(
                  controller: pp,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(labelText: 'Prompt viết bài'),
                ),
                TextField(
                  controller: ip,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(labelText: 'Prompt tạo ảnh'),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => set(() {
                      pp.text = defaultPostPrompt;
                      ip.text = defaultImagePrompt;
                      tm.text = 'gpt-5-mini';
                      im.text = 'gpt-image-2';
                    }),
                    child: const Text('Khôi phục mặc định'),
                  ),
                ),
              ],
            ),
              )),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: Bs.red, fontSize: 13))),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
            FilledButton(
              onPressed: () {
                final cf = writer == 'cf' || painter.isNotEmpty;
                final (where, bad) = writer == 'api' && key.text.trim().isEmpty
                    ? ('api', noKey)
                    : cf && cfConfigError(cfAcc.text, cfTok.text) != null
                    ? ('cf', cfConfigError(cfAcc.text, cfTok.text))
                    : painter == 'agnes'
                    ? ('agnes', agnesKeyError(picked['agnes']!.$1, agKey.text))
                    : painter == 'ms'
                    ? ('ms', msKeyError(picked['ms']!.$1, msKey.text))
                    : ('', null);
                bad == null
                    ? Navigator.pop(c, true)
                    : set(() {
                        tab = where; // mở đúng tab đang thiếu
                        error = bad;
                      });
              },
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final g = GptSettings(cloudText: writer == 'cf', cloudImage: painter.isNotEmpty, cfAccount: cfAcc.text, cfToken: cfTok.text, cfImageModel: (picked[painter] ?? picked['cf']!).$1, agnesKey: agKey.text, msKey: msKey.text, useApi: writer == 'api', qwen: writer == 'qwen', apiKey: key.text.trim(), textModel: tm.text, imageModel: im.text, postPrompt: pp.text, imagePrompt: ip.text);
      await g.save();
      final fresh = await GptSettings.load();
      if (mounted) setState(() => gpt = fresh);
    }
  }

  Widget _linkButton(String label, String url) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      icon: const Icon(Icons.open_in_new, size: 18),
      label: Text(label),
    ),
  );

  Widget _imageModelBox(List<CfImageModel> models, CfImageModel now, ValueChanged<CfImageModel> pick) => DropdownButtonFormField<String>(
    key: ValueKey(models.first.$1),
    initialValue: now.$1,
    isExpanded: true,
    itemHeight: null,
    decoration: InputDecoration(labelText: 'Model vẽ ảnh', helperText: now.$3, helperMaxLines: 3),
    selectedItemBuilder: (_) => [for (final m in models) Text(m.$2)],
    items: [
      for (final m in models)
        DropdownMenuItem(
          value: m.$1,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(m.$3, style: const TextStyle(color: Bs.text2, fontSize: 13)),
              ],
            ),
          ),
        ),
    ],
    onChanged: (v) => pick(cfModel(v ?? '')),
  );

  /// Chỉ cho bài đang soạn (nằm trong nháp): bài mới luôn về đăng thẳng.
  void setViaBs(bool v) {
    setState(() => viaBs = v);
    saveDraftSoon();
  }

  /// Máy chưa cài Meta Business Suite: mời mở CH Play.
  Future<void> bsMissing() async {
    final go = await bsDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Chưa cài Meta Business Suite'),
        content: const Text('Cài app Meta Business Suite để đăng bài với chữ và ảnh điền sẵn.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Đóng')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Mở CH Play')),
        ],
      ),
    );
    if (go == true) {
      final ok = await launchUrl(Uri.parse('market://details?id=$businessSuitePackage'), mode: LaunchMode.externalApplication).catchError((_) => false);
      if (!ok) {
        await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=$businessSuitePackage'), mode: LaunchMode.externalApplication);
      }
    }
  }

  /// Gửi bài + ảnh sang Business Suite: app đó tự hỏi Page (màn "Chọn tài sản"), chọn xong là vào khung soạn bài đủ chữ + ảnh.
  /// Vì vậy không mở Page trước; chỉ nhắc tên Page cần chọn, hiện đè lên màn đó.
  Future<void> openBs() async {
    final t = text.text.trim();
    if (t.isEmpty && image == null) return;
    // Bài nào cũng ghi thêm dòng link nhắn tin; Business Suite còn bật được nút "Gửi tin nhắn" thật trong khung soạn bài.
    final page = session.pages.where((p) => chosen.contains(p.id)).firstOrNull;
    if (page == null) return toast('Chọn Page cần đăng trước.');
    setState(() => busy = true);
    final body = withMessengerLine(page.id, t);
    // Bài sẽ lên từ Business Suite: ghi lại để khi quay lại app tìm bài trên Page rồi bỏ nháp.
    (await SharedPreferences.getInstance()).setString(bsSentKey, jsonEncode({'page': page.id, 'at': DateTime.now().millisecondsSinceEpoch, 'text': t}));
    unawaited(pickPageHint(page).catchError((_) {})); // tắt thông báo thì còn dòng nhắc tên bên dưới
    final r = await shareToBusinessSuite(body, image, hint: '${session.allPages.where((p) => p.name == page.name).length > 1 ? 'Trùng tên, nhìn đúng logo. ' : ''}Chọn Page: ${page.name}');
    if (!mounted) return;
    setState(() => busy = false);
    switch (r) {
      case 'ok':
        final paste = image != null ? 'Nếu ô chữ trống: nhấn giữ › Dán (nội dung đã được chép). Ảnh cũng đã lưu vào Thư viện ảnh, thư mục QuanLyPage.' : 'Nếu ô chữ trống: nhấn giữ › Dán (nội dung đã được chép).';
        toast('Đã mở Business Suite. Chọn Page "${page.name}" rồi hãy Đăng.${button ? ' Nhớ bật nút "Gửi tin nhắn".' : ''} $paste');
      case 'chooser':
        toast('Business Suite không nhận chia sẻ, chọn app để đăng. Nội dung đã được chép.');
      case 'missing':
        await bsMissing();
      default:
        toast('Không mở được Business Suite. Nội dung bài đã được chép.');
    }
  }

  void openPosts({bool scheduled = false}) => Navigator.push(context, MaterialPageRoute(builder: (_) => PostsScreen(scheduled: scheduled)));

  Future<void> chooseTime() async {
    final t = await pickPostTime(context, at, pageIds: chosen);
    if (t == null || !mounted) return;
    setState(() => at = t);
    saveDraftSoon();
  }

  Future<void> post() async {
    if (busy) return;
    final run = Completer<void>();
    _posting = run.future;
    try {
      await _post();
    } finally {
      _posting = null;
      run.complete();
    }
  }

  /// Nội dung sẽ gửi lên [n]. Threads / Instagram: thêm sẵn dòng Zalo để đếm đúng giới hạn chữ; Facebook thì publishPost tự thêm.
  String netText(String n) {
    final t = content(n).post.trim();
    if (n == 'facebook' || t.isEmpty && images.isEmpty) return t;
    // Chung một bài với Threads thì cùng một chữ; Instagram đăng riêng chỉ ghi số.
    return withZaloLine(t, link: n == 'threads' || by == null && extra.contains('threads'));
  }

  Future<void> _post() async {
    // Mỗi Page một lần (danh sách Page có thể lặp một Page).
    final seen = <String>{};
    final pages = session.pages.where((p) => chosen.contains(p.id) && seen.add(p.id)).toList();
    if (pages.isEmpty && extra.isEmpty) return;
    final when = at;
    if (when != null) {
      final err = scheduleTimeError(when);
      if (err != null) return toast(err);
    }
    // Bài + bình luận của từng nơi, chụp trước khi gửi.
    final to = [if (pages.isNotEmpty) 'facebook', ...extra];
    final out = {
      for (final n in to)
        n: (post: netText(n), comments: autoComment ? [for (final c in content(n).comments) if (c.trim().isNotEmpty) c.trim()] : const <String>[]),
    };
    // Threads / Instagram / bình luận: kiểm tra giới hạn từng nơi trước khi đăng gì.
    final bad = to
        .map((n) => checkSocialPost(nets: {n}, text: out[n]!.post, comments: out[n]!.comments, images: [for (final i in images) i.bytes], fbPages: pages.length, at: when))
        .firstWhere((e) => e.isNotEmpty, orElse: () => '');
    if (bad.isNotEmpty) return toast(bad);
    // Bài nhiều ảnh không gắn được nút: hỏi từng bài muốn đăng cách nào.
    if (button && images.length > 1 && pages.isNotEmpty) {
      final lose = [if (pages.length > 1) 'chỉ đăng Page "${pages.first.name}"', if (extra.isNotEmpty) 'không đăng ${extra.map((n) => socialNets[n]).join(', ')}', if (when != null) 'tự đặt lại giờ hẹn'];
      final bs = await bsDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Bài nhiều ảnh không gắn được nút'),
          content: Text(
            '• Đăng thẳng: đủ ${images.length} ảnh, có link Messenger ở cuối bài.\n\n'
            '• Qua Business Suite: tự bật nút "Gửi tin nhắn" nếu Business Suite cho phép. App chỉ điền được chữ và ảnh đầu, các ảnh còn lại thêm trong đó${lose.isEmpty ? '' : '; ${lose.join(', ')}'}.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Qua Business Suite')),
            FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('Đăng thẳng kèm link')),
          ],
        ),
      );
      if (bs == null || !mounted || busy) return;
      if (bs) {
        chosen.retainAll({pages.first.id});
        setViaBs(true);
        return openBs();
      }
    }
    // Đăng lên nhiều Page là việc công khai, không tự gỡ được: hỏi lại một lần.
    if (pages.length > 1) {
      final go = await bsDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${when == null ? 'Đăng' : 'Hẹn đăng'} lên ${pages.length} Page?'),
          content: Text([if (when != null) 'Giờ đăng: ${fmtWhen(when)}\n', ...pages.map((p) => '• ${p.name}')].join('\n')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(when == null ? 'Đăng' : 'Hẹn giờ')),
          ],
        ),
      );
      if (go != true || !mounted || busy) return;
    }
    final sent = text.text;
    setState(() => busy = true);
    final results = <({String id, String line})>[], done = <String, String>{}; // Page đã đăng → mã bài
    // Đơn tự lên chạy nền, không bắt hộp "Đã đăng bài" chờ Baostar: mã Page → dòng báo.
    const waiting = '🚀 Đang tự lên đơn…';
    final autos = <FbPage, Future<void>>{}, autoText = ValueNotifier<Map<String, String>>({});
    String report() => [
      for (final r in results) ...[r.line, if (autoText.value[r.id] case final t? when t.isNotEmpty) '   $t'],
    ].join('\n');
    final own = await AutoOwnStore.load();
    // Hộp kết quả đã đóng (hoặc chưa kịp hiện) mà đơn lỗi sau đó: báo bằng thông báo. [shown]: các đơn đã báo trong hộp.
    void alertLate({Set<String> shown = const {}}) {
      for (final MapEntry(key: p, value: f) in autos.entries) {
        if (shown.contains(p.id)) continue;
        f.then((_) async {
          final t = autoText.value[p.id]!;
          if (t.startsWith('⚠️')) await plainAlert('Bài đã đăng, chưa lên được đơn', '${p.name}\n$t', channel: 'postRemind', channelName: 'Nhắc lên bài');
        }).catchError((_) {});
      }
    }

    final nets = {...extra}, netNames = nets.map((n) => socialNets[n]).join(', ');
    final task = AppTask('post', '${when == null ? 'Đăng' : 'Hẹn'} bài lên ${pages.isEmpty ? netNames : '${pages.length} Page'}', pages.length + nets.length);
    for (final (i, p) in pages.indexed) {
      task.update(note: 'Đang gửi: ${p.name}');
      if (pages.length > 1 && mounted) setState(() => step = ' ${i + 1}/${pages.length}');
      // Hộp thoại xác nhận / các Page trước có thể làm giờ hẹn không còn hợp lệ (dưới 10 phút): kiểm lại trước mỗi Page.
      final late = when == null ? null : scheduleTimeError(when);
      if (late != null) {
        results.add((id: p.id, line: '❌ ${p.name}: $late'));
        task.update(fail: task.fail + 1);
        continue;
      }
      try {
        final body = out['facebook']!.post, cm = out['facebook']!.comments;
        done[p.id] = images.length > 1
            ? await guardDuplicate(p, body, when, () => publishMultiPhotoPost(p, withMessengerLine(p.id, body), images, at: when))
            : await publishPost(p, body, image: image, filename: imageName, button: button, at: when);
        final note = images.length <= 1 ? buttonNote : '';
        // Page bật tự lên đơn (Menu › Tài sản của tôi): tạo / hẹn đơn Baostar cho bài vừa đăng.
        final o = own[p.id];
        if (o != null && o.on && o.ready && done[p.id]!.isNotEmpty) {
          autoText.value = {...autoText.value, p.id: waiting};
          autos[p] = autoOrderNewPost(p, done[p.id]!, when).then((t) => autoText.value = {...autoText.value, p.id: t});
        }
        task.update(ok: task.ok + 1);
        final cmNote = cm.isEmpty ? '' : await fbComments(p, done[p.id]!, cm, when);
        results.add((id: p.id, line: '✅ ${p.name}${note.isNotEmpty ? '\n   ⚠️ $note' : ''}${cmNote.isNotEmpty ? '\n   $cmNote' : ''}'));
        unawaited(ActivityLog.add(when == null ? 'post' : 'schedule', p.name, activityPostText(body, images.length, when)));
      } catch (e) {
        results.add((id: p.id, line: '❌ ${p.name}: ${postError(e)}'));
        task.update(fail: task.fail + 1);
      }
    }
    // Threads / Instagram: máy chủ đăng (và bình luận khi bài lên, kể cả bài hẹn giờ).
    var extraFails = 0, sending = false;
    final netsDone = <String>{}; // đã gửi (hoặc có thể đã gửi): bấm lại không đăng lần nữa
    // Bài riêng thì gửi từng nơi, mỗi nơi tải ảnh riêng: máy chủ xoá ảnh ngay khi nơi đầu đăng xong.
    for (final group in by == null ? [if (nets.isNotEmpty) nets.toList()] : [for (final n in nets) [n]]) {
      final names = group.map((n) => socialNets[n]).join(', ');
      sending = false;
      task.update(note: 'Đang gửi: $names');
      try {
        final tok = session.token ?? '', media = [for (final i in images) await uploadSocialImage(tok, i)];
        sending = true;
        final r = await server('social_post', {
          'userToken': tok,
          'providers': group,
          'text': out[group.first]!.post,
          'media': media,
          'kind': 'feed',
          'at': when?.toUtc().toIso8601String() ?? '',
          'comments': out[group.first]!.comments,
        }, timeout: const Duration(seconds: 90));
        for (final x in (r['posts'] as List? ?? []).whereType<Map>()) {
          final name = socialNets[x['provider']] ?? '${x['provider']}';
          if (x['status'] == 'error') {
            extraFails++;
            task.update(fail: task.fail + 1);
            results.add((id: '${x['provider']}', line: '❌ $name: ${x['error']}'));
            continue;
          }
          netsDone.add('${x['provider']}');
          task.update(ok: task.ok + 1);
          final cs = '${x['comment_state'] ?? ''}';
          results.add((
            id: '${x['provider']}',
            line: '✅ $name${cs == 'done' ? ', đã bình luận' : cs == 'pending' ? ', bình luận lên ngay sau bài' : cs == 'error' ? '\n   ⚠️ Bình luận lỗi: ${x['comment_error']}' : ''}',
          ));
        }
      } catch (e) {
        extraFails++;
        task.update(fail: task.fail + group.length);
        final lost = sending && e is! ApiError && isNetworkError(e);
        if (lost) netsDone.addAll(group);
        results.add((id: group.first, line: '❌ $names: ${lost ? 'mất kết nối lúc gửi, bài có thể đã lên. Kiểm tra trên $names, chưa có thì chọn lại rồi đăng.' : friendlyError(e)}'));
      }
    }
    task.end(results.where((r) => r.line.startsWith('❌')).map((r) => r.line.substring(2)).firstOrNull);
    if (mounted && pages.length <= 1) task.close(); // hộp kết quả hiện ngay trên màn này
    if (!mounted) {
      // Rời màn khi đang đăng: báo kết quả bằng thông báo, và bỏ nháp đã đăng xong (không thì mở lại tưởng chưa đăng, bấm ra 2 bài).
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getString('postDraft') ?? '') == sent) {
        if (done.length == pages.length && extraFails == 0) {
          await prefs.remove('postDraft');
          await _editMeta(prefs, {'comments': const [], 'at': null, 'by': null});
          await writeDraftImages(await _draftDir(), const []);
        } else {
          // Còn nơi lỗi: nháp chỉ giữ nơi chưa đăng, mở lại bấm Đăng không ra 2 bài ở nơi đã lên.
          await _editMeta(prefs, {'pages': [for (final p in pages) if (!done.containsKey(p.id)) p.id]});
          await prefs.setStringList('postExtraNets', nets.difference(netsDone).toList());
        }
      }
      await Future.wait(autos.values);
      await plainAlert(
        pages.isEmpty ? '${when == null ? 'Đăng' : 'Hẹn'} bài lên $netNames' : '${when == null ? 'Đăng' : 'Hẹn'} xong ${done.length}/${pages.length} Page',
        report(),
        channel: 'postRemind',
        channelName: 'Nhắc lên bài',
      ).catchError((_) {});
      return;
    }
    final ok = done.length, left = ok < pages.length || extraFails > 0;
    setState(() {
      busy = false;
      step = '';
      // Đăng lỗi một phần: bỏ chọn các nơi đã đăng (Page, Threads, Instagram), bấm Đăng lại chỉ đăng nơi lỗi (không đăng trùng).
      if (left) {
        chosen.removeAll(done.keys);
        extra.removeAll(netsDone);
      } else {
        at = null;
      }
    });
    // Nhớ luôn nơi vừa bỏ chọn: mở lại màn Đăng bài không tự chọn lại Threads / Instagram đã lên rồi đăng lần hai.
    if (left) await saveSocialChoice();
    await (left ? saveDraft() : clearDraft());
    if (!mounted) return alertLate();
    final firstId = done.values.firstWhere((id) => id.isNotEmpty, orElse: () => '');
    await bsDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          !left
              ? (when == null ? 'Đã đăng bài' : 'Đã hẹn giờ ${fmtWhen(when)}')
              : pages.isEmpty
              ? 'Có nơi chưa đăng được'
              : '${when == null ? 'Đăng' : 'Hẹn'} xong $ok/${pages.length} Page',
        ),
        content: ValueListenableBuilder(
          valueListenable: autoText,
          builder: (_, _, _) => Text(
            [report(), if (left && (ok > 0 || netsDone.isNotEmpty) && (chosen.isNotEmpty || extra.isNotEmpty)) '\nChỉ còn chọn nơi lỗi: bấm ${when == null ? 'Đăng ngay' : 'Hẹn đăng'} để thử lại.'].join('\n'),
          ),
        ),
        actions: [
          if (ok > 0 && when != null)
            TextButton(
              onPressed: () {
                Navigator.pop(c);
                openPosts(scheduled: true);
              },
              child: const Text('Xem bài đã lên lịch'),
            ),
          if (firstId.isNotEmpty && when == null) TextButton(onPressed: () => openInFacebook(postLink(firstId)), child: const Text('Xem bài')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng')),
        ],
      ),
    );
    alertLate(shown: {for (final e in autoText.value.entries) if (e.value != waiting) e.key});
  }

  /// Bình luận nối tiếp dưới bài Facebook: đăng ngay thì bình luận luôn; hẹn giờ thì máy chủ bình luận khi bài lên.
  Future<String> fbComments(FbPage p, String postId, List<String> cm, DateTime? when) async {
    if (postId.isEmpty) {
      await keepComments(p.id, postId, cm);
      return '⚠️ Facebook không trả mã bài nên chưa bình luận. Bình luận được giữ ở đầu màn Đăng bài';
    }
    if (when != null) {
      try {
        await server('fb_comment_later', {'userToken': session.token ?? '', 'pageId': p.id, 'postId': postId, 'at': when.toUtc().toIso8601String(), 'comments': cm});
        return '💬 Bình luận sẽ lên khi bài lên';
      } catch (e) {
        await keepComments(p.id, postId, cm, when);
        return '⚠️ Máy chủ chưa nhận bình luận: ${friendlyError(e)}. Bấm Gửi lại ở đầu màn Đăng bài';
      }
    }
    var n = 0;
    try {
      for (final m in cm) {
        await fbPost('/$postId/comments', p.token, {'message': m});
        n++;
      }
      return '💬 Đã bình luận $n phần';
    } catch (e) {
      await keepComments(p.id, postId, cm.sublist(n));
      return '⚠️ Bình luận ${n + 1} lỗi: ${friendlyError(e)}. Bấm Gửi lại ở đầu màn Đăng bài';
    }
  }

  // Bình luận Facebook chưa gửi được dù bài đã lên: lưu trên máy, gửi lại riêng phần này (không đăng lại bài).
  static const cmLeftKey = 'postCmLeft';
  List<Map> cmLeft = [];

  Future<void> loadCmLeft() async {
    final p = await SharedPreferences.getInstance();
    if (mounted) setState(() => cmLeft = [for (final s in p.getStringList(cmLeftKey) ?? const <String>[]) jsonDecode(s) as Map]);
  }

  Future<void> keepComments(String pageId, String postId, List<String> cm, [DateTime? when]) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(cmLeftKey, [...?p.getStringList(cmLeftKey), jsonEncode({'page': pageId, 'post': postId, 'at': when?.millisecondsSinceEpoch, 'comments': cm})]);
    await loadCmLeft();
  }

  Future<void> dropCmLeft(Map m) async {
    final p = await SharedPreferences.getInstance(), s = jsonEncode(m);
    await p.setStringList(cmLeftKey, [...?p.getStringList(cmLeftKey)]..remove(s));
    await loadCmLeft();
  }

  Future<void> resendComments(FbPage page, Map m) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final at = m['at'] is int ? DateTime.fromMillisecondsSinceEpoch(m['at'] as int) : null;
      final note = await fbComments(page, '${m['post']}', [for (final c in m['comments'] as List) '$c'], at != null && at.isAfter(DateTime.now()) ? at : null);
      await dropCmLeft(m); // phần vẫn lỗi đã được fbComments cất lại thành mục mới
      if (mounted) toast(note);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget cmLeftCard(FbPage page, Map m, bool lock) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: BsGroup(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      children: [
        Text('Bình luận chưa gửi · ${page.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        SelectableText((m['comments'] as List).join('\n\n'), maxLines: 6),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: lock ? null : () => dropCmLeft(m), child: const Text('Bỏ')),
            if ('${m['post']}'.isNotEmpty) ...[
              TextButton(onPressed: () => openInFacebook(postLink('${m['post']}')), child: const Text('Xem bài')),
              FilledButton(onPressed: lock ? null : () => resendComments(page, m), child: const Text('Gửi lại')),
            ],
          ],
        ),
      ],
    ),
  );

  /// Nơi đăng gọn trên một hàng: chạm Facebook để chọn Page; Threads / Instagram bật tắt, chưa kết nối thì chạm để kết nối.
  Widget placeRow(bool lock) {
    final sel = session.pages.where((p) => chosen.contains(p.id)).toList();
    BorderSide edge(bool on) => on ? const BorderSide(color: Bs.blue) : BorderSide.none; // nền chọn nhạt, thêm viền cho dễ thấy
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        FilterChip(
          tooltip: 'Chọn Page Facebook',
          visualDensity: VisualDensity.compact,
          side: edge(sel.isNotEmpty),
          selected: sel.isNotEmpty,
          showCheckmark: false, // logo thay dấu tích; đang chọn = viền + nền xanh
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const NetLogo('facebook'),
              const SizedBox(width: 6),
              if (sel.isNotEmpty) ...[pageAvatars(sel, r: 11), const SizedBox(width: 6)],
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: Text(
                    sel.isEmpty
                        ? 'Chọn Page'
                        : sel.length == 1
                        ? sel.first.name
                        : '${sel.length} Page',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
          onSelected: lock ? null : (_) => pickPages(),
        ),
        for (final n in ['threads', 'instagram'])
          !socialLoaded || socialOn(n)
              ? FilterChip(
                  visualDensity: VisualDensity.compact,
                  side: edge(!viaBs && extra.contains(n)),
                  showCheckmark: false,
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NetLogo(n),
                      const SizedBox(width: 6),
                      Text(socialNets[n]!),
                      if (!viaBs && extra.contains(n)) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.check, size: 16, color: Bs.blue)),
                    ],
                  ),
                  selected: !viaBs && extra.contains(n),
                  onSelected: lock ? null : (_) => tapNet(n),
                )
              : ActionChip(visualDensity: VisualDensity.compact, avatar: NetLogo(n), label: Text('Nối ${socialNets[n]}'), onPressed: lock ? null : () => tapNet(n)),
      ],
    );
  }

  /// Chọn đang sửa bài của nơi nào (đăng từ 2 nơi trở lên).
  Widget netTabs(bool lock) => Wrap(
    spacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: by == null
        ? [
            const Text('Mọi nơi đang dùng chung một bài.', style: TextStyle(color: Bs.text2, fontSize: 13)),
            TextButton(
              onPressed: lock
                  ? null
                  : () {
                      setState(splitNets);
                      saveDraftSoon();
                    },
              child: const Text('Viết riêng từng nơi'),
            ),
          ]
        : [
            for (final n in nets)
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: Text('Bài ${socialNets[n]}'),
                selected: n == cur,
                onSelected: lock ? null : (_) => setState(() => showNet(n)),
              ),
            TextButton(onPressed: lock ? null : mergeNets, child: const Text('Dùng chung một bài')),
          ],
  );

  Future<void> mergeNets() async {
    final ok = await bsDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Dùng chung một bài?'),
        content: Text('Bài và bình luận của ${socialNets[cur]} sẽ dùng cho mọi nơi. Bài riêng của các nơi khác sẽ mất.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Dùng chung')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => by = null);
    saveDraftSoon();
  }

  /// Các phần bình luận nối tiếp (như chuỗi Threads: bài chính là 1/n).
  Widget commentFields(bool lock) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < comments.length; i++)
          Row(
            children: [
              Text('${i + 2}/${comments.length + 1}', style: const TextStyle(fontSize: 12, color: Bs.text2)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: comments[i],
                  onChanged: (_) => saveDraftSoon(),
                  enabled: !lock,
                  minLines: 1,
                  maxLines: 5,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: i == 0 ? 'Bình luận: tiêu đề ngắn + link…' : 'Phần nối tiếp…',
                  ),
                ),
              ),
              if (comments.length > 1)
                IconButton(icon: const Icon(Icons.close, size: 18), tooltip: 'Bỏ phần ${i + 2}', onPressed: lock ? null : () {
                  setState(() => comments.removeAt(i).dispose());
                  saveDraftSoon();
                }),
            ],
          ),
        if (comments.length < maxSocialComments)
          TextButton.icon(onPressed: lock ? null : () => setState(() => comments.add(TextEditingController())), icon: const Icon(Icons.add, size: 18), label: const Text('Thêm phần nối tiếp')),
      ],
    ),
  );

  /// Thanh tiến trình: "Bài + ảnh" chia đôi (viết bài nửa đầu, vẽ ảnh nửa sau).
  Widget gptProgress() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TimedProgress(
      key: ValueKey(gptBusy),
      from: gptBusy == 'image' && gptWhat == 'both' ? 0.5 : 0,
      to: gptWhat == 'both' && gptBusy != 'image' ? 0.5 : 1,
      typical: gptBusy == 'image' ? const Duration(seconds: 60) : const Duration(seconds: 20),
      label: gptBusy == 'image' ? (gpt.cloudImage ? 'Đang vẽ ảnh (có thể tới 2 phút)…' : '${gpt.webName} đang vẽ ảnh (thường 30 giây – 2 phút)…') : '${gpt.cloudText ? 'Cloudflare' : gpt.webName} đang viết bài…',
    ),
  );

  /// Ô ý tưởng + nút to để ChatGPT viết bài và vẽ ảnh.
  List<Widget> ideaBox(bool lock) => [
    PromoPicker(promo, lock: lock),
    TextField(
      controller: topic,
      enabled: !lock,
      minLines: 1,
      maxLines: 3,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        hintText: 'Bạn muốn đăng gì? Chủ đề hoặc dán link',
        helperText: gpt.cloudText
            ? 'Cloudflare viết bài · ${cfPainter(gpt.cfImageModel)} vẽ ảnh'
            : gpt.useApi
            ? 'OpenAI: dùng khoá API'
            : gpt.qwen
            ? 'Qwen viết bài · ${gpt.cloudImage ? cfPainter(gpt.cfImageModel) : 'Qwen'} vẽ ảnh'
            : gptAccount.isEmpty
            ? 'ChatGPT: chưa đăng nhập'
            : 'ChatGPT: $gptAccount',
        suffixIcon: IconButton(tooltip: 'Cài đặt AI', onPressed: lock ? null : openGptSettings, icon: const Icon(Icons.settings_outlined)),
      ),
    ),
    const SizedBox(height: 8),
    FilledButton.icon(
      onPressed: lock ? null : () => runGpt('both'),
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      icon: const Icon(Icons.auto_awesome),
      label: Text(gptBusy.isEmpty ? 'Viết bài + ảnh bằng AI' : 'AI đang làm…'),
    ),
    if (gptBusy.isEmpty)
      Row(
        children: [
          Expanded(child: TextButton.icon(onPressed: lock ? null : () => runGpt('text'), icon: const Icon(Icons.edit_note, size: 20), label: const Text('Chỉ viết bài'))),
          Expanded(child: TextButton.icon(onPressed: lock ? null : () => runGpt('image'), icon: const Icon(Icons.image_outlined, size: 20), label: const Text('Chỉ tạo ảnh'))),
        ],
      )
    else
      gptProgress(),
    const CfLivePanel(),
  ];

  /// Bảng chọn Page (như "Chọn Fanpage" bản PC). Business Suite: chọn một Page; Đăng từ app: chọn nhiều Page.
  Future<void> pickPages() async {
    final picked = await showPagePicker(context, pages: session.pages, initial: chosen, single: viaBs, title: viaBs ? 'Chọn Page đăng bài' : 'Đăng lên Page');
    if (!mounted || picked == null) return;
    setState(() {
      chosen
        ..clear()
        ..addAll(picked);
    });
    saveDraftSoon();
  }

  /// Hàng ảnh nhỏ: chạm để xem lớn, mỗi ảnh có nút bỏ, ô cuối để thêm ảnh.
  Widget imageStrip(bool lock) => images.isEmpty
      ? OutlinedButton.icon(onPressed: lock ? null : pick, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('Thêm ảnh'))
      : SizedBox(
          height: 96,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (i, img) in images.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Stack(
                    children: [
                      Pressable(
                        child: GestureDetector(
                          onTap: () => bsDialog(
                            context: context,
                            builder: (c) => Dialog(
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(onTap: () => Navigator.pop(c), child: Image.memory(img.bytes, fit: BoxFit.contain)),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: Bs.radius,
                            child: Image.memory(img.bytes, width: 96, height: 96, fit: BoxFit.cover, cacheWidth: 288, semanticLabel: 'Ảnh ${i + 1}, chạm để xem lớn'),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        child: IconButton.filledTonal(
                          tooltip: 'Bỏ ảnh này',
                          visualDensity: VisualDensity.compact,
                          iconSize: 16,
                          onPressed: lock ? null : () => removeImage(i),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ],
                  ),
                ),
              if (images.length < maxPostImages)
                OutlinedButton(
                  onPressed: lock ? null : pick,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [const Icon(Icons.add_photo_alternate_outlined), Text('${images.length}/$maxPostImages')],
                  ),
                ),
            ],
          ),
        );

  /// Các công tắc ít đổi, gom một khối dưới bài.
  Widget options(bool lock) => BsGroup(
    margin: EdgeInsets.zero,
    children: [
      if (!viaBs)
        SwitchListTile(
          value: autoComment,
          onChanged: lock
              ? null
              : (v) {
                  setState(() => autoComment = v);
                  saveSocialChoice();
                },
          title: const Text('Tự bình luận sau khi đăng'),
          subtitle: const Text('AI viết riêng bình luận cho từng nơi đăng'),
        ),
      if (!viaBs && autoComment) commentFields(lock),
      SwitchListTile(
        value: button,
        onChanged: lock
            ? null
            : (v) {
                setState(() => button = v);
                saveDraftSoon();
              },
        title: const Text('Gắn nút "Gửi tin nhắn"'),
        subtitle: Text(
          !button
              ? 'Đang tắt: bài Facebook vẫn có link m.me của Page ở cuối'
              : viaBs
              // Chia sẻ sang Business Suite chỉ điền được chữ + ảnh, không bật hộ nút được.
              ? 'Thêm link m.me cuối bài. Muốn có nút thật: bật "Gửi tin nhắn" trong Business Suite'
              : image == null
              ? 'Thêm link m.me cuối bài và nút "Gửi tin nhắn"'
              : images.length > 1
              ? 'Bài nhiều ảnh không gắn được nút: bấm Đăng, app hỏi muốn đăng cách nào'
              : 'Bài một ảnh gắn nút qua tài khoản quảng cáo. Không được thì thêm link m.me cuối bài',
        ),
      ),
      ZaloTile(enabled: !lock, onChanged: () => setState(() {})),
      SwitchListTile(
        value: viaBs,
        onChanged: lock
            ? null
            : (v) {
                if (v && chosen.length > 1) setState(() => chosen.retainAll({chosen.first}));
                setViaBs(v);
              },
        title: const Text('Đăng qua Business Suite'),
        subtitle: Text(viaBs ? 'Bấm Điền bài, chọn Page trong Business Suite là có sẵn chữ và ảnh, rồi bấm Đăng' : 'Chỉ đăng Facebook: soạn ở đây, bấm đăng trong app Business Suite'),
      ),
    ],
  );

  /// Thanh đăng luôn ở đáy màn: hẹn giờ + đăng, không phải cuộn tìm nút. Dòng trên nút nói rõ còn thiếu gì.
  Widget postBar(bool lock) {
    final hasContent = image != null || (viaBs || nets.isEmpty ? text.text.trim().isNotEmpty : nets.any((n) => content(n).post.trim().isNotEmpty)), places = chosen.length + extra.length;
    final can = !lock && hasContent && (viaBs ? chosen.isNotEmpty : places > 0);
    final note = busy && button && !viaBs
        ? 'Facebook cần 10–60 giây để gắn nút Gửi tin nhắn. Bạn cứ qua mục khác, đăng xong app sẽ báo.'
        : lock || can
        ? ''
        : (viaBs ? chosen.isEmpty : places == 0)
        ? 'Chọn nơi đăng${hasContent ? '' : ' và nhập nội dung'} trước.'
        : 'Nhập nội dung hoặc thêm ảnh để đăng.';
    const small = TextStyle(color: Bs.text2, fontSize: 13);
    const spinner = SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
    return Material(
      color: Bs.surface,
      shape: const Border(top: BorderSide(color: Bs.divider)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(note, textAlign: TextAlign.center, style: small)),
              if (at != null && !viaBs)
                Row(
                  children: [
                    Expanded(child: Text('Tự đăng lúc ${fmtWhen(at!)}, kể cả khi tắt điện thoại.', style: small)),
                    TextButton(
                      onPressed: lock
                          ? null
                          : () {
                              setState(() => at = null);
                              saveDraftSoon();
                            },
                      child: const Text('Bỏ hẹn'),
                    ),
                  ],
                ),
              Row(
                children: viaBs
                    ? [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: can ? openBs : null,
                            icon: busy ? spinner : const Icon(Icons.open_in_new, size: 18),
                            label: const Text('Điền bài vào Business Suite', maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ]
                    : [
                        OutlinedButton.icon(
                          onPressed: lock ? null : chooseTime,
                          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
                          icon: const Icon(Icons.schedule, size: 18),
                          label: Text(at == null ? 'Hẹn giờ' : 'Đổi giờ'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: can ? post : null,
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                            icon: busy ? spinner : Icon(at == null ? Icons.send_rounded : Icons.schedule_send_outlined, size: 18),
                            label: Text(
                              busy ? (at == null ? 'Đang đăng$step…' : 'Đang hẹn$step…') : '${at == null ? 'Đăng ngay' : 'Hẹn đăng'}${places > 1 ? ' · $places nơi' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lock = busy || gptBusy.isNotEmpty, to = nets;
    // Nơi đang sửa vừa bị bỏ chọn: mở bài của nơi còn lại.
    if (by != null && to.isNotEmpty && !to.contains(cur)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && nets.isNotEmpty && !nets.contains(cur)) setState(() => showNet(nets.first));
      });
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Đăng bài'),
        actions: [
          IconButton(
            tooltip: 'Tạo nhiều bài cho nhiều Page',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BulkPostScreen())),
            icon: const Icon(Icons.library_add_outlined),
          ),
          IconButton(tooltip: 'Bài đã đăng / đã lên lịch', onPressed: () => openPosts(), icon: const Icon(Icons.view_list_outlined)),
        ],
      ),
      bottomNavigationBar: postBar(lock),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          for (final m in cmLeft)
            if (session.pageById('${m['page']}') case final p?) cmLeftCard(p, m, lock),
          ...ideaBox(lock),
          const SizedBox(height: 4),
          placeRow(lock),
          if (to.length > 1) netTabs(lock),
          const SizedBox(height: 8),
          TextField(
            controller: text,
            minLines: 6,
            maxLines: 14,
            enabled: !lock,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Nội dung bài (AI điền vào đây, sửa thoải mái)',
              helperText: viaBs || extra.isEmpty ? null : extra.map((n) => '${socialNets[n]} ${netText(n).length}/${socialTextLimit[n]}').join(' · '),
            ),
          ),
          const SizedBox(height: 8),
          imageStrip(lock),
          if (gptBusy.isNotEmpty)
            gptProgress() // đang cuộn ở dưới vẫn thấy AI đang làm
          else if (text.text.trim().isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(onPressed: lock ? null : () => redo('text'), icon: const Icon(Icons.refresh, size: 20), label: const Text('Tạo lại bài')),
                TextButton.icon(
                  onPressed: lock ? null : () => redo('image'),
                  icon: const Icon(Icons.image_outlined, size: 20),
                  label: Text(images.isEmpty ? 'Tạo ảnh cho bài' : images.length > 1 ? 'Tạo lại ảnh đầu' : 'Tạo lại ảnh'),
                ),
              ],
            ),
          if (viaBs && images.length > 1)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Business Suite chỉ nhận ảnh đầu tiên, các ảnh còn lại thêm trong Business Suite.', style: TextStyle(color: Bs.amberDark, fontSize: 13)),
            ),
          const SizedBox(height: 12),
          options(lock),
        ],
      ),
    );
  }
}

/// Ảnh đại diện các Page đang chọn, xếp chồng (tối đa 3).
Widget pageAvatars(List<FbPage> sel, {double r = 14}) => SizedBox(
  width: r * (1 + sel.length.clamp(1, 3)),
  height: r * 2,
  child: Stack(
    children: [
      for (var i = 0; i < sel.length && i < 3; i++)
        Positioned(
          left: r * i,
          child: CircleAvatar(radius: r, backgroundColor: Colors.white, child: avatar(sel[i].picture, sel[i].name, r: r - 1)),
        ),
    ],
  ),
);

/// Ô chọn Page (ảnh chồng + tên / số Page), bấm mở [showPagePicker]. Dùng ở Tạo nhiều bài.
class PageSelectField extends StatelessWidget {
  const PageSelectField({super.key, required this.selected, this.onTap});
  final List<FbPage> selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final sel = selected;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: InputDecorator(
        decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
        child: Row(
          children: [
            if (sel.isEmpty)
              const CircleAvatar(radius: 14, child: Icon(Icons.flag_outlined, size: 16))
            else
              pageAvatars(sel),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sel.isEmpty
                        ? 'Chọn Page'
                        : sel.length == 1
                        ? sel.first.name
                        : '${sel.length} Page: ${sel.map((p) => p.name).join(', ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, color: sel.isEmpty ? Bs.text2 : null),
                  ),
                  if (sel.length == 1) Text('ID ${sel.first.id}', style: const TextStyle(color: Bs.text2, fontSize: 12)),
                ],
              ),
            ),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }
}

/// Bảng chọn Page: ô tìm theo tên / ID, mỗi dòng có ảnh, tên, ID. [single]: bấm một Page là xong.
/// Trả các Page đã chọn, null nếu huỷ (chọn một Page mà đóng bảng).
Future<Set<String>?> showPagePicker(
  BuildContext context, {
  required List<FbPage> pages,
  required Set<String> initial,
  bool single = false,
  String title = 'Chọn Page',
}) async {
  final q = TextEditingController();
  final picked = {...initial};
  String fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[àáạảãâầấậẩẫăằắặẳẵ]'), 'a')
      .replaceAll(RegExp('[èéẹẻẽêềếệểễ]'), 'e')
      .replaceAll(RegExp('[ìíịỉĩ]'), 'i')
      .replaceAll(RegExp('[òóọỏõôồốộổỗơờớợởỡ]'), 'o')
      .replaceAll(RegExp('[ùúụủũưừứựửữ]'), 'u')
      .replaceAll(RegExp('[ỳýỵỷỹ]'), 'y')
      .replaceAll('đ', 'd');
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        final list = pages.where((p) => fold('${p.name} ${p.id}').contains(fold(q.text.trim()))).toList();
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(c).size.height * 0.75,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      ),
                      if (!single) FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(picked.isEmpty ? 'Xong' : 'Chọn ${picked.length} Page')),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: q,
                    onChanged: (_) => set(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Tìm tên hoặc ID Page…',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                if (single)
                  const SizedBox(height: 6)
                else
                  Padding(
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text('Đã chọn ${picked.length}/${pages.length}', style: const TextStyle(color: Bs.text2, fontSize: 13))),
                        // Áp cho các Page đang hiện (đang tìm thì chỉ các Page tìm thấy).
                        if (list.isNotEmpty)
                          TextButton(
                            onPressed: () => set(() => list.every((p) => picked.contains(p.id)) ? picked.removeAll(list.map((p) => p.id)) : picked.addAll(list.map((p) => p.id))),
                            child: Text(list.every((p) => picked.contains(p.id)) ? 'Bỏ hết' : 'Chọn tất cả'),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: list.isEmpty
                      ? const Center(
                          child: Text('Không tìm thấy Page phù hợp.', style: TextStyle(color: Bs.text2)),
                        )
                      : ListView.builder(
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final p = list[i], on = picked.contains(p.id);
                            return ListTile(
                              dense: true,
                              leading: avatar(p.picture, p.name, r: 18),
                              title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('ID ${p.id}', style: const TextStyle(fontSize: 12)),
                              trailing: single
                                  ? (on ? Icon(Icons.check_circle, color: Theme.of(c).colorScheme.primary) : null)
                                  : Checkbox(value: on, onChanged: (_) => set(() => on ? picked.remove(p.id) : picked.add(p.id))),
                              selected: on,
                              onTap: () {
                                if (single) {
                                  picked
                                    ..clear()
                                    ..add(p.id);
                                  Navigator.pop(c, true);
                                } else {
                                  set(() => on ? picked.remove(p.id) : picked.add(p.id));
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  // Chọn nhiều Page: vuốt đóng bảng cũng giữ các Page đã tích.
  if (single && done != true) return null;
  return picked;
}
