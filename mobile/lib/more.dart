import 'dart:math';

import 'package:flutter/material.dart';

import 'api.dart';
import 'baostar.dart';
import 'crm.dart';
import 'inbox.dart';
import 'main.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});
  @override
  Widget build(BuildContext context) {
    Widget item(IconData i, String t, String sub, Widget page) => ListTile(
      leading: Icon(i),
      title: Text(t),
      subtitle: Text(sub),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Thêm')),
      body: ListView(
        children: [
          item(Icons.insights_outlined, 'Số liệu Page', 'Tin khách, khách mới, giờ đông khách (7 ngày)', const StatsScreen()),
          item(Icons.campaign_outlined, 'Gửi tin hàng loạt', 'Cho khách nhắn trong 24 giờ qua', const BulkScreen()),
          item(Icons.smart_toy_outlined, 'Bot trả lời tự động', 'Bật/tắt bot từng Page', const BotScreen()),
          item(Icons.settings_outlined, 'Cài đặt', 'Baostar, thông báo, cập nhật, tài khoản', const SettingsScreen()),
        ],
      ),
    );
  }
}

/// Bật/tắt bot của máy chủ cho từng Page (Page phải đã "Kết nối Page" với máy chủ bot trên web).
class BotScreen extends StatefulWidget {
  const BotScreen({super.key});
  @override
  State<BotScreen> createState() => _BotScreenState();
}

class _BotScreenState extends State<BotScreen> {
  Map<String, bool> on = {};
  String error = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _run({});
  }

  Future<void> _run(Map<String, dynamic> body) async {
    setState(() => loading = true);
    try {
      final r = await server('bot', {'userToken': session.token, ...body});
      on = {for (final p in (r['pages'] as List? ?? []).whereType<Map>()) '${p['page_id']}': p['bot_enabled'] == true};
      error = '';
    } catch (e) {
      error = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Bot trả lời tự động'),
      bottom: loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
    ),
    body: ListView(
      children: [
        if (error.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.warning_amber, color: Colors.orange),
            title: Text(error),
          ),
        for (final p in session.pages)
          on.containsKey(p.id)
              ? SwitchListTile(
                  secondary: avatar(p.picture, p.name),
                  title: Text(p.name),
                  subtitle: Text(on[p.id]! ? 'Bot đang trả lời khách' : 'Bot đang tắt'),
                  value: on[p.id]!,
                  onChanged: loading ? null : (v) => _run({'pageId': p.id, 'enabled': v}),
                )
              : ListTile(
                  leading: avatar(p.picture, p.name),
                  title: Text(p.name),
                  subtitle: const Text('Chưa kết nối máy chủ bot (trang web › Cài đặt › Máy chủ bot › Kết nối Page)'),
                ),
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Tạm dừng bot với riêng một khách: mở hội thoại › nút ⋮ › Tạm dừng bot.', style: TextStyle(color: Colors.black54)),
        ),
      ],
    ),
  );
}

/// Số liệu 7 ngày từ máy chủ bot + người theo dõi từ Facebook.
class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});
  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Map pages = {};
  List<int> hours = List.filled(24, 0);
  final followers = <String, int?>{};
  String error = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    for (final p in session.pages) {
      pageFollowers(p).then((n) => mounted ? setState(() => followers[p.id] = n) : null).catchError((_) {});
    }
    try {
      final r = await server('stats', {'userToken': session.token});
      pages = r['pages'] as Map? ?? {};
      hours = [for (final h in (r['hours'] as List? ?? List.filled(24, 0))) (h as num).toInt()];
      error = '';
    } catch (e) {
      error = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final top = hours.reduce(max);
    final busiest = top == 0 ? -1 : hours.indexOf(top);
    int sum(String k) => pages.values.fold<int>(0, (s, p) => s + (((p as Map)[k] ?? 0) as num).toInt());
    return Scaffold(
      appBar: AppBar(
        title: const Text('Số liệu 7 ngày'),
        bottom: loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (error.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.warning_amber, color: Colors.orange),
                title: Text(error),
              ),
            Row(children: [_box('Tin khách gửi', '${sum('inbound')}'), _box('Khách nhắn', '${sum('customers')}'), _box('Page trả lời', '${sum('outbound')}')]),
            const SizedBox(height: 16),
            Text(busiest < 0 ? 'Giờ đông khách' : 'Giờ đông khách nhất: ${busiest}h–${busiest + 1}h', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SizedBox(
              height: 120,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var h = 0; h < 24; h++)
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: top == 0 ? 2 : max(2, 96 * hours[h] / top),
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            color: h == busiest ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.primaryContainer,
                          ),
                          Text(h % 3 == 0 ? '$h' : '', style: const TextStyle(fontSize: 10)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text('Theo Page', style: Theme.of(context).textTheme.titleMedium),
            for (final p in session.pages)
              ListTile(
                leading: avatar(p.picture, p.name),
                title: Text(p.name),
                subtitle: Text(
                  pages[p.id] == null
                      ? 'Chưa có dữ liệu máy chủ bot${followers[p.id] != null ? ' · ${followers[p.id]} người theo dõi' : ''}'
                      : '${pages[p.id]['inbound']} tin khách · ${pages[p.id]['customers']} khách · ${pages[p.id]['outbound']} tin trả lời'
                            '${followers[p.id] != null ? ' · ${followers[p.id]} người theo dõi' : ''}',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _box(String label, String v) => Expanded(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(v, style: Theme.of(context).textTheme.headlineSmall),
            Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          ],
        ),
      ),
    ),
  );
}

