// Nhật ký gửi / nhận với Cloudflare, Agnes (Đăng bài › ⚙). Mã API nằm ở header nên không bao giờ được ghi. Bản PC: addLog trong cloud-image.js.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme.dart';

const _key = 'cfLog', _keep = 20;

// Không dùng RegExp: chuỗi ảnh vài MB làm RegExp tràn ngăn xếp (ảnh 2K của Agnes).
Object? _noImages(Object? v) => switch (v) {
  Map() => {for (final e in v.entries) '${e.key}': _noImages(e.value)},
  List() => [for (final x in v) _noImages(x)],
  String() when v.startsWith('data:image/') || v.length >= 2000 && !v.substring(0, 200).contains(RegExp(r'\s')) => '[ảnh ${v.length * 3 ~/ 4096} KB]',
  _ => v,
};

/// JSON dễ đọc: xuống dòng thật, ảnh thay bằng dung lượng.
String cfLogText(Object? v) {
  if (v is String) {
    try {
      v = jsonDecode(v);
    } catch (_) {}
  }
  final s = (v is String ? v : const JsonEncoder.withIndent('  ').convert(_noImages(v)))
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\"', '"');
  return s.length > 12000 ? '${s.substring(0, 12000)}\n… (cắt bớt)' : s;
}

String _brief(Object? v) {
  if (v is String && v.startsWith('{')) {
    try {
      v = jsonDecode(v);
    } catch (_) {}
  }
  Object? t = v;
  if (v is Map) {
    final res = v['result'], err = v['errors'];
    t = (v['messages'] as List?)?.lastOrNull?['content'] ?? (v['input'] as Map?)?['prompt'] ?? v['prompt'];
    if (t == null && res is Map) t = res['response'] ?? (res['choices'] as List?)?.firstOrNull?['message']?['content'] ?? (res['image'] == null ? null : 'Ảnh');
    if (t == null && err is List && err.isNotEmpty) t = (err.first as Map)['message'];
    if (t == null && v['data'] is List) t = 'Ảnh'; // Agnes
  }
  final s = '${t ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > 160 ? s.substring(0, 160) : s;
}

/// Một lần app gửi lên Cloudflare; [ok] null là đang chờ trả lời.
class CfStep {
  final DateTime at = DateTime.now();
  final String step, model, sent, sentBrief;
  String got = '', gotBrief = '';
  bool? ok;
  int ms = 0;
  CfStep(this.step, this.model, Object? body) : sent = cfLogText(body), sentBrief = _brief(body);

  Future<void> done(Object? result, {bool ok = false}) async {
    ms = DateTime.now().difference(at).inMilliseconds;
    this.ok = ok;
    try {
      got = cfLogText(result);
      gotBrief = _brief(result);
    } catch (e) {
      got = gotBrief = 'Không ghi được nội dung: $e'; // nhật ký hỏng thì việc viết bài / vẽ ảnh vẫn chạy
    }
    cfLive.value = [...cfLive.value];
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, [
        jsonEncode({'at': at.millisecondsSinceEpoch, 'ms': ms, 'step': step, 'model': model, 'sent': sent, 'got': got, 'ok': ok}),
        ...(p.getStringList(_key) ?? []).take(_keep - 1),
      ]);
    } catch (_) {} // ghi nhật ký hỏng thì việc viết bài / vẽ ảnh vẫn chạy
  }
}

/// Các lần gửi của lượt đang chạy, mới nhất ở đầu. Bắt đầu lượt mới thì gán lại [].
final cfLive = ValueNotifier<List<CfStep>>([]);

/// Tạo nhiều bài: "Bài 2/5 · " đứng trước tên bước.
String cfJob = '';

CfStep cfStart(String step, String model, Object? body) {
  final s = CfStep('$cfJob$step', model, body);
  cfLive.value = [s, ...cfLive.value.take(29)];
  return s;
}

/// Khung trực tiếp: app đang gửi gì, chờ bao lâu, vừa nhận gì. Chạm một dòng để xem đầy đủ.
class CfLivePanel extends StatefulWidget {
  const CfLivePanel({super.key});
  @override
  State<CfLivePanel> createState() => _CfLivePanelState();
}

class _CfLivePanelState extends State<CfLivePanel> {
  Timer? tick;

  @override
  void initState() {
    super.initState();
    cfLive.addListener(changed);
    changed();
  }

