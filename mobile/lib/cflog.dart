// Nhật ký gửi / nhận với Cloudflare (Đăng bài › ⚙). Mã API nằm ở header nên không bao giờ được ghi. Bản PC: addLog trong cloud-image.js.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloudimage.dart';
import 'theme.dart';

const _key = 'cfLog', _keep = 20;

/// JSON dễ đọc: xuống dòng thật, ảnh thay bằng dung lượng.
String cfLogText(Object? v) {
  if (v is String) {
    try {
      v = jsonDecode(v);
    } catch (_) {}
  }
  final s = (v is String ? v : const JsonEncoder.withIndent('  ').convert(v))
      .replaceAllMapped(RegExp(r'"(data:image/[^"]{200,}|[A-Za-z0-9+/=]{2000,})"'), (m) => '[ảnh ${m[1]!.length * 3 ~/ 4096} KB]')
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\"', '"');
  return s.length > 12000 ? '${s.substring(0, 12000)}\n… (cắt bớt)' : s;
}

Future<void> cfLogAdd({required DateTime at, required String model, required Object? sent, required Object? got, required bool ok}) async {
  try {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, [
      jsonEncode({'at': at.millisecondsSinceEpoch, 'ms': DateTime.now().difference(at).inMilliseconds, 'model': model, 'sent': cfLogText(sent), 'got': cfLogText(got), 'ok': ok}),
      ...(p.getStringList(_key) ?? []).take(_keep - 1),
    ]);
  } catch (_) {} // ghi nhật ký hỏng thì việc viết bài / vẽ ảnh vẫn chạy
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

  Widget _part(String title, String text) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã chép.')));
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

  @override
  Widget build(BuildContext context) {
    final list = rows;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhật ký Cloudflare'),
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
                final draw = cfImageModels.any((m) => m.$1 == r['model']);
                return ExpansionTile(
                  key: ValueKey(r['at']),
                  leading: Icon(draw ? Icons.image_outlined : Icons.edit_note, color: r['ok'] == true ? Bs.blue : Bs.red),
                  title: Text('${draw ? 'Vẽ ảnh' : 'Viết chữ'} · ${two(at.hour)}:${two(at.minute)} ${two(at.day)}/${two(at.month)}${r['ok'] == true ? '' : ' · lỗi'}'),
                  subtitle: Text('${'${r['model']}'.split('/').last} · ${((r['ms'] as int) / 1000).toStringAsFixed(1)} giây'),
                  childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [_part('App gửi đi', '${r['sent']}'), _part('Cloudflare trả về', '${r['got']}')],
                );
              },
            ),
    );
  }
}
