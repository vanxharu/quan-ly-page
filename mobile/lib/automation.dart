import 'package:flutter/material.dart';

import 'api.dart';
import 'assets.dart' show AssetsScreen, AutoOwn, AutoOwnStore;
import 'botsettings.dart' show BotSettingsScreen, PageBotScreen, botSettings;
import 'comments.dart' show CommentsScreen;
import 'flows.dart' show FlowsScreen;
import 'inbox.dart' show ago;
import 'main.dart';
import 'theme.dart';

/// Home gọi opened() khi chọn thẻ Tự động (IndexedStack giữ màn từ lúc mở lần đầu).
final automationKey = GlobalKey<AutomationScreenState>();

/// Một dòng nhật ký máy chủ đã tự làm, viết cho người đọc: (biểu tượng, màu, tiêu đề, nội dung).
(IconData, Color, String, String) autoLogLine(Map l) {
  final d = (l['detail'] as Map?) ?? const {};
  String s(Object? v) => '${v ?? ''}'.trim();
  switch ('${l['kind']}') {
    case 'keyword':
      return (Icons.smart_toy_outlined, Bs.green, 'Bot trả lời từ khoá "${s(d['rule'])}"', s(d['text']));
    case 'comment':
      final done = [for (final x in (d['done'] as List? ?? const [])) '$x'];
      final ok = done.where((x) => !x.contains('lỗi')).toList(), bad = done.where((x) => x.contains('lỗi'));
      final what = ok.isEmpty ? 'Xử lý' : '${ok.first[0].toUpperCase()}${ok.join(', ').substring(1)}';
      return (
        bad.isEmpty ? Icons.mode_comment_outlined : Icons.error_outline,
        bad.isEmpty ? Bs.blue : Bs.amber,
        '$what bình luận${s(d['name']).isEmpty ? '' : ' của ${s(d['name'])}'}',
        [s(d['text']), ...bad].where((x) => x.isNotEmpty).join('\n'),
      );
    case 'order':
      return (Icons.shopping_bag_outlined, Bs.amber, 'Khách đặt đơn qua bot', [s(d['name']), s(d['phone']), s(d['note'])].where((x) => x.isNotEmpty).join(' · '));
    default:
      return (Icons.error_outline, Bs.red, 'Lỗi tự động', s(d['message']));
  }
}

/// Thẻ Tự động: bật/tắt mọi việc máy chủ tự làm cho từng Page (chạy cả khi tắt app), lối vào Bình luận / bot / kịch bản,
/// nhật ký 7 ngày.
class AutomationScreen extends StatefulWidget {
  const AutomationScreen({super.key});
  @override
  State<AutomationScreen> createState() => AutomationScreenState();
}

class AutomationScreenState extends State<AutomationScreen> {
  // Mở lại thẻ: hiện ngay bản lần trước (theo tài khoản), tải bản mới ở nền.
  static (String?, Map<String, Map>, List<Map>)? _last;
  Map<String, Map> settings = {};
  List<Map> logs = [];
  Map<String, AutoOwn> own = {};
  bool loading = false;
  String error = '';
  DateTime? loadedAt;
  int shown = 30;
  final _saving = <String>{};

  @override
  void initState() {
    super.initState();
    if (_last case (final tok, final s, final l) when tok == session.token) {
      settings = s;
      logs = l;
    }
    refresh();
  }

  void opened() {
    if (loadedAt == null || DateTime.now().difference(loadedAt!) > const Duration(minutes: 2)) refresh();
  }

  Future<void> refresh() async {
    if (loading || session.token == null) return;
    setState(() => loading = true);
    try {
      final r = await Future.wait([botSettings(), server('auto_log', {'userToken': session.token})]);
      settings = {for (final s in (r[0]['settings'] as List? ?? []).whereType<Map>()) '${s['page_id']}': s};
      logs = (r[1]['logs'] as List? ?? []).whereType<Map>().toList();
      _last = (session.token, settings, logs);
      error = '';
      loadedAt = DateTime.now();
    } catch (e) {
      error = friendlyError(e);
    }
    own = await AutoOwnStore.load();
    if (mounted) setState(() => loading = false);
  }

  /// Chưa có dòng cài đặt trên máy chủ: máy chủ coi mọi việc là tắt.
  bool isOn(FbPage p, String key) => settings[p.id] != null && settings[p.id]![key] != false;

