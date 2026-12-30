// Cài đặt bot máy chủ (giống tab Tự động trên PC): bật/tắt, câu trả lời theo từ khoá, menu Messenger, tin nhắn nhanh.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'activity.dart' show cutText;
import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'inbox.dart';
import 'main.dart';
import 'theme.dart';
import 'testsend.dart';

Future<Map<String, dynamic>> botSettings([Map<String, dynamic> body = const {}]) => server('bot_settings', {'userToken': session.token, ...body});

/// Từ khoá mẫu cho shop dịch vụ, chạy 5 kịch bản mẫu (tìm theo tên). Kịch bản nào thiếu thì gửi câu trả lời chữ.
/// Ưu tiên cao xét trước: "đã chuyển khoản" phải thắng "chuyển khoản", "bảo hành" thắng "giá".
List<Map<String, dynamic>>? sampleRules(List<Map> flows) {
  String? id(String name) => flows.where((f) => f['name'] == name).map((f) => '${f['id']}').firstOrNull;
  final start = id('Chào & chọn dịch vụ'), price = id('Bảng giá theo nền tảng');
  if (start == null || price == null) return null;
  Map<String, dynamic> rule(String name, int priority, List<String> keys, String reply, [String? flow]) => {
    'name': name,
    'keywords': keys,
    'match': 'contains',
    'reply': reply,
    'priority': priority,
    'enabled': true,
    if (flow != null) 'flow_id': flow,
  };
  return [
    rule('Khách báo đã chuyển khoản', 6, [
      'đã chuyển',
      'đã ck',
      'ck rồi',
      'chuyển rồi',
      'chuyển khoản rồi',
      'đã gửi tiền',
    ], 'Shop cảm ơn mình ạ ❤️ Tiền về đúng mã DV… là đơn tự chạy, xong shop báo mình liền. Nếu quên ghi mã thì mình gửi shop ảnh chụp giao dịch nhé.'),
    rule(
      'Hỏi cách chuyển khoản',
      5,
      ['chuyển khoản', 'stk', 'số tài khoản', 'thanh toán', 'mã qr'],
      'Dạ mình chuyển khoản theo QR trong tin báo giá, nội dung BẮT BUỘC ghi đúng mã DV… để đơn tự chạy ạ.',
      id('Hướng dẫn chuyển khoản'),
    ),
    rule(
      'Bảo hành / đơn bị tụt',
      4,
      ['bảo hành', 'bị tụt', 'tụt', 'rớt', 'giảm like', 'mất follow'],
      'Dạ mình gửi shop link đơn bị tụt nhé, shop kiểm tra và báo lại mình ngay ạ 🙏',
      id('Bảo hành - đơn bị tụt'),
    ),
    rule(
      'Hỏi thời gian chạy',
      3,
      ['bao lâu', 'khi nào chạy', 'bao giờ', 'chạy chưa', 'lên chưa'],
      'Dạ đơn thường bắt đầu sau 5–30 phút khi tiền về, xong shop tự nhắn mình ạ ✅',
      id('Hỏi thời gian chạy'),
    ),
    rule(
      'Muốn đặt đơn',
      2,
      ['đặt đơn', 'lên đơn', 'tăng like', 'tăng follow', 'tăng view', 'tăng sub', 'mắt live', 'cần tăng'],
      'Dạ mình chọn dịch vụ để đặt đơn nhé 👇',
      price, // thẻ nền tảng có nút Đặt đơn, không gửi lại lời chào
    ),
    rule('Hỏi giá', 1, ['bảng giá', 'giá', 'bao nhiêu', 'nhiêu tiền', 'báo giá'], 'Dạ mình chọn dịch vụ để xem bảng giá nhé 👇', price),
  ];
}

/// Menu + câu hỏi gợi ý mẫu cho shop dịch vụ, nối với 5 kịch bản mẫu (tìm theo tên). Thiếu kịch bản mẫu → null.
({String greeting, String? welcome, List<Map> menu, List<Map> ice})? sampleMenu(List<Map> flows) {
  String? id(String name) => flows.where((f) => f['name'] == name).map((f) => '${f['id']}').firstOrNull;
  final start = id('Chào & chọn dịch vụ'), price = id('Bảng giá theo nền tảng');
  if (start == null || price == null) return null;
  final pay = id('Hướng dẫn chuyển khoản'), warranty = id('Bảo hành - đơn bị tụt'), time = id('Hỏi thời gian chạy');
  const staff = 'Dạ mình nhắn câu hỏi giúp shop, nhân viên trả lời ngay ạ 🙏';
  Map flow(String title, String? f) => f == null ? {'title': title, 'type': 'reply', 'value': staff} : {'title': title, 'type': 'flow', 'value': f};
  Map ask(String q, String? f) => f == null ? {'question': q, 'text': staff} : {'question': q, 'flow_id': f};
  return (
    greeting:
        'Chào {{user_first_name}} 👋 Shop nhận tăng like, follow, view, mắt live Facebook, TikTok, Instagram, YouTube. Bấm Bắt đầu để xem giá & đặt đơn nhé!',
    welcome: start,
    menu: [
      flow('🛒 Đặt đơn', start),
      flow('💰 Bảng giá', price),
      flow('🏦 Chuyển khoản', pay),
      flow('🛠️ Hỗ trợ đơn', warranty),
      {'title': '💬 Gặp nhân viên', 'type': 'reply', 'value': staff},
    ],
    ice: [ask('Bảng giá thế nào?', price), ask('Tôi muốn đặt đơn', start), ask('Cách chuyển khoản?', pay), ask('Bao lâu đơn chạy?', time)],
  );
}

/// Bản Dart của matchRule (server/fb-webhook.ts) để "Thử từ khoá": giữ y hệt, sửa bên này thì sửa cả bên kia.
/// Không bỏ dấu: "gia" không khớp "giá"; chỉ chữ thường + gộp khoảng trắng.
// shortcut: server còn normalize('NFC'), Dart không có sẵn; bàn phím Android gõ NFC nên khớp, cần thì thêm gói unorm_dart.
Map? matchRule(List<Map> rules, String text, {String? pageId, String? postId}) {
  String fold(Object? s) => '${s ?? ''}'.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  num prio(Map r) => num.tryParse('${r['priority']}') ?? 0;
  // Như máy chủ (JS): null hoặc chuỗi rỗng đều là "mọi Page / mọi bài".
  bool set(Object? v) => v != null && '$v'.isNotEmpty;
  int own(Map r) => (set(r['page_id']) ? 1 : 0) + (set(r['post_id']) ? 1 : 0);
  final t = fold(text);
  final list = rules
      .where((r) => r['enabled'] == true && (!set(r['page_id']) || r['page_id'] == pageId) && (!set(r['post_id']) || r['post_id'] == postId))
      .toList();
  // List.sort của Dart không ổn định như Array.sort của JS: hoà điểm thì giữ thứ tự cũ bằng chỉ số.
  final idx = {for (var i = 0; i < list.length; i++) list[i]: i};
  list.sort((a, b) {
    final c = prio(b).compareTo(prio(a));
    return c != 0 ? c : (own(b) != own(a) ? own(b) - own(a) : idx[a]! - idx[b]!);
  });
  return list.where((r) {
    final keys = [
      for (final k in r['keywords'] as List? ?? [])
        if (k != null && '$k'.isNotEmpty) fold(k),
    ];
    if ((r['keywords'] as List? ?? []).isEmpty) return true;
    return keys.any((k) => r['match'] == 'exact' ? t == k : t.contains(k));
  }).firstOrNull;
}

