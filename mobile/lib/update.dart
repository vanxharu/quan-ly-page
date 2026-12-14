import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'main.dart';

class Release {
  final int build;
  final String name, apk;
  Release(this.build, this.name, this.apk);
}

/// Bản Android mới nhất trên GitHub Releases (tag android-1.0.N, N = số build).
Release? latestRelease(List releases) {
  Release? best;
  for (final r in releases.whereType<Map>()) {
    final m = RegExp(r'^android-\d+\.\d+\.(\d+)$').firstMatch('${r['tag_name']}');
    final apk = (r['assets'] as List? ?? []).whereType<Map>().map((a) => '${a['browser_download_url']}').where((u) => u.endsWith('.apk')).firstOrNull;
    if (m == null || apk == null || r['draft'] == true) continue;
    final b = int.parse(m[1]!);
    if (best == null || b > best.build) best = Release(b, '${r['tag_name']}'.replaceFirst('android-', ''), apk);
  }
  return best;
}

class Updater {
  static final state = ValueNotifier('');
  static Release? available;

  static Future<void> check({bool silent = false}) async {
    state.value = 'Đang kiểm tra…';
    try {
      final info = await PackageInfo.fromPlatform();
      final r = await client.get(
        Uri.parse('https://api.github.com/repos/vanxharu/quan-ly-page/releases?per_page=30'),
        headers: {'accept': 'application/vnd.github+json'},
      );
      final latest = latestRelease(jsonDecode(r.body) as List);
      final mine = int.tryParse(info.buildNumber) ?? 0;
      if (latest != null && latest.build > mine) {
        available = latest;
        state.value = 'Có bản mới ${latest.name} (đang dùng ${info.version})';
        if (silent) _prompt(latest);
      } else {
        available = null;
        state.value = 'Đang dùng bản mới nhất (${info.version})';
      }
    } catch (e) {
      state.value = 'Không kiểm tra được cập nhật: $e';
    }
  }

  static void _prompt(Release r) {
    final ctx = navKey.currentContext;
    if (ctx == null) return;
    showDialog(
      context: ctx,
      builder: (c) => AlertDialog(
        title: const Text('Có bản cập nhật'),
        content: Text('Bản ${r.name} đã sẵn sàng. Tải về rồi mở tệp để cài đè, dữ liệu vẫn giữ nguyên.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Để sau')),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              install(r);
            },
            child: const Text('Cập nhật'),
          ),
        ],
      ),
    );
  }

  /// Mở tệp APK bằng trình duyệt: tải xong bấm vào để cài đè.
  static Future<void> install(Release r) => launchUrl(Uri.parse(r.apk), mode: LaunchMode.externalApplication);
}

class UpdateTile extends StatelessWidget {
  const UpdateTile({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Updater.state,
    builder: (_, s, _) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(s.isEmpty ? 'Chưa kiểm tra' : s),
      trailing: Updater.available != null
          ? FilledButton(onPressed: () => Updater.install(Updater.available!), child: const Text('Cập nhật'))
          : OutlinedButton(onPressed: () => Updater.check(), child: const Text('Kiểm tra')),
    ),
  );
}