  Future<void> set(FbPage p, String key, bool v) async {
    final id = '${p.id}|$key', had = settings.containsKey(p.id), old = settings[p.id]?[key];
    setState(() {
      _saving.add(id);
      settings[p.id] = {...?settings[p.id], key: v};
    });
    try {
      final r = await botSettings({
        'pageId': p.id,
        'set': {key: v},
      });
      final fresh = {for (final s in (r['settings'] as List? ?? []).whereType<Map>()) '${s['page_id']}': s};
      // Công tắc khác đang lưu dở: giữ giá trị vừa bấm, không để trả lời này kéo nó về cũ.
      for (final x in _saving.where((x) => x != id)) {
        final [pid, k] = x.split('|');
        fresh[pid] = {...?fresh[pid], k: settings[pid]?[k]};
      }
      settings = fresh;
      _last = (session.token, settings, logs);
    } catch (e) {
      // Chỉ trả lại đúng công tắc vừa lỗi, không đụng công tắc khác của Page.
      final row = {...?settings[p.id]};
      old == null ? row.remove(key) : row[key] = old;
      !had && row.isEmpty ? settings.remove(p.id) : settings[p.id] = row;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa lưu được: ${friendlyError(e)}')));
    }
    if (mounted) setState(() => _saving.remove(id));
  }

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) refresh();
  }

  Widget _switch(FbPage p, String key, IconData icon, String title, String sub) => SwitchListTile(
    secondary: Icon(icon, color: Bs.text2),
    title: Text(title),
    subtitle: Text(sub),
    value: isOn(p, key),
    onChanged: _saving.contains('${p.id}|$key') || loadedAt == null && settings.isEmpty ? null : (v) => set(p, key, v),
  );

  Widget _page(FbPage p, int i) {
    final o = own[p.id] ?? const AutoOwn();
    final on = ['bot_enabled', 'like_comments', 'hide_phone', 'hide_link'].where((k) => isOn(p, k)).length + (o.on && o.ready ? 1 : 0);
    return FadeSlideIn(
      id: 'auto${p.id}',
      index: i,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: BsGroup(
          children: [
            ListTile(
              leading: avatar(p.picture, p.name),
              title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(loadedAt == null && settings.isEmpty ? 'Chưa tải được cài đặt, kéo xuống để thử lại' : '$on/5 việc đang bật'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open(PageBotScreen(p)),
            ),
            _switch(p, 'bot_enabled', Icons.smart_toy_outlined, 'Bot trả lời tự động', 'Tin nhắn và bình luận theo từ khoá, kịch bản'),
            _switch(p, 'like_comments', Icons.thumb_up_outlined, 'Tự thích bình luận', 'Thích bình luận mới của khách'),
            _switch(p, 'hide_phone', Icons.phone_disabled_outlined, 'Ẩn bình luận có số điện thoại', 'Bot vẫn trả lời khách'),
            _switch(p, 'hide_link', Icons.link_off, 'Ẩn bình luận có link', 'Chặn spam: không thích, bot không trả lời'),
            ListTile(
              leading: const Icon(Icons.rocket_launch_outlined, color: Bs.text2),
              title: const Text('Tự lên đơn cho bài mới'),
              subtitle: Text(o.ready ? '${o.name} · ${o.qty} · bài đăng từ app' : 'Chưa chọn dịch vụ · chạm để cài'),
              trailing: o.ready
                  ? Switch(
                      value: o.on,
                      onChanged: (v) async {
                        await AutoOwnStore.save(p.id, o.copy(on: v));
                        if (mounted) setState(() => own[p.id] = o.copy(on: v));
                      },
                    )
                  : const Icon(Icons.chevron_right),
              onTap: () => open(const AssetsScreen()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _logTile(Map l) {
    final (icon, color, title, body) = autoLogLine(l);
    final page = session.pages.where((p) => p.id == '${l['page_id']}').firstOrNull;
    final at = DateTime.tryParse('${l['created_at']}')?.toLocal();
    return ListTile(
      leading: BsIcon(icon, color: color),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [if (body.isNotEmpty) body, [page?.name ?? '', if (at != null) ago(at)].where((x) => x.isNotEmpty).join(' · ')].join('\n'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = session.pages;
    return Scaffold(
      appBar: AppBar(title: const Text('Tự động'), bottom: loadingBar(loading)),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          children: [
            if (error.isNotEmpty) errorBanner(error),
            BsGroup(
              children: [
                ListTile(
                  leading: const BsIcon(Icons.mode_comment_outlined),
                  title: const Text('Bình luận'),
                  subtitle: const Text('Xem, trả lời, ẩn bình luận mọi Page'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const CommentsScreen()),
                ),
                ListTile(
                  leading: const BsIcon(Icons.account_tree_outlined, color: Bs.green),
                  title: const Text('Kịch bản bot'),
                  subtitle: const Text('Thẻ bảng giá có ảnh, khách tự đặt đơn'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const FlowsScreen()),
                ),
                ListTile(
                  leading: const BsIcon(Icons.tune, color: Bs.amber),
                  title: const Text('Cài đặt bot'),
                  subtitle: const Text('Từ khoá, từ cấm, menu Messenger, chép sang Page khác'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const BotSettingsScreen()),
                ),
              ],
            ),
            const SectionHeader('Facebook'),
            if (loading && settings.isEmpty)
              const SkeletonList(count: 3, card: true)
            else
              for (final (i, p) in pages.indexed) _page(p, i),
            if (pages.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Chưa có Page nào.', style: TextStyle(color: Bs.text2))),
            const SectionHeader('Nhật ký 7 ngày'),
            BsGroup(
              children: [
                if (logs.isEmpty) ListTile(title: Text(loading ? 'Đang tải…' : 'Chưa có việc tự động nào trong 7 ngày.')),
                for (final l in logs.take(shown)) _logTile(l),
                if (logs.length > shown) TextButton(onPressed: () => setState(() => shown += 50), child: Text('Xem thêm (${logs.length - shown})')),
              ],
            ),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Bot, thích và ẩn bình luận chạy trên máy chủ: tắt app hay tắt điện thoại vẫn chạy. Tự lên đơn chạy khi đăng bài từ app.',
                style: TextStyle(fontSize: 13, color: Bs.text2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
