import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;

import 'package:flutter/material.dart';

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'main.dart';

class Release {
  final int build;
  final String name, apk;
  Release(this.build, this.name, this.apk);
}

/// Đuôi tệp APK hợp với máy này (APK tách theo loại chip: arm64-v8a / armeabi-v7a / x86_64).
String get deviceAbi => switch (Abi.current()) {
  Abi.androidArm => 'armeabi-v7a',
  Abi.androidX64 => 'x86_64',
  _ => 'arm64-v8a',
};

/// Bản Android mới nhất trên GitHub Releases (tag android-1.0.N, N = số build). Có APK riêng cho loại máy thì lấy tệp đó.
Release? latestRelease(List releases, [String? abi]) {
  Release? best;
  for (final r in releases.whereType<Map>()) {
    final m = RegExp(r'^android-\d+\.\d+\.(\d+)$').firstMatch('${r['tag_name']}');
    final apks = (r['assets'] as List? ?? []).whereType<Map>().map((a) => '${a['browser_download_url']}').where((u) => u.endsWith('.apk'));
    final apk = apks.where((u) => abi != null && u.endsWith('-$abi.apk')).firstOrNull ?? apks.firstOrNull;
    if (m == null || apk == null || r['draft'] == true) continue;
    final b = int.parse(m[1]!);
    if (best == null || b > best.build) best = Release(b, '${r['tag_name']}'.replaceFirst('android-', ''), apk);
  }
  return best;
}

/// Phần "đã cập nhật gì" trong ghi chú bản phát hành (trước dòng ---, sau đó là hướng dẫn cài tay).
String releaseNotes(String body) {
  final parts = body.split(RegExp(r'\r?\n---'));
  return parts.length < 2 ? '' : parts.first.trim(); // bản cũ chỉ có hướng dẫn cài tay
}

class Updater {
  static final state = ValueNotifier('');
  static Release? available;

  /// Bản mới nhất trên GitHub lúc này (bản Windows cũng nằm chung danh sách → lấy 100 bản).
  static Future<Release?> fetchLatest() async {
    final r = await client
        .get(Uri.parse('https://api.github.com/repos/vanxharu/quan-ly-page/releases?per_page=100'), headers: {'accept': 'application/vnd.github+json'})
        .timeout(httpTimeout);
    final body = r.statusCode == 200 ? jsonDecode(r.body) : null; // vd hết lượt gọi GitHub: trả Map lỗi, không phải danh sách
    if (body is! List) throw Exception('GitHub trả lỗi HTTP ${r.statusCode}');
    return latestRelease(body, deviceAbi);
  }

  static Future<void> check({bool silent = false}) async {
    state.value = 'Đang kiểm tra…';
    try {
      final info = await PackageInfo.fromPlatform();
      final latest = await fetchLatest();
      // APK tách theo loại máy có mã phiên bản = 1000 × loại + số build.
      final mine = (int.tryParse(info.buildNumber) ?? 0) % 1000;
      if (latest != null && latest.build > mine) {
        available = latest;
        state.value = 'Có bản mới ${latest.name} (đang dùng ${info.version})';
        // "Để sau" một bản thì không hỏi lại mỗi lần mở app, chỉ hỏi khi có bản mới hơn nữa.
        if (silent && ((await SharedPreferences.getInstance()).getInt('skipUpdate') ?? 0) < latest.build) _prompt(latest);
      } else {
        available = null;
        state.value = 'Đang dùng bản mới nhất (${info.version})';
      }
    } catch (e) {
      state.value = 'Không kiểm tra được cập nhật: ${'$e'.replaceFirst('Exception: ', '')}';
    }
  }