/// Gửi một tin cho nhiều khách của một Page. Chỉ khách nhắn trong 24 giờ qua (chính sách Messenger).
class BulkScreen extends StatefulWidget {
  const BulkScreen({super.key});
  @override
  State<BulkScreen> createState() => _BulkScreenState();
}

class _BulkScreenState extends State<BulkScreen> {
  FbPage? page;
  String? label;
  List<Conversation> all = [];
  final picked = <String>{};
  final box = TextEditingController();
  String status = '';
  bool loading = false, sending = false, stop = false;

  @override
  void initState() {
    super.initState();
    if (session.pages.isNotEmpty) page = session.pages.first;
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      all = (await serverConversations(
        session.token!,
        session.pages,
      )).where((c) => c.lastCustomer != null && DateTime.now().difference(c.lastCustomer!) < const Duration(hours: 23, minutes: 50)).toList();
      status = '';
    } catch (e) {
      status = 'Không tải được khách: $e';
    }
    if (mounted) {
      setState(() {
        loading = false;
        picked
          ..clear()
          ..addAll(_list.map((c) => c.key));
      });
    }
  }

  List<Conversation> get _list => all.where((c) => c.page.id == page?.id && (label == null || Crm.of(c).labels.contains(label))).toList();

  Future<void> send() async {
    final targets = _list.where((c) => picked.contains(c.key)).toList();
    final text = box.text.trim();
    if (targets.isEmpty || text.isEmpty) return;
    if (!await confirm(context, 'Gửi cho ${targets.length} khách?', 'Gửi lần lượt, mỗi tin cách nhau khoảng 2 giây.')) return;
    setState(() {
      sending = true;
      stop = false;
    });
    var ok = 0, fail = 0;
    for (final c in targets) {
      if (stop) break;
      try {
        await sendToPsid(c.page, c.customerId, fillTemplate(text, c.customerName, session.vault?.vars ?? const {}));
        ok++;
      } on ApiError catch (e) {
        fail++;
        // Meta báo vượt giới hạn: dừng để không bị khoá tính năng nhắn tin.
        if ([4, 17, 32, 613].contains(e.code) || '${e.code}'.startsWith('800')) {
          setState(() => status = 'Dừng vì Meta giới hạn: ${e.message}');
          break;
        }
      } catch (_) {
        fail++;
      }
      if (mounted) setState(() => status = 'Đã gửi $ok / ${targets.length}${fail > 0 ? ' · lỗi $fail' : ''}');
      await Future.delayed(Duration(milliseconds: 1500 + Random().nextInt(1000)));
    }
    if (mounted) setState(() => sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final labels = {for (final c in all.where((c) => c.page.id == page?.id)) ...Crm.of(c).labels}.toList()..sort();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gửi tin hàng loạt'),
        bottom: loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          DropdownButtonFormField<FbPage>(
            initialValue: page,
            decoration: const InputDecoration(labelText: 'Page'),
            items: [for (final p in session.pages) DropdownMenuItem(value: p, child: Text(p.name))],
            onChanged: sending
                ? null
                : (p) => setState(() {
                    page = p;
                    picked
                      ..clear()
                      ..addAll(_list.map((c) => c.key));
                  }),
          ),
          if (labels.isNotEmpty)
            Wrap(
              spacing: 6,
              children: [
                ChoiceChip(label: const Text('Mọi khách'), selected: label == null, onSelected: (_) => setState(() => label = null)),
                for (final l in labels) ChoiceChip(label: Text(l), selected: label == l, onSelected: (_) => setState(() => label = l)),
              ],
            ),
          const SizedBox(height: 8),
          TextField(
            controller: box,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(labelText: 'Nội dung ({tên_khách} = tên khách)', border: OutlineInputBorder()),
          ),
          if ((session.vault?.templates ?? const []).isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.bolt),
                label: const Text('Chọn tin mẫu'),
                onPressed: () async {
                  final t = await showModalBottomSheet<Template>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => TemplatePicker(session.vault!.templates),
                  );
                  if (t != null) box.text = t.content;
                },
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('${picked.where((k) => list.any((c) => c.key == k)).length} / ${list.length} khách nhắn trong 24 giờ')),
              if (sending)
                OutlinedButton(onPressed: () => setState(() => stop = true), child: const Text('Dừng'))
              else
                FilledButton(onPressed: send, child: const Text('Gửi')),
            ],
          ),
          if (status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(status)),
          const Divider(),
          if (!loading && list.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Không có khách nào nhắn trong 24 giờ qua (theo máy chủ bot).')),
          for (final c in list)
            CheckboxListTile(
              value: picked.contains(c.key),
              onChanged: sending ? null : (v) => setState(() => v == true ? picked.add(c.key) : picked.remove(c.key)),
              title: Text(c.customerName),
              subtitle: Text(c.snippet, maxLines: 1, overflow: TextOverflow.ellipsis),
              secondary: avatar(c.pic, c.customerName),
            ),
        ],
      ),
    );
  }
}