/// Chữ khách thấy trong xem trước "Thử từ khoá": như fill() trên máy chủ với khách mẫu tên Lan (sđt, địa chỉ bước đầu chưa có → trống).
String previewFill(Object? text) => '${text ?? ''}'.replaceAllMapped(
  RegExp(r'\{(tên|tên_khách|name|sdt|phone|địa_chỉ|address)\}|\{\{user_(first|full)_name\}\}'),
  (m) => m[1] == null || m[1]!.startsWith('tên') || m[1] == 'name' ? 'Lan' : '',
);

void snack(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Danh sách Page: bật/tắt nhanh, chạm để vào cài đặt chi tiết.
class BotSettingsScreen extends StatefulWidget {
  const BotSettingsScreen({super.key});
  @override
  State<BotSettingsScreen> createState() => _BotSettingsScreenState();
}

class _BotSettingsScreenState extends State<BotSettingsScreen> {
  Map<String, Map> settings = {};
  List<Map> rules = [];
  String error = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    run();
  }

  Future<void> run([Map<String, dynamic> body = const {}]) async {
    if (!mounted) return;
    setState(() => loading = true);
    try {
      final r = await botSettings(body);
      settings = {for (final s in (r['settings'] as List? ?? []).whereType<Map>()) '${s['page_id']}': s};
      rules = (r['rules'] as List? ?? []).whereType<Map>().toList();
      error = '';
    } catch (e) {
      error = friendlyError(e);
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cài đặt bot'), bottom: loadingBar(loading)),
    body: RefreshIndicator(
      onRefresh: run,
      child: ListView(
        padding: const EdgeInsets.only(top: 4),
        children: [
          if (error.isNotEmpty) errorBanner(error),
          const SectionHeader('Page'),
          BsGroup(
            children: [
              for (final p in session.pages)
                ListTile(
                  leading: avatar(p.picture, p.name),
                  title: Text(p.name),
                  subtitle: Text(
                    settings[p.id] == null
                        ? 'Chưa cài đặt · chạm để bắt đầu'
                        : '${settings[p.id]!['bot_enabled'] == false ? 'Bot đang tắt' : 'Bot đang bật'} · ${rules.where((r) => r['page_id'] == p.id).length} câu trả lời từ khoá',
                  ),
                  trailing: Switch(
                    value: settings[p.id]?['bot_enabled'] != false && settings[p.id] != null,
                    onChanged: loading
                        ? null
                        : (v) => run({
                            'pageId': p.id,
                            'set': {'bot_enabled': v},
                          }),
                  ),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => PageBotScreen(p)));
                    if (mounted) run();
                  },
                ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Page cần đã "Kết nối Page" với máy chủ bot (trang web › Cài đặt › Máy chủ bot). Tạm dừng bot với một khách: mở hội thoại › ⋮.',
              style: TextStyle(fontSize: 13, color: Bs.text2),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Cài đặt một Page: 3 thẻ Chung / Từ khoá / Menu.
class PageBotScreen extends StatefulWidget {
  final FbPage page;
  const PageBotScreen(this.page, {super.key});
  @override
  State<PageBotScreen> createState() => _PageBotScreenState();
}

class _PageBotScreenState extends State<PageBotScreen> {
  Map s = {};
  List<Map> rules = [];
  List<Map> commentRules = []; // trả lời bình luận (kind=comment)
  bool loading = true, saving = false;
  String loadError = ''; // tải lỗi: không hiện form trống (Lưu sẽ xoá menu, câu hỏi gợi ý thật)
  final fallback = TextEditingController(),
      pause = TextEditingController(),
      greeting = TextEditingController(),
      typing = TextEditingController(text: '2'),
      words = TextEditingController(),
      tryText = TextEditingController(),
      tryComment = TextEditingController();
  List<Map> menu = [], ice = [];
  List<Map> flows = []; // kịch bản tạo trên PC (id, name)
  String? welcome; // kịch bản khi khách bấm "Bắt đầu"

  String get pid => widget.page.id;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in [fallback, pause, greeting, typing, words, tryText, tryComment]) {
      c.dispose();
    }
    super.dispose();
  }

  /// only: chỉ nạp lại ô nhập của phần vừa lưu (null = tất cả), không xoá chữ đang gõ dở ở thẻ khác.
  void _take(Map<String, dynamic> r, [Iterable? only]) {
    bool has(String k) => only == null || only.contains(k);
    s = (r['settings'] as List? ?? []).whereType<Map>().firstWhere((x) => x['page_id'] == pid, orElse: () => {});
    rules = (r['rules'] as List? ?? []).whereType<Map>().where((x) => x['page_id'] == pid).toList();
    commentRules = (r['comment_rules'] as List? ?? []).whereType<Map>().where((x) => x['page_id'] == pid).toList();
    if (has('fallback_text')) fallback.text = '${s['fallback_text'] ?? ''}';
    if (has('pause_minutes')) pause.text = '${s['pause_minutes'] ?? 30}';
    if (has('typing_seconds')) typing.text = '${s['typing_seconds'] ?? 2}';
    if (has('hide_words')) words.text = [for (final w in s['hide_words'] as List? ?? const []) '$w'].join('\n');
    if (has('greeting')) greeting.text = '${s['greeting'] ?? ''}';
    if (has('welcome_flow_id')) welcome = s['welcome_flow_id'] == null ? null : '${s['welcome_flow_id']}';
    if (has('persistent_menu')) menu = [for (final m in s['persistent_menu'] as List? ?? []) Map.of(m as Map)];
    if (has('ice_breakers')) ice = [for (final q in s['ice_breakers'] as List? ?? []) Map.of(q as Map)];
    if (r['flows'] is List) flows = (r['flows'] as List).whereType<Map>().toList();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      loadError = '';
    });
    try {
      _take(await botSettings());
    } catch (e) {
      loadError = friendlyError(e);
    }
    if (mounted) setState(() => loading = false);
  }

  /// Áp cài đặt của Page này cho nhiều Page khác (chọn Page + phần cần chép). Từ khoá: thay toàn bộ từ khoá cũ của Page đích.
  Future<void> copyToPages() async {
    final others = session.pages.where((p) => p.id != pid).toList();
    final picked = <String>{for (final p in others) p.id};
    var general = true, keywords = true, menuToo = true, commentsToo = commentRules.isNotEmpty;
    final ok = await bsDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Áp dụng cho Page khác'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Chép phần nào:', style: TextStyle(fontWeight: FontWeight.w600)),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Chung (bật bot, ẩn/thích bình luận, trả lời mặc định)'),
                  value: general,
                  onChanged: (v) => set(() => general = v!),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Từ khoá (${rules.length}, thay từ khoá cũ)'),
                  value: keywords,
                  onChanged: (v) => set(() => keywords = v!),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Trả lời bình luận (${commentRules.length}, thay mẫu cũ)'),
                  value: commentsToo,
                  onChanged: (v) => set(() => commentsToo = v!),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Lời chào, menu, câu hỏi gợi ý'),
                  value: menuToo,
                  onChanged: (v) => set(() => menuToo = v!),
                ),
                const Divider(),
                const Text('Cho Page:', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final p in others)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    secondary: avatar(p.picture, p.name, r: 14),
                    title: Text(p.name),
                    value: picked.contains(p.id),
                    onChanged: (v) => set(() => v! ? picked.add(p.id) : picked.remove(p.id)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Thôi')),
            FilledButton(
              onPressed: picked.isEmpty || !(general || keywords || menuToo || commentsToo) ? null : () => Navigator.pop(c, true),
              child: Text('Áp dụng (${picked.length})'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => saving = true);
    final failed = <String>[];
    try {
      final all = await botSettings();
      final oldRules = (all['rules'] as List? ?? []).whereType<Map>();
      final oldComment = (all['comment_rules'] as List? ?? []).whereType<Map>();
      for (final p in others.where((p) => picked.contains(p.id))) {
        try {
          final r = await botSettings({
            'pageId': p.id,
            'set': {
              if (general) ...{
                for (final k in ['bot_enabled', 'pause_minutes', 'typing_seconds', 'fallback_text', 'hide_phone', 'hide_link', 'hide_words', 'like_comments'])
                  if (s.containsKey(k)) k: s[k],
              },
              if (menuToo) ...{
                for (final k in ['greeting', 'welcome_flow_id', 'persistent_menu', 'ice_breakers'])
                  if (s.containsKey(k)) k: s[k],
              },
            },
            if (keywords || commentsToo)
              'rules': {
                'remove': [
                  if (keywords)
                    for (final r in oldRules.where((r) => r['page_id'] == p.id)) r['id'],
                  if (commentsToo)
                    for (final r in oldComment.where((r) => r['page_id'] == p.id)) r['id'],
                ],
                'upsert': [
                  if (keywords)
                    for (final r in rules)
                      {
                        for (final k in ['name', 'keywords', 'match', 'reply', 'enabled', 'priority', 'flow_id', 'image_url', 'quick_replies'])
                          if (r.containsKey(k)) k: r[k],
                      },
                  // Bình luận: không chép "chỉ bài …" (mã bài thuộc Page nguồn).
                  if (commentsToo)
                    for (final r in commentRules)
                      {
                        'kind': 'comment',
                        for (final k in ['name', 'keywords', 'match', 'reply', 'public_reply', 'enabled', 'priority', 'flow_id'])
                          if (r.containsKey(k)) k: r[k],
                      },
                ],
              },
            'apply': menuToo,
          });
          if (r['applied'] is Map && r['applied']['ok'] == false) failed.add('${p.name} (đã lưu, chưa áp lên Messenger: ${r['applied']['error']})');
        } catch (e) {
          failed.add(p.name);
        }
      }
    } catch (e) {
      failed.add(friendlyError(e));
    }
    if (!mounted) return;
    setState(() => saving = false);
    snack(context, failed.isEmpty ? 'Đã áp dụng cho ${picked.length} Page' : 'Chưa áp được cho: ${failed.join(', ')}');
  }

  /// Trả false khi chưa lưu được (đã báo lỗi).
  Future<bool> save(Map<String, dynamic> body, [String done = 'Đã lưu']) async {
    setState(() => saving = true);
    var ok = true;
    try {
      final r = await botSettings({'pageId': pid, ...body});
      _take(r, (body['set'] as Map? ?? const {}).keys);
      final a = r['applied'] is Map ? r['applied'] as Map : const {};
      final live = a['live'] is Map
          ? ' Đã gửi lên Facebook: menu ${a['live']['menu']} mục, ${a['live']['ice']} câu hỏi gợi ý${(a['skipped'] ?? 0) > 0 ? ' (bỏ ${a['skipped']} mục link sai, link phải bắt đầu bằng https://)' : ''}. '
                'Menu có thể mất tới 24 giờ mới hiện, chỉ thấy trên app Messenger (không thấy trên trình duyệt). '
                'Câu hỏi gợi ý chỉ hiện với người chưa từng nhắn Page: thử bằng tài khoản khác.'
          : '';
      if (mounted) {
        snack(
          context,
          a['ok'] == false
              ? 'Đã lưu, chưa áp lên Messenger: ${a['error']}'
              : (a['menuBlocked'] == true ? 'Đã lưu. Menu cố định chưa áp được: app cần là ứng dụng chính của Page.' : done) + live,
        );
      }
    } catch (e) {
      ok = false;
      if (mounted) snack(context, 'Chưa lưu được: ${friendlyError(e)}');
    }
    if (mounted) setState(() => saving = false);
    return ok;
  }

  /// Lưu một mẫu trả lời; lỗi thì mở lại bảng soạn với đúng chữ vừa nhập, không phải gõ lại.
  Future<void> _saveRule(Map<String, dynamic> rule, Map? old, Future<void> Function([Map?]) edit) async {
    final ok = await save({
      'rules': {
        'upsert': [rule],
      },
    });
    if (!ok && mounted) await edit({...?old, ...rule});
  }

  Future<void> _removeRule(Map r) async {
    if (!await confirm(context, 'Xoá câu trả lời này?', '${r['name']}')) return;
    await save({
      'rules': {
        'remove': [r['id']],
      },
    }, 'Đã xoá');
  }

  /// Gửi thử câu trả lời từ khoá đúng như bot: chạy kịch bản nếu mẫu gắn kịch bản, không thì gửi chữ đã điền tên.
  Future<void> _tryRule(Map r, Conversation me) => r['flow_id'] != null
      ? server('run_flow', {'userToken': session.token, 'pageId': pid, 'psid': me.customerId, 'flowId': r['flow_id']})
      : _sendFilled(me, '${r['reply'] ?? ''}');

  Future<void> _sendFilled(Conversation me, String text) => sendToPsid(widget.page, me.customerId, fillTemplate(text.trim(), me.customerName, const {}), test: true);

  Widget _toggle(String key, String title, String sub) => SwitchListTile(
    tileColor: Bs.surface,
    title: Text(title),
    subtitle: Text(sub),
    value: s.isNotEmpty && (s[key] ?? true) != false, // Page chưa có dòng cài đặt: máy chủ coi như tắt hết
    onChanged: saving
        ? null
        : (v) => save({
            'set': {key: v},
          }),
  );

  Widget _general() => ListView(
    padding: const EdgeInsets.symmetric(vertical: 8),
    children: [
      _toggle('bot_enabled', 'Bot trả lời tự động', 'Trả lời tin nhắn theo từ khoá và trả lời bình luận (thẻ Bình luận)'),
      _toggle('like_comments', 'Tự thích bình luận', 'Thích mọi bình luận mới của khách'),
      _toggle('hide_phone', 'Ẩn bình luận có số điện thoại', 'Tránh đối thủ lấy số khách; bot vẫn trả lời khách'),
      _toggle('hide_link', 'Ẩn bình luận có link', 'Chặn spam link: ẩn, không tự thích, bot không trả lời'),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: TextField(
          controller: words,
          minLines: 1,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'Ẩn bình luận có từ cấm',
            helperText: 'Mỗi dòng một từ hoặc cụm từ, không phân biệt hoa thường. Bình luận bị ẩn, không tự thích, bot không trả lời. Để trống = tắt. Bấm Lưu bên dưới, có hiệu lực sau khoảng 1 phút',
            helperMaxLines: 3,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: pause,
              keyboardType: TextInputType.phone, // bàn phím số 3×4
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Bot im lặng khi bạn trả lời tay hoặc khách bấm Gặp nhân viên (phút)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: typing,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Hiện dấu "đang soạn tin" trước mỗi tin bot (giây)',
                helperText: 'Dấu ba chấm của Messenger. 0 = tắt, tối đa 10 giây',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: fallback,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'Trả lời khi không khớp từ khoá nào', helperText: 'Để trống = không trả lời'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TestButton(page: widget.page, send: (me) => sendToPsid(widget.page, me.customerId, fallback.text.trim(), test: true)),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: saving
                        ? null
                        : () => save({
                            'set': {
                              'pause_minutes': max(0, int.tryParse(pause.text.trim()) ?? 30),
                              'fallback_text': fallback.text.trim(),
                              'typing_seconds': max(0, num.tryParse(typing.text.trim().replaceAll(',', '.')) ?? 2),
                              'hide_words': words.text,
                            },
                          }),
                    child: const Text('Lưu'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  Future<void> editRule([Map? r]) async {
    final name = TextEditingController(text: '${r?['name'] ?? ''}');
    final keys = TextEditingController(text: (r?['keywords'] as List? ?? []).join(', '));
    final reply = TextEditingController(text: '${r?['reply'] ?? ''}');
    var exact = r?['match'] == 'exact';
    // Khớp từ khoá: trả lời bằng chữ hoặc chạy kịch bản (flow_id, như câu hỏi gợi ý).
    String? flow = flows.any((f) => '${f['id']}' == '${r?['flow_id']}') ? '${r!['flow_id']}' : null;
    var useFlow = flow != null;
    String? replyErr;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          // Máy nhỏ mở bàn phím: cuộn được, nút Lưu không bị bàn phím che / tràn khung.
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Tên (vd: Hỏi giá)'),
                ),
                TextField(
                  controller: keys,
                  decoration: const InputDecoration(labelText: 'Từ khoá, cách nhau bằng dấu phẩy', hintText: 'giá, bao nhiêu, bảng giá'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Khớp nguyên câu'),
                  subtitle: const Text('Tắt = tin có chứa từ khoá là trả lời'),
                  value: exact,
                  onChanged: (v) => set(() => exact = v),
                ),
                Pressable(child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Trả lời chữ'), icon: Icon(Icons.chat_bubble_outline)),
                    ButtonSegment(value: true, label: Text('Chạy kịch bản'), icon: Icon(Icons.account_tree_outlined)),
                  ],
                  selected: {useFlow},
                  onSelectionChanged: (v) => set(() => (useFlow = v.first, replyErr = null)),
                )),
                const SizedBox(height: 8),
                if (useFlow)
                  DropdownButtonFormField<String>(
                    initialValue: flow,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Chạy kịch bản',
                      errorText: replyErr,
                      helperText: flows.isEmpty ? 'Chưa có kịch bản. Tạo ở Tự động › Kịch bản bot.' : null,
                    ),
                    items: [
                      for (final f in flows)
                        DropdownMenuItem(
                          value: '${f['id']}',
                          child: Text('${f['name']}', overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => set(() => (flow = v, replyErr = null)),
                  )
                else
                  TextField(
                    controller: reply,
                    minLines: 3,
                    maxLines: 8,
                    decoration: InputDecoration(labelText: 'Bot trả lời', errorText: replyErr),
                    onChanged: (_) {
                      if (replyErr != null) set(() => replyErr = null);
                    },
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (!useFlow) ...[
                      TestButton(page: widget.page, send: (me) => _sendFilled(me, reply.text)),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: FilledButton(
                        onPressed: () => useFlow && flow == null
                            ? set(() => replyErr = 'Chọn kịch bản')
                            : !useFlow && reply.text.trim().isEmpty
                            ? set(() => replyErr = 'Nhập câu bot trả lời')
                            : Navigator.pop(ctx, true),
                        child: const Text('Lưu'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true) return;
    final words = keys.text.split(',').map((w) => w.trim()).where((w) => w.isNotEmpty).toList();
    await _saveRule({
            if (r?['id'] != null) 'id': r!['id'],
            'name': name.text.trim().isEmpty ? (words.isEmpty ? 'Mọi tin' : words.first) : name.text.trim(),
            'keywords': words,
            'match': exact ? 'exact' : 'contains',
            'reply': reply.text.trim(),
            'flow_id': useFlow ? flow : null,
            'enabled': r?['enabled'] ?? true,
          }, r, editRule);
  }

  String _answer(Map r) => flows.where((f) => '${f['id']}' == '${r['flow_id']}').map((f) => '▶ Kịch bản: ${f['name']}').firstOrNull ?? '${r['reply'] ?? ''}';

  /// Khách nhận gì (như Messenger): tin chữ của quy tắc, hoặc bước đầu của kịch bản (tin mẫu, chữ, nút, thẻ trượt) như runStep trên máy chủ.
  List<Widget> _preview(Map r) {
    final cs = Theme.of(context).colorScheme;
    Widget bubble(String t, {bool note = false}) => Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
      child: Text(
        t,
        maxLines: 6,
        overflow: TextOverflow.ellipsis,
        style: note ? const TextStyle(fontStyle: FontStyle.italic) : null,
      ),
    );
    Widget chips(Iterable<String> titles) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final t in titles)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                border: Border.all(color: cs.primary),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(t, style: TextStyle(color: cs.primary, fontSize: 13)),
            ),
        ],
      ),
    );
    List<String> titles(Object? list) => [for (final b in (list as List? ?? []).whereType<Map>()) '${b['title'] ?? ''}'].where((t) => t.isNotEmpty).toList();
    if (r['flow_id'] == null) {
      return [
        if ('${r['reply'] ?? ''}'.isNotEmpty) bubble('${r['reply']}'),
        if (titles(r['quick_replies']).isNotEmpty) chips(titles(r['quick_replies'])),
        if ('${r['image_url'] ?? ''}'.isNotEmpty) bubble('🖼 Ảnh', note: true),
      ];
    }
    final f = flows.where((f) => '${f['id']}' == '${r['flow_id']}').firstOrNull;
    if (f != null && f['steps'] is! List) return []; // máy chủ cũ chưa gửi steps
    final s = (f?['steps'] as List? ?? []).whereType<Map>().firstOrNull;
    if (s == null) return [bubble('Kịch bản đã xoá hoặc chưa có bước nào: khách không nhận gì', note: true)];
    final btns = titles(s['buttons']), cards = titles(s['cards']);
    var text = previewFill(s['text']).trim();
    if (text.isEmpty && cards.isEmpty && btns.isNotEmpty) text = '👇 Mình chọn tiếp giúp shop nhé';
    return [
      if ('${s['tpl'] ?? ''}'.isNotEmpty) bubble('Tin mẫu /${s['tpl']}', note: true),
      if (text.isNotEmpty) bubble(text),
      if (btns.isNotEmpty) chips(btns),
      if (cards.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              for (final c in cards)
                Container(
                  width: 130,
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text('🃏 $c', maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        ),
      if ('${s['image'] ?? ''}'.isNotEmpty) bubble('🖼 Ảnh', note: true),
    ];
  }

  Widget _rules() => Stack(
    children: [
      ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('Điền từ khoá mẫu'),
                onPressed: saving
                    ? null
                    : () {
                        final all = sampleRules(flows);
                        if (all == null) return snack(context, 'Vào Tự động › Kịch bản bot › "Tạo 5 kịch bản mẫu" trước');
                        final have = {for (final r in rules) '${r['name']}'};
                        final add = all.where((r) => !have.contains(r['name'])).toList();
                        if (add.isEmpty) return snack(context, 'Đã có đủ từ khoá mẫu');
                        save({
                          'rules': {'upsert': add},
                        }, 'Đã thêm ${add.length} từ khoá mẫu');
                      },
              ),
            ),
          ),
          if (rules.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: TextField(
                controller: tryText,
                decoration: const InputDecoration(
                  labelText: 'Thử từ khoá',
                  hintText: 'Gõ thử tin khách nhắn, vd "giá like"',
                  prefixIcon: Icon(Icons.science_outlined),
                  isDense: true,
                ),
              ),
            ),
          if (rules.isNotEmpty)
            ValueListenableBuilder(
              valueListenable: tryText,
              builder: (_, v, _) {
                if (v.text.trim().isEmpty) return const SizedBox.shrink();
                final r = matchRule(rules, v.text, pageId: pid);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r == null ? 'Không khớp từ khoá nào → câu mặc định' : '✅ ${r['name']} → ${_answer(r)}',
                        style: TextStyle(color: r == null ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (r != null) ..._preview(r),
                    ],
                  ),
                );
              },
            ),
          if (!loading && rules.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Text('Chưa có câu trả lời nào. Bấm + để thêm, vd khách hỏi "giá" thì bot gửi bảng giá.', textAlign: TextAlign.center),
            ),
          for (final r in rules)
            ListTile(
              title: Text('${r['name']}'),
              subtitle: Text(
                '${(r['keywords'] as List? ?? []).isEmpty ? 'Mọi tin' : (r['keywords'] as List).join(', ')} → ${_answer(r)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              leading: Switch(
                value: r['enabled'] != false,
                onChanged: saving
                    ? null
                    : (v) => save({
                        'rules': {
                          'upsert': [
                            {...r, 'enabled': v},
                          ],
                        },
                      }),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Gửi thử',
                    icon: const Icon(Icons.send_to_mobile_outlined),
                    onPressed: () => TestSend.run(context, widget.page, (me) => _tryRule(r, me)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: saving
                        ? null
                        : () => _removeRule(r),
                  ),
                ],
              ),
              onTap: () => editRule(r),
            ),
        ],
      ),
      Positioned(
        right: 16,
        bottom: 16,
        child: Pressable(scale: .93, child: FloatingActionButton.extended(onPressed: () => editRule(), icon: const Icon(Icons.add), label: const Text('Thêm'))),
      ),
    ],
  );

  /// Mẫu trả lời bình luận: khách hỏi giá thì gửi bảng giá (kịch bản mẫu nếu có), bình luận khác thì chào và mời nhắn tin.
  List<Map<String, dynamic>> sampleCommentRules() {
    final price = flows.where((f) => f['name'] == 'Bảng giá theo nền tảng').map((f) => '${f['id']}').firstOrNull;
    return [
      {
        'kind': 'comment',
        'name': 'Khách hỏi giá dưới bài',
        'keywords': ['giá', 'bao nhiêu', 'nhiêu tiền', 'báo giá', 'check ib', 'inbox', 'ib mình', 'ib em', 'tư vấn'],
        'match': 'contains',
        'priority': 1,
        'enabled': true,
        'public_reply':
            'Shop đã inbox báo giá cho {tên} rồi ạ, mình xem tin nhắn nhé ❤️\n'
            'Dạ shop gửi giá vào tin nhắn cho {tên} rồi nha 📩\n'
            'Shop nhắn riêng {tên} rồi ạ, mình check tin nhắn giúp shop nhé 🥰',
        'reply': 'Chào {tên} 👋 Shop gửi mình bảng giá nè. Mình cần tăng dịch vụ nào thì nhắn shop ngay tại đây nhé ❤️',
        'flow_id': price,
      },
      {
        'kind': 'comment',
        'name': 'Mọi bình luận khác',
        'keywords': <String>[],
        'match': 'contains',
        'priority': 0,
        'enabled': true,
        'public_reply':
            'Cảm ơn {tên} đã quan tâm ạ, shop nhắn riêng mình rồi nhé ❤️\n'
            'Shop đã inbox {tên} rồi ạ 📩\n'
            'Dạ {tên} xem tin nhắn giúp shop nha 🥰',
        'reply': 'Chào {tên} 👋 Shop đã nhận bình luận của mình. Mình cần tư vấn gì cứ nhắn shop ngay tại đây nhé ❤️',
      },
    ];
  }

  List<String> _variants(Object? text) => '${text ?? ''}'.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();

  /// Mô tả ngắn: trả lời công khai gì, nhắn riêng gì.
  String _commentAnswer(Map r) {
    final pub = _variants(r['public_reply']);
    final priv = r['flow_id'] != null || '${r['reply'] ?? ''}'.trim().isNotEmpty ? _answer(r) : '';
    return [if (pub.isNotEmpty) '💬 ${pub.first}${pub.length > 1 ? ' (+${pub.length - 1} câu)' : ''}', if (priv.isNotEmpty) '✉️ $priv'].join('  ·  ');
  }

  Future<void> editCommentRule([Map? r]) async {
    final name = TextEditingController(text: '${r?['name'] ?? ''}');
    final keys = TextEditingController(text: (r?['keywords'] as List? ?? []).join(', '));
    final pub = TextEditingController(text: '${r?['public_reply'] ?? ''}');
    final reply = TextEditingController(text: '${r?['reply'] ?? ''}');
    var exact = r?['match'] == 'exact';
    String? flow = flows.any((f) => '${f['id']}' == '${r?['flow_id']}') ? '${r!['flow_id']}' : null;
    // Nhắn riêng: 0 = không nhắn, 1 = nhắn chữ, 2 = chạy kịch bản.
    var dm = flow != null ? 2 : (r == null || '${r['reply'] ?? ''}'.trim().isNotEmpty ? 1 : 0);
    if (r == null) reply.text = 'Chào {tên} 👋 Shop đã nhận bình luận của mình. Mình cần tư vấn gì cứ nhắn shop ngay tại đây nhé ❤️';
    final onePost = '${r?['post_id'] ?? ''}'.isNotEmpty;
    String? err;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Tên (vd: Khách hỏi giá)'),
                ),
                TextField(
                  controller: keys,
                  decoration: const InputDecoration(
                    labelText: 'Từ khoá trong bình luận, cách nhau bằng dấu phẩy',
                    hintText: 'giá, bao nhiêu, ib',
                    helperText: 'Để trống = trả lời mọi bình luận',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Khớp nguyên câu'),
                  subtitle: const Text('Tắt = bình luận có chứa từ khoá là trả lời'),
                  value: exact,
                  onChanged: (v) => set(() => exact = v),
                ),
                if (onePost)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('📌 Mẫu này chỉ áp dụng cho 1 bài (đặt trên máy tính).', style: TextStyle(fontStyle: FontStyle.italic)),
                  ),
                TextField(
                  controller: pub,
                  minLines: 2,
                  maxLines: 6,
                  decoration: InputDecoration(
                    labelText: 'Trả lời công khai dưới bình luận',
                    helperText: 'Mỗi dòng một câu, bot chọn ngẫu nhiên để Facebook không coi là spam. {tên} = tên khách. Trống = không trả lời công khai.',
                    helperMaxLines: 3,
                    errorText: err,
                  ),
                  onChanged: (_) {
                    if (err != null) set(() => err = null);
                  },
                ),
                const SizedBox(height: 12),
                Text('Nhắn tin riêng cho khách (Messenger)', style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 6),
                Pressable(child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Không')),
                    ButtonSegment(value: 1, label: Text('Nhắn chữ')),
                    ButtonSegment(value: 2, label: Text('Kịch bản')),
                  ],
                  selected: {dm},
                  onSelectionChanged: (v) => set(() => (dm = v.first, err = null)),
                )),
                const SizedBox(height: 8),
                if (dm == 2)
                  DropdownButtonFormField<String>(
                    initialValue: flow,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Gửi bước đầu của kịch bản',
                      helperText: flows.isEmpty ? 'Chưa có kịch bản. Tạo ở Tự động › Kịch bản bot.' : null,
                    ),
                    items: [
                      for (final f in flows)
                        DropdownMenuItem(
                          value: '${f['id']}',
                          child: Text('${f['name']}', overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => set(() => (flow = v, err = null)),
                  )
                else if (dm == 1)
                  TextField(
                    controller: reply,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(labelText: 'Tin nhắn riêng', helperText: '{tên} = tên khách'),
                    onChanged: (_) {
                      if (err != null) set(() => err = null);
                    },
                  ),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Facebook cho Page nhắn riêng 1 tin cho mỗi bình luận trong 7 ngày. Khách trả lời tin này thì bot và bạn nhắn tiếp bình thường.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (dm == 1) ...[
                      TestButton(
                        page: widget.page,
                        send: (me) => _sendFilled(me, reply.text),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          final hasDm = dm == 1 ? reply.text.trim().isNotEmpty : dm == 2 && flow != null;
                          if (dm == 2 && flow == null) return set(() => err = 'Chọn kịch bản để nhắn riêng');
                          if (pub.text.trim().isEmpty && !hasDm) return set(() => err = 'Nhập câu trả lời công khai hoặc tin nhắn riêng');
                          Navigator.pop(ctx, true);
                        },
                        child: const Text('Lưu'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true) return;
    final words = keys.text.split(',').map((w) => w.trim()).where((w) => w.isNotEmpty).toList();
    // Mẫu có từ khoá xét trước mẫu "mọi bình luận" (máy chủ xếp theo ưu tiên rồi mới tới thứ tự tạo).
    final prio = words.isEmpty ? 0 : max(1, num.tryParse('${r?['priority']}')?.toInt() ?? 1);
    await _saveRule({
            if (r?['id'] != null) 'id': r!['id'],
            'kind': 'comment',
            'name': name.text.trim().isEmpty ? (words.isEmpty ? 'Mọi bình luận' : words.first) : name.text.trim(),
            'keywords': words,
            'match': exact ? 'exact' : 'contains',
            'public_reply': _variants(pub.text).join('\n'),
            'reply': dm == 1 ? reply.text.trim() : '',
            'flow_id': dm == 2 ? flow : null,
            'priority': prio,
            'enabled': r?['enabled'] ?? true,
          }, r, editCommentRule);
  }

  Widget _comments() {
    final cs = Theme.of(context).colorScheme;
    final botOff = s['bot_enabled'] == false;
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Khách bình luận dưới bài: bot trả lời ngay dưới bình luận và nhắn tin riêng cho khách qua Messenger. '
                'Mỗi khách chỉ được trả lời 1 lần trên mỗi bài, bình luận nhiều lần không bị spam.',
              ),
            ),
            if (botOff)
              Card(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                color: cs.errorContainer,
                child: ListTile(
                  leading: Icon(Icons.power_settings_new, color: cs.onErrorContainer),
                  title: Text('Bot đang tắt nên chưa trả lời bình luận', style: TextStyle(color: cs.onErrorContainer)),
                  trailing: FilledButton(
                    onPressed: saving
                        ? null
                        : () => save({
                            'set': {'bot_enabled': true},
                          }, 'Đã bật bot'),
                    child: const Text('Bật'),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Điền mẫu trả lời bình luận'),
                  onPressed: saving
                      ? null
                      : () {
                          final have = {for (final r in commentRules) '${r['name']}'};
                          final add = sampleCommentRules().where((r) => !have.contains(r['name'])).toList();
                          if (add.isEmpty) return snack(context, 'Đã có đủ mẫu');
                          save({
                            'rules': {'upsert': add},
                          }, 'Đã thêm ${add.length} mẫu trả lời bình luận');
                        },
                ),
              ),
            ),
            if (commentRules.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: TextField(
                  controller: tryComment,
                  decoration: const InputDecoration(
                    labelText: 'Thử bình luận',
                    hintText: 'Gõ thử bình luận của khách, vd "giá sao shop"',
                    prefixIcon: Icon(Icons.science_outlined),
                    isDense: true,
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: tryComment,
                builder: (_, v, _) {
                  if (v.text.trim().isEmpty) return const SizedBox.shrink();
                  // Thử như bình luận ở một bài bất kỳ: mẫu "chỉ 1 bài" không tính.
                  final r = matchRule(commentRules.where((x) => '${x['post_id'] ?? ''}'.isEmpty).toList(), v.text, pageId: pid);
                  final pubs = r == null ? const <String>[] : _variants(r['public_reply']);
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r == null ? 'Không khớp mẫu nào → bot không trả lời' : '✅ ${r['name']}',
                          style: TextStyle(color: r == null ? cs.error : cs.primary),
                        ),
                        if (pubs.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text('Trả lời dưới bình luận${pubs.length > 1 ? ' (1 trong ${pubs.length} câu)' : ''}:', style: const TextStyle(fontSize: 12)),
                          Container(
                            margin: const EdgeInsets.only(top: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
                            child: Text(previewFill(pubs.first)),
                          ),
                        ],
                        if (r != null && (r['flow_id'] != null || '${r['reply'] ?? ''}'.trim().isNotEmpty)) ...[
                          const SizedBox(height: 8),
                          const Text('Nhắn riêng qua Messenger:', style: TextStyle(fontSize: 12)),
                          ..._preview({...r, 'reply': previewFill(r['reply'])}),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
            if (!loading && commentRules.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Chưa có mẫu trả lời bình luận. Bấm "Điền mẫu" để có sẵn 2 mẫu (hỏi giá, mọi bình luận khác) hoặc bấm + để tự thêm.',
                  textAlign: TextAlign.center,
                ),
              ),
            for (final r in commentRules)
              ListTile(
                title: Text('${r['name']}${'${r['post_id'] ?? ''}'.isNotEmpty ? ' · 📌 1 bài' : ''}'),
                subtitle: Text(
                  '${(r['keywords'] as List? ?? []).isEmpty ? 'Mọi bình luận' : (r['keywords'] as List).join(', ')}\n${_commentAnswer(r)}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                isThreeLine: true,
                leading: Switch(
                  value: r['enabled'] != false,
                  onChanged: saving
                      ? null
                      : (v) => save({
                          'rules': {
                            'upsert': [
                              {'id': r['id'], 'kind': 'comment', 'enabled': v},
                            ],
                          },
                        }),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: saving
                      ? null
                      : () => _removeRule(r),
                ),
                onTap: () => editCommentRule(r),
              ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: Pressable(scale: .93, child: FloatingActionButton.extended(
            heroTag: 'addComment',
            onPressed: () => editCommentRule(),
            icon: const Icon(Icons.add),
            label: const Text('Thêm'),
          )),
        ),
      ],
    );
  }

  Widget _menu() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          icon: const Icon(Icons.auto_awesome_outlined),
          label: const Text('Điền menu mẫu'),
          onPressed: () async {
            final m = sampleMenu(flows);
            if (m == null) return snack(context, 'Vào Tự động › Kịch bản bot › "Tạo 5 kịch bản mẫu" trước');
            if ((menu.isNotEmpty || ice.isNotEmpty) &&
                !await confirm(context, 'Thay menu và câu hỏi gợi ý hiện tại?', 'Chưa lưu thì vẫn giữ bản cũ trên Messenger.')) {
              return;
            }
            setState(() {
              greeting.text = m.greeting;
              welcome = m.welcome;
              menu
                ..clear()
                ..addAll(m.menu);
              ice
                ..clear()
                ..addAll(m.ice);
            });
            if (mounted) snack(context, 'Đã điền. Xem lại rồi bấm "Lưu và áp lên Messenger"');
          },
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: greeting,
        maxLength: 160,
        maxLines: 3,
        decoration: const InputDecoration(labelText: 'Lời chào', helperText: 'Hiện trước khi khách bắt đầu nhắn. {{user_first_name}} = tên khách'),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TestButton(
          page: widget.page,
          send: (me) =>
              sendToPsid(widget.page, me.customerId, greeting.text.trim().replaceAll('{{user_first_name}}', me.customerName.split(' ').last), test: true),
        ),
      ),
      DropdownButtonFormField<String?>(
        key: ValueKey('welcome$welcome'),
        initialValue: flows.any((f) => '${f['id']}' == welcome) ? welcome : null,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Khi khách bấm "Bắt đầu": chạy kịch bản',
          helperText: 'Không chọn = gửi lời chào. Có câu hỏi gợi ý thì Messenger hiện câu hỏi, không hiện nút "Bắt đầu".',
          helperMaxLines: 2,
        ),
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('— không có —')),
          for (final f in flows)
            DropdownMenuItem<String?>(
              value: '${f['id']}',
              child: Text('${f['name']}', overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => welcome = v,
      ),
      const SizedBox(height: 8),
      Text('Menu cố định', style: Theme.of(context).textTheme.titleMedium),
      for (final m in menu) _itemRow(m, menu, isMenu: true),
      TextButton.icon(
        onPressed: menu.length >= 20 ? null : () => setState(() => menu.add({'title': '', 'type': 'reply', 'value': ''})),
        icon: const Icon(Icons.add),
        label: const Text('Thêm mục menu'),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TestButton(
          page: widget.page,
          send: (me) async {
            final items = [
              for (final m in menu)
                if ('${m['title']}'.trim().isNotEmpty && '${m['value']}'.trim().isNotEmpty) m,
            ];
            if (items.isEmpty) throw Exception('Chưa có mục menu nào đủ tên và nội dung');
            for (final msg in menuMessages(items)) {
              await sendMessageTo(me, msg);
            }
          },
        ),
      ),
      const SizedBox(height: 8),
      Text('Câu hỏi gợi ý (tối đa 4)', style: Theme.of(context).textTheme.titleMedium),
      for (final q in ice) _itemRow(q, ice, isMenu: false),
      TextButton.icon(
        onPressed: ice.length >= 4 ? null : () => setState(() => ice.add({'question': '', 'text': ''})),
        icon: const Icon(Icons.add),
        label: const Text('Thêm câu hỏi'),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TestButton(
          page: widget.page,
          send: (me) async {
            final qs = [
              for (final q in ice)
                if ('${q['question']}'.trim().isNotEmpty) q,
            ];
            if (qs.isEmpty) throw Exception('Chưa có câu hỏi nào');
            await sendMessageTo(me, iceMessage(qs));
          },
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: saving
            ? null
            : () async {
                final keepMenu = [
                  for (final m in menu)
                    if ('${m['title']}'.trim().isNotEmpty && '${m['value']}'.trim().isNotEmpty) m,
                ];
                final keepIce = [
                  for (final q in ice)
                    if ('${q['question']}'.trim().isNotEmpty) {...q}..removeWhere((k, v) => k == 'flow_id' && '${v ?? ''}'.isEmpty),
                ];
                final dropped = menu.length - keepMenu.length + ice.length - keepIce.length;
                if (dropped > 0 &&
                    !await confirm(context, 'Bỏ $dropped mục chưa có nội dung?', 'Mục menu cần đủ tên nút và nội dung; câu hỏi gợi ý cần câu hỏi.')) {
                  return;
                }
                save({
                  'set': {'greeting': greeting.text.trim(), 'welcome_flow_id': welcome, 'persistent_menu': keepMenu, 'ice_breakers': keepIce},
                  'apply': true,
                }, 'Đã lưu và cập nhật lên Messenger');
              },
        icon: const Icon(Icons.cloud_upload_outlined),
        label: const Text('Lưu và áp lên Messenger'),
      ),
    ],
  );

  /// Một mục menu / câu hỏi gợi ý. Menu: reply = bot trả lời chữ này, text = như khách gõ chữ (mục tạo trên PC), url, flow.
  /// Câu hỏi gợi ý: trả lời (text) hoặc chạy kịch bản (flow_id).
  Widget _itemRow(Map m, List<Map> list, {required bool isMenu}) {
    final type = isMenu ? '${m['type'] ?? 'reply'}' : (m['flow_id'] != null ? 'flow' : 'reply');
    final flowKey = isMenu ? 'value' : 'flow_id';
    return Card(
      key: ObjectKey(m), // xoá / tải lại không làm ô nhập hiện chữ của mục khác
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: '${m[isMenu ? 'title' : 'question'] ?? ''}',
                    maxLength: 20, // Messenger cắt tên nút / câu hỏi gợi ý dài hơn ~20 ký tự (emoji tính 2)
                    decoration: InputDecoration(labelText: isMenu ? 'Tên nút' : 'Câu hỏi'),
                    onChanged: (v) => m[isMenu ? 'title' : 'question'] = v,
                  ),
                ),
                DropdownButton<String>(
                  value: type,
                  items: [
                    const DropdownMenuItem(value: 'reply', child: Text('Trả lời')),
                    if (isMenu && type == 'text') const DropdownMenuItem(value: 'text', child: Text('Như khách gõ')),
                    if (isMenu) const DropdownMenuItem(value: 'url', child: Text('Mở link')),
                    const DropdownMenuItem(value: 'flow', child: Text('Kịch bản')),
                  ],
                  onChanged: (v) => setState(() {
                    if (!isMenu) {
                      // Bỏ liên kết kịch bản (cả kịch bản đặt từ PC) khi chuyển về Trả lời.
                      v == 'flow' ? m['flow_id'] = '' : m.remove('flow_id');
                      return;
                    }
                    if ((m['type'] == 'flow') != (v == 'flow')) m['value'] = ''; // mã kịch bản ≠ câu trả lời
                    m['type'] = v;
                  }),
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => list.remove(m))),
              ],
            ),
            if (type == 'flow')
              DropdownButtonFormField<String>(
                key: ValueKey(m),
                initialValue: flows.any((f) => '${f['id']}' == '${m[flowKey]}') ? '${m[flowKey]}' : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Chạy kịch bản'),
                items: [
                  for (final f in flows)
                    DropdownMenuItem(
                      value: '${f['id']}',
                      child: Text('${f['name']}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => m[flowKey] = v ?? ''),
              )
            else
              TextFormField(
                key: ValueKey(type),
                initialValue: '${m[isMenu ? 'value' : 'text'] ?? ''}',
                maxLength: type == 'url' ? null : 990, // Facebook nhận tối đa 1000 ký tự cho nút
                decoration: InputDecoration(
                  labelText: type == 'url'
                      ? 'Link (https://…)'
                      : type == 'text'
                      ? 'Như khách gõ chữ này (xét từ khoá)'
                      : 'Bot trả lời',
                  counterText: '',
                ),
                onChanged: (v) => m[isMenu ? 'value' : 'text'] = v,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.page.name),
        actions: [
          if (session.pages.length > 1)
            IconButton(
              tooltip: 'Áp dụng cho Page khác',
              icon: const Icon(Icons.copy_all_outlined),
              onPressed: loading || saving || loadError.isNotEmpty ? null : copyToPages,
            ),
        ],
        bottom: TabBar(
          tabs: const [
            Tab(text: 'Chung'),
            Tab(text: 'Từ khoá'),
            Tab(text: 'Bình luận'),
            Tab(text: 'Menu'),
          ],
        ),
      ),
      body: loading
          ? const BsLoading()
          : loadError.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Chưa tải được cài đặt bot: $loadError', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: load, child: const Text('Thử lại')),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                if (saving) const LinearProgressIndicator(minHeight: 2),
                Expanded(child: TabBarView(children: [_general(), _rules(), _comments(), _menu()])),
              ],
            ),
    ),
  );
}

