import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:ota_update/ota_update.dart';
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
        content: Text('Bản ${r.name} đã sẵn sàng. App tự tải rồi mở trình cài đặt, dữ liệu vẫn giữ nguyên.'),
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

  /// Tải APK ngay trong app (hiện %), xong mở trình cài đặt của Android để cài đè. Lỗi → mở link tải như cũ.
  static Future<void> install(Release r) async {
    if (state.value.startsWith('Đang tải')) return;
    final ctx = navKey.currentContext;
    if (ctx != null) {
      showDialog(
        context: ctx,
        builder: (c) => AlertDialog(
          title: Text('Cập nhật ${r.name}'),
          content: ValueListenableBuilder(valueListenable: state, builder: (_, s, _) => Text(s)),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Ẩn'))],
        ),
      );
    }
    state.value = 'Đang tải bản ${r.name}… 0%';
    try {
      await for (final e in OtaUpdate().execute(r.apk, destinationFilename: 'QuanLyPage.apk')) {
        switch (e.status) {
          case OtaStatus.DOWNLOADING:
            state.value = 'Đang tải bản ${r.name}… ${e.value ?? 0}%';
          case OtaStatus.INSTALLING:
          case OtaStatus.INSTALLATION_DONE:
            state.value = 'Đã tải xong, bấm Cài đặt để cập nhật';
          case OtaStatus.ALREADY_RUNNING_ERROR:
            break;
          case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
            state.value = 'Cần cho phép app cài ứng dụng (Cài đặt › Cài ứng dụng không rõ nguồn), rồi bấm Cập nhật lại';
          default:
            throw Exception('${e.status} ${e.value ?? ''}');
        }
      }
    } catch (e) {
      state.value = 'Không tải được trong app ($e), mở link tải…';
      await launchUrl(Uri.parse(r.apk), mode: LaunchMode.externalApplication);
    }
  }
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