  // Chỉ đếm giây khi có lần gửi đang chờ.
  void changed() {
    final waiting = cfLive.value.any((s) => s.ok == null);
    if (!waiting) {
      tick?.cancel();
      tick = null;
    }
    if (waiting) tick ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    cfLive.removeListener(changed);
    tick?.cancel();
    super.dispose();
  }

  void open(CfStep s) => bsDialog<void>(
    context: context,
    builder: (c) => ValueListenableBuilder(
      valueListenable: cfLive,
      builder: (_, _, _) => AlertDialog(
        title: Text(s.step),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_LogPart('App gửi đi', s.sent), _LogPart('AI trả về', s.ok == null ? 'Đang chờ…' : s.got)],
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng'))],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final list = cfLive.value;
    if (list.isEmpty) return const SizedBox.shrink();
    const small = TextStyle(fontSize: 13, color: Bs.text2);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: Text('App đang làm gì với AI', style: TextStyle(fontWeight: FontWeight.w700))),
                IconButton(tooltip: 'Đóng', onPressed: () => cfLive.value = [], icon: const Icon(Icons.close, size: 20)),
              ],
            ),
            for (final s in list.take(4))
              InkWell(
                onTap: () => open(s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 28,
                        child: Icon(
                          s.ok == null ? Icons.hourglass_top : (s.ok! ? Icons.check_circle : Icons.error),
                          size: 20,
                          color: s.ok == null ? Bs.blue : (s.ok! ? Bs.green : Bs.red),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.ok == null ? '${s.step}: đang chờ ${DateTime.now().difference(s.at).inSeconds} giây' : '${s.step}: ${(s.ms / 1000).toStringAsFixed(1)} giây',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(s.model.split('/').last, style: small),
                            Text('Gửi: ${s.sentBrief}', maxLines: 2, overflow: TextOverflow.ellipsis, style: small),
                            if (s.ok != null) Text('${s.ok! ? 'Nhận' : 'Lỗi'}: ${s.gotBrief}', maxLines: 2, overflow: TextOverflow.ellipsis, style: small.copyWith(color: s.ok! ? Bs.text : Bs.red)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LogPart extends StatelessWidget {
  const _LogPart(this.title, this.text);
  final String title, text;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã chép.')));
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Chép'),
          ),
        ],
      ),
      SelectableText(text, style: const TextStyle(fontSize: 13, height: 1.5)),
      const SizedBox(height: 12),
    ],
  );
}

class CfLogScreen extends StatefulWidget {
  const CfLogScreen({super.key});
  @override
  State<CfLogScreen> createState() => _CfLogScreenState();
}

class _CfLogScreenState extends State<CfLogScreen> {
  List<Map>? rows;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final list = [for (final r in p.getStringList(_key) ?? <String>[]) jsonDecode(r) as Map];
    if (mounted) setState(() => rows = list);
  }

  @override
  Widget build(BuildContext context) {
    final list = rows;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhật ký AI'),
        actions: [
          IconButton(tooltip: 'Tải lại', onPressed: load, icon: const Icon(Icons.refresh)),
          IconButton(
            tooltip: 'Xoá nhật ký',
            onPressed: () async {
              await (await SharedPreferences.getInstance()).remove(_key);
              await load();
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Chưa có lần gửi nào. Viết bài hoặc vẽ ảnh bằng Cloudflare rồi quay lại đây.', textAlign: TextAlign.center),
              ),
            )
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final r = list[i], at = DateTime.fromMillisecondsSinceEpoch(r['at'] as int);
                String two(int n) => '$n'.padLeft(2, '0');
                return ExpansionTile(
                  key: ValueKey(r['at']),
                  leading: Icon(r['ok'] == true ? Icons.check_circle : Icons.error, color: r['ok'] == true ? Bs.blue : Bs.red),
                  title: Text('${r['step'] ?? 'Gửi Cloudflare'} · ${two(at.hour)}:${two(at.minute)} ${two(at.day)}/${two(at.month)}${r['ok'] == true ? '' : ' · lỗi'}'),
                  subtitle: Text('${'${r['model']}'.split('/').last} · ${((r['ms'] as int) / 1000).toStringAsFixed(1)} giây'),
                  childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [_LogPart('App gửi đi', '${r['sent']}'), _LogPart('AI trả về', '${r['got']}')],
                );
              },
            ),
    );
  }
}