/// Tin nhắn nhanh (tin mẫu "/"): dùng chung với PC (phần 'tpl' trong kho).
class QuickRepliesScreen extends StatefulWidget {
  final bool add; // mở luôn ô soạn mẫu mới (từ khung chat)
  const QuickRepliesScreen({super.key, this.add = false});
  @override
  State<QuickRepliesScreen> createState() => _QuickRepliesScreenState();
}

class _QuickRepliesScreenState extends State<QuickRepliesScreen> {
  bool saving = false, loading = true;

  @override
  void initState() {
    super.initState();
    refresh();
    if (widget.add) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? edit() : null);
  }

  /// Tải kho mới nhất (mẫu vừa thêm trên PC).
  Future<void> refresh() async {
    try {
      await session.refreshVault();
    } catch (e) {
      if (mounted && !serverLocked.value) snack(context, 'Chưa tải được tin mẫu: ${friendlyError(e)}'); // bị khoá: đã có dòng báo trên màn hình
    }
    if (mounted) setState(() => loading = false);
  }

  List<Map> get list => (Cloud.part('tpl')['templates'] as List? ?? []).whereType<Map>().toList();

  Future<bool> _save({List<Map> upsert = const [], List<String> remove = const []}) async {
    setState(() => saving = true);
    var ok = true;
    try {
      await Cloud.saveTemplates(upsert: upsert, remove: remove);
      session.vault = Vault.fromData(Cloud.data);
      if (mounted) snack(context, Cloud.waiting('tpl') > 0 ? 'Đã lưu trên điện thoại, dùng được ngay' : 'Đã lưu, PC cũng thấy');
    } catch (e) {
      ok = false;
      if (mounted) snack(context, 'Chưa lưu được: ${friendlyError(e)}');
    }
    if (mounted) setState(() => saving = false);
    return ok;
  }

  /// Gửi thử mẫu (chữ đã điền tên bạn + ảnh) qua Page bạn chọn.
  Future<void> testTemplate(Map t) async {
    final page = session.pages.length == 1
        ? session.pages.first
        : await showModalBottomSheet<FbPage>(
            context: context,
            showDragHandle: true,
            builder: (ctx) => ListView(
              shrinkWrap: true,
              children: [
                const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Gửi thử qua Page nào?')),
                for (final p in session.pages) ListTile(leading: avatar(p.picture, p.name), title: Text(p.name), onTap: () => Navigator.pop(ctx, p)),
              ],
            ),
          );
    if (page == null || !mounted) return;
    final tpl = Template('${t['title']}', '', '${t['content'] ?? ''}', '${t['imageData'] ?? ''}');
    await TestSend.run(context, page, (me) async {
      final text = fillTemplate(tpl.content, me.customerName, session.vault?.vars ?? const {}, pageName: page.name);
      if (text.trim().isNotEmpty) await sendToPsid(page, me.customerId, text, test: true);
      if (tpl.imageBytes != null) await sendImage(me, tpl.imageBytes!, 'mau.jpg', test: true);
    });
  }

  Future<void> edit([Map? t]) async {
    final title = TextEditingController(text: '${t?['title'] ?? ''}');
    final short = TextEditingController(text: '${t?['shortcut'] ?? ''}'.replaceFirst('/', ''));
    final content = TextEditingController(text: '${t?['content'] ?? ''}');
    var image = '${t?['imageData'] ?? ''}';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final thumb = tplThumb(Template('', '', '', image), size: 64);
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: title,
                    decoration: const InputDecoration(labelText: 'Tên mẫu'),
                  ),
                  TextField(
                    controller: short,
                    decoration: const InputDecoration(labelText: 'Phím tắt', prefixText: '/'),
                  ),
                  TextField(
                    controller: content,
                    minLines: 4,
                    maxLines: 10,
                    decoration: const InputDecoration(labelText: 'Nội dung', helperText: '{tên_khách} = tên khách'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      ?thumb,
                      TextButton.icon(
                        icon: const Icon(Icons.image_outlined),
                        label: Text(image.isEmpty ? 'Thêm ảnh' : 'Đổi ảnh'),
                        onPressed: () async {
                          final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80, maxWidth: 1600);
                          if (f != null) {
                            final b = await f.readAsBytes();
                            set(() => image = 'data:image/jpeg;base64,${base64Encode(b)}');
                          }
                        },
                      ),
                      if (image.isNotEmpty) TextButton(onPressed: () => set(() => image = ''), child: const Text('Bỏ ảnh')),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lưu')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (ok != true || (content.text.trim().isEmpty && image.isEmpty)) return;
    // Quên đặt tên: lấy phím tắt / dòng đầu của nội dung, không bỏ mất mẫu vừa soạn.
    final name = [title.text, short.text, content.text.trim().split('\n').first, 'Mẫu có ảnh'].map((x) => x.trim()).firstWhere((x) => x.isNotEmpty);
    final item = {
      ...?t,
      'id': t?['id'] ?? uid('tpl'),
      'title': cutText(name, 60),
      'shortcut': short.text.trim().replaceFirst('/', ''),
      'content': content.text,
    };
    if (image.isEmpty) {
      item.remove('imageData');
    } else {
      item['imageData'] = image;
    }
    final saved = await _save(upsert: [item]);
    if (!saved && mounted) await edit(item); // lỗi mạng: mở lại với chữ vừa soạn
  }

  @override
  Widget build(BuildContext context) {
    final l = list;
    return Scaffold(
      appBar: AppBar(title: const Text('Tin nhắn nhanh'), bottom: loadingBar(saving || loading)),
      floatingActionButton: Pressable(scale: .93, child: FloatingActionButton.extended(onPressed: saving ? null : () => edit(), icon: const Icon(Icons.add), label: const Text('Thêm mẫu'))),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            if (serverLocked.value)
              ListTile(
                leading: const Icon(Icons.lock_clock_outlined, color: Bs.amberDark),
                title: const Text('Máy chủ bot đang bị khoá', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('Mẫu tạo ở đây dùng được ngay trên điện thoại này. Máy chủ mở lại thì tự gộp với mẫu trên máy tính.${Cloud.seeded && !Cloud.seededFromPc ? '\n$seededNote' : ''}'),
              ),
            if (l.isEmpty && !loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('Chưa có tin mẫu.', textAlign: TextAlign.center),
              ),
            for (final t in l)
              ListTile(
                leading: tplThumb(Template('', '', '', '${t['imageData'] ?? ''}')) ?? const Icon(Icons.bolt),
                title: Text('${t['title']}${'${t['shortcut'] ?? ''}'.isEmpty ? '' : '  /${'${t['shortcut']}'.replaceFirst('/', '')}'}'),
                subtitle: Text('${t['content'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: saving ? null : () => edit(t),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(tooltip: 'Gửi thử', icon: const Icon(Icons.send_to_mobile_outlined), onPressed: () => testTemplate(t)),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: saving
                          ? null
                          : () async {
                              if (await confirm(context, 'Xoá mẫu?', '${t['title']}'))
                                _save(remove: ['${t['id']}']);
                            },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