  /// Mở app lần đầu sau khi cập nhật: báo bản này có gì mới. "Không hiện nữa" thì chỉ hiện lại ở bản sau.
  static Future<void> whatsNew() async {
    final prefs = await SharedPreferences.getInstance();
    final v = (await PackageInfo.fromPlatform()).version;
    if (prefs.getString('seenNotes') == v) return;
    var notes = '';
    try {
      final r = await client
          .get(Uri.parse('https://api.github.com/repos/vanxharu/quan-ly-page/releases/tags/android-$v'), headers: {'accept': 'application/vnd.github+json'})
          .timeout(httpTimeout);
      if (r.statusCode == 200) notes = releaseNotes('${(jsonDecode(r.body) as Map)['body'] ?? ''}');
    } catch (_) {} // không hỏi được GitHub: vẫn báo số bản
    final ctx = navKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    showDialog(
      context: ctx,
      builder: (c) => AlertDialog(
        title: Text('Đã cập nhật bản $v'),
        content: SingleChildScrollView(child: Text(notes.isEmpty ? 'App đã lên bản $v.' : 'Có gì mới:\n$notes')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng')),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              prefs.setString('seenNotes', v);
            },
            child: const Text('Không hiện nữa'),
          ),
        ],
      ),
    );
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
          TextButton(
            onPressed: () {
              Navigator.pop(c);
              SharedPreferences.getInstance().then((p) => p.setInt('skipUpdate', r.build));
            },
            child: const Text('Để sau'),
          ),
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

  static const _ch = MethodChannel('quanlypage/update');
  static bool _busy = false;

  /// Tệp APK đã tải xong của bản này (giữ lại: thoát ra rồi bấm Cập nhật lại thì cài ngay, khỏi tải lại).
  static Future<File> _file(Release r) async => File('${await _ch.invokeMethod<String>('dir')}/QuanLyPage-${r.build}.apk');

  /// Tải APK trong app (hiện %), xong mở trình cài đặt của Android. Lỗi → hiện lỗi + nút tải bằng trình duyệt.
  static Future<void> install(Release r) async {
    if (_busy) return;
    _busy = true;
    // Bấm Cập nhật lúc nào cũng lấy bản mới nhất lúc đó (bản tìm thấy khi mở app có thể đã cũ vì vừa ra bản khác).
    state.value = 'Đang tìm bản mới nhất…';
    try {
      final now = await fetchLatest();
      if (now != null && now.build > r.build) r = available = now;
    } catch (_) {} // không hỏi được GitHub: tải bản đã biết
    final ctx = navKey.currentContext;
    if (ctx != null) {
      showDialog(
        context: ctx,
        builder: (c) => AlertDialog(
          title: Text('Cập nhật ${r.name}'),
          content: ValueListenableBuilder(valueListenable: state, builder: (_, s, _) => Text(s)),
          actions: [
            ValueListenableBuilder(
              valueListenable: state,
              builder: (_, s, _) => s.startsWith('Lỗi')
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () => launchUrl(Uri.parse(r.apk), mode: LaunchMode.externalApplication),
                          child: const Text('Tải bằng trình duyệt'),
                        ),
                        FilledButton(
                          onPressed: () {
                            Navigator.pop(c);
                            install(r);
                          },
                          child: const Text('Thử lại'),
                        ),
                      ],
                    )
                  // Tệp đã tải giữ lại: bấm lại chỉ mở trình cài đặt, không tải lại.
                  : s.startsWith('Đã tải xong') || s.startsWith('Bật "Cho phép')
                  ? FilledButton(
                      onPressed: () {
                        Navigator.pop(c);
                        install(r);
                      },
                      child: const Text('Cài đặt'),
                    )
                  : const SizedBox.shrink(),
            ),
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Ẩn')),
          ],
        ),
      );
    }
    try {
      final f = await _file(r);
      if (!await f.exists()) {
        // Xoá bản cũ đã tải, tải vào .part rồi mới đổi tên: tệp dở dang không bị coi là xong.
        for (final old in f.parent.listSync().whereType<File>()) {
          old.deleteSync();
        }
        final part = File('${f.path}.part');
        // Mạng rớt giữa chừng: 30 giây không có dữ liệu thì báo lỗi, không treo mãi ở "Đang tải…".
        const stall = Duration(seconds: 30);
        final cl = http.Client();
        var got = 0, total = 0;
        try {
          final res = await cl.send(http.Request('GET', Uri.parse(r.apk))).timeout(stall);
          if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
          total = res.contentLength ?? 0;
          final sink = part.openWrite();
          try {
            await for (final chunk in res.stream.timeout(stall)) {
              sink.add(chunk);
              got += chunk.length;
              state.value = total > 0 ? 'Đang tải bản ${r.name}… ${got * 100 ~/ total}%' : 'Đang tải bản ${r.name}… ${got ~/ 1048576} MB';
            }
          } finally {
            await sink.close();
          }
        } on TimeoutException {
          throw Exception('mạng chậm hoặc mất kết nối khi tải, bấm Thử lại');
        } finally {
          cl.close();
        }
        if (total > 0 && got != total) throw Exception('tải thiếu dữ liệu');
        await part.rename(f.path);
      }
      state.value =
          'Đã tải xong bản ${r.name}, bấm Cài đặt để cập nhật. Android báo "Không cài được ứng dụng": bản đang dùng ký khác khoá, gỡ app cũ rồi cài lại.';
      if (await _ch.invokeMethod<String>('install', f.path) == 'permission') {
        state.value = 'Bật "Cho phép từ nguồn này" cho Quản lý Page, quay lại rồi bấm Cập nhật lần nữa (không phải tải lại)';
      }
    } catch (e) {
      // Không tự mở trình duyệt nữa: hiện lỗi để biết hỏng ở đâu, muốn thì bấm "Tải bằng trình duyệt".
      state.value = 'Lỗi cập nhật: ${e is PlatformException ? e.message ?? e.code : e}';
    } finally {
      _busy = false;
    }
  }
}

class UpdateTile extends StatelessWidget {
  const UpdateTile({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Updater.state,
    builder: (_, s, _) => ListTile(
      title: Text(s.isEmpty ? 'Chưa kiểm tra' : s),
      trailing: Updater.available != null
          ? FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(56, 36)),
              onPressed: () => Updater.install(Updater.available!),
              child: const Text('Cập nhật'),
            )
          : OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(56, 36)),
              onPressed: () => Updater.check(),
              child: const Text('Kiểm tra'),
            ),
    ),
  );
}
