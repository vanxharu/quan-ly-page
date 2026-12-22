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
import 'sha256.dart';
import 'theme.dart';

class Release {
  final int build;
  final String name, apk;

  /// SHA-256 (hex) GitHub công bố cho tệp APK; '' = bản cũ chưa có, bỏ qua bước so.
  final String sha256;
  Release(this.build, this.name, this.apk, [this.sha256 = '']);
}

/// "sha256:abc…" (trường digest của tệp trên GitHub) → "abc…"; dạng khác → ''.
String assetSha256(Object? digest) {
  final m = RegExp(r'^sha256:([0-9a-fA-F]{64})$').firstMatch('${digest ?? ''}');
  return m == null ? '' : m[1]!.toLowerCase();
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
    final apks = (r['assets'] as List? ?? []).whereType<Map>().where((a) => '${a['browser_download_url']}'.endsWith('.apk'));
    final apk = apks.where((a) => abi != null && '${a['browser_download_url']}'.endsWith('-$abi.apk')).firstOrNull ?? apks.firstOrNull;
    if (m == null || apk == null || r['draft'] == true) continue;
    final b = int.parse(m[1]!);
    if (best == null || b > best.build) {
      best = Release(b, '${r['tag_name']}'.replaceFirst('android-', ''), '${apk['browser_download_url']}', assetSha256(apk['digest']));
    }
  }
  return best;
}

/// Phần "đã cập nhật gì" trong ghi chú bản phát hành (trước dòng ---, sau đó là hướng dẫn cài tay).
String releaseNotes(String body) {
  final parts = body.split(RegExp(r'\r?\n---'));
  return parts.length < 2 ? '' : parts.first.trim(); // bản cũ chỉ có hướng dẫn cài tay
}

/// Số build từ tên bản "1.0.202" → 202 (không đọc được → 0).
int buildOf(String version) => int.tryParse(version.split('.').last) ?? 0;

class ChangelogEntry {
  final int build;
  final String name, notes;
  final DateTime? date;
  ChangelogEntry(this.build, this.name, this.notes, this.date);
}

/// Nhật ký thay đổi của app Android: mỗi bản có ghi chú "có gì mới", bản mới nhất trước. Bỏ bản nháp, bản Windows, bản chỉ có hướng dẫn cài tay.
List<ChangelogEntry> changelog(List releases) {
  final out = <ChangelogEntry>[];
  for (final r in releases.whereType<Map>()) {
    final m = RegExp(r'^android-(\d+\.\d+\.(\d+))$').firstMatch('${r['tag_name']}');
    if (m == null || r['draft'] == true) continue;
    final notes = releaseNotes('${r['body'] ?? ''}');
    if (notes.isEmpty) continue;
    out.add(ChangelogEntry(int.parse(m[2]!), m[1]!, notes, DateTime.tryParse('${r['published_at'] ?? ''}')?.toLocal()));
  }
  return out..sort((a, b) => b.build - a.build);
}

/// Hộp nhật ký thay đổi: từng bản một mục, bản sau [newSince] gắn nhãn "Mới", bản [mine] gắn "Đang dùng".
/// Có [onDismiss] thì thêm nút "Không hiện nữa" (dùng khi tự hiện sau cập nhật).
void showChangelog(BuildContext context, List<ChangelogEntry> log, {String title = 'Nhật ký thay đổi', int mine = 0, int? newSince, VoidCallback? onDismiss}) {
  Widget tag(String t, Color c) => Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(color: c.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
    child: Text(t, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c)),
  );
  String day(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  showDialog(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: log.isEmpty
            ? Text(mine > 0 ? 'Chưa có ghi chú thay đổi cho bản 1.0.$mine.' : 'Chưa có ghi chú thay đổi.')
            : ListView.separated(
                shrinkWrap: true,
                itemCount: log.length,
                separatorBuilder: (_, _) => const Divider(height: 24),
                itemBuilder: (_, i) {
                  final e = log[i];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Wrap: tên bản + nhãn + ngày tự xuống dòng khi màn hẹp, không tràn.
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        runSpacing: 4,
                        children: [
                          Text('Bản ${e.name}', style: TextStyle(fontWeight: FontWeight.w800, color: e.build == mine || (newSince != null && e.build > newSince) ? Bs.blue : Bs.text2)),
                          if (newSince != null && e.build > newSince) tag('Mới', Bs.blue),
                          if (e.build == mine) tag('Đang dùng', Bs.green),
                          if (mine > 0 && e.build > mine) tag('Chưa cài', Bs.amber),
                          if (e.date != null)
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(day(e.date!), style: const TextStyle(fontSize: 12, color: Bs.text2)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ReleaseNotesView(e.notes),
                    ],
                  );
                },
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng')),
        if (onDismiss != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              onDismiss();
            },
            child: const Text('Không hiện nữa'),
          ),
      ],
    ),
  );
}

class Updater {
  static final state = ValueNotifier('');
  static Release? available;

  /// Bản mới nhất trên GitHub lúc này (bản Windows cũng nằm chung danh sách → lấy 100 bản).
  static Future<Release?> fetchLatest() async => latestRelease(await fetchReleases(), deviceAbi);

  static Future<void> check({bool silent = false}) async {
    state.value = 'Đang kiểm tra…';
    try {
      final info = await PackageInfo.fromPlatform();
      final latest = await fetchLatest();
      final mine = await _myBuild();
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
      state.value = 'Không kiểm tra được cập nhật: ${friendlyError(e).replaceFirst('Exception: ', '')}';
    }
  }

  /// Toàn bộ bản phát hành trên GitHub (app Android và Windows chung một danh sách).
  static Future<List> fetchReleases() async {
    final r = await client
        .get(Uri.parse('https://api.github.com/repos/vanxharu/quan-ly-page/releases?per_page=100'), headers: {'accept': 'application/vnd.github+json'})
        .timeout(httpTimeout);
    final body = r.statusCode == 200 ? jsonDecode(r.body) : null; // vd hết lượt gọi GitHub: trả Map lỗi, không phải danh sách
    if (body is! List) throw Exception('GitHub trả lỗi HTTP ${r.statusCode}');
    return body;
  }

  /// Số build của bản đang cài, lấy từ tên bản "1.0.N": mã phiên bản của APK tách theo loại máy là 1000 × loại + N,
  /// lấy dư 1000 thì từ bản 1.0.1000 sẽ ra 0 và app đòi cập nhật mãi.
  static Future<int> _myBuild() async => buildOf((await PackageInfo.fromPlatform()).version);

  /// Mở app lần đầu sau khi cập nhật: hiện nhật ký thay đổi, các bản chưa xem được đánh dấu "Mới".
  /// "Không hiện nữa" thì chỉ hiện lại ở bản sau.
  static Future<void> whatsNew() async {
    final prefs = await SharedPreferences.getInstance();
    final v = (await PackageInfo.fromPlatform()).version;
    final seen = prefs.getString('seenNotes');
    if (seen == v) return;
    final mine = await _myBuild();
    List<ChangelogEntry> log = [];
    try {
      log = changelog(await fetchReleases());
    } catch (_) {} // không hỏi được GitHub: vẫn báo số bản
    final ctx = navKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    showChangelog(
      ctx,
      log.where((e) => e.build <= mine).toList(),
      title: 'Đã cập nhật bản $v',
      mine: mine,
      // Chưa từng xem (cài mới): chỉ bản đang dùng là "Mới".
      newSince: seen == null ? mine - 1 : buildOf(seen),
      onDismiss: () => prefs.setString('seenNotes', v),
    );
  }

  /// Mở nhật ký thay đổi từ Cài đặt: tải danh sách bản rồi hiện.
  static Future<void> openChangelog(BuildContext context) async {
    List<ChangelogEntry> log;
    int mine;
    try {
      mine = await _myBuild();
      log = changelog(await fetchReleases());
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không tải được nhật ký thay đổi: ${friendlyError(e).replaceFirst('Exception: ', '')}')));
      }
      return;
    }
    if (context.mounted) showChangelog(context, log, mine: mine);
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
    if (ctx != null && ctx.mounted) {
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
        final hash = Sha256();
        try {
          final res = await cl.send(http.Request('GET', Uri.parse(r.apk))).timeout(stall);
          if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
          total = res.contentLength ?? 0;
          final sink = part.openWrite();
          try {
            await for (final chunk in res.stream.timeout(stall)) {
              sink.add(chunk);
              hash.add(chunk);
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
        // Tệp tải về phải đúng mã băm GitHub công bố: hỏng / bị tráo thì xoá, không mở trình cài.
        if (r.sha256.isNotEmpty && hash.hex() != r.sha256) {
          await part.delete().catchError((_) => part);
          throw Exception('tệp tải về bị hỏng (không khớp mã kiểm tra), bấm Thử lại');
        }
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

class ChangelogTile extends StatelessWidget {
  const ChangelogTile({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    title: const Text('Nhật ký thay đổi'),
    subtitle: const Text('Các bản đã ra và có gì mới'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Updater.openChangelog(context),
  );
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


/// Nhóm trong ghi chú bản: tiêu đề → màu, biểu tượng.
const notesSections = {
  'TÍNH NĂNG MỚI': (Bs.green, Icons.auto_awesome),
  'CẢI TIẾN': (Bs.blue, Icons.trending_up),
  'SỬA LỖI': (Bs.red, Icons.build_circle_outlined),
  'THAY ĐỔI KHÁC': (Bs.text2, Icons.more_horiz),
};

/// Một dòng ghi chú: tiêu đề nhóm (null nếu không phải) hoặc ý gạch đầu dòng.
({String? section, String text}) parseNotesLine(String line) {
  final t = line.trim();
  if (notesSections.containsKey(t.toUpperCase())) return (section: t.toUpperCase(), text: t);
  return (section: null, text: t.replaceFirst(RegExp(r'^[•\-]\s*'), ''));
}

/// Một ý ghi chú tách thành: phần giới thiệu, "Trước" (lỗi cũ), "Sau" (đã sửa). Không có thì before/after rỗng.
/// Nhận cả cách viết "Trước: …" / "Sau: …" và câu văn "… Trước đây … Nay …".
({String intro, String before, String after}) splitBeforeAfter(String text) {
  String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  final b = RegExp(r'(?:^|(?<=[.:;]\s)|(?<=\n))(?:[Tt]rước đây|Trước:)\s*,?\s*').firstMatch(text);
  if (b == null) return (intro: text.trim(), before: '', after: '');
  final rest = text.substring(b.end);
  final a = RegExp(r'(?<=[.;]\s|\n)(?:[Nn]ay|Sau:)\s*,?\s*').firstMatch(rest);
  return (
    intro: text.substring(0, b.start).trim(),
    before: cap((a == null ? rest : rest.substring(0, a.start)).trim()),
    after: a == null ? '' : cap(rest.substring(a.end).trim()),
  );
}

/// Chữ có **nhấn mạnh** (đậm, nền vàng nhạt); [lead]: tô đậm phần trước dấu ":" đầu tiên (chủ đề của ý) nếu ngắn.
List<TextSpan> notesSpans(String text, {Color? color, bool lead = false}) {
  final out = <TextSpan>[];
  var t = text;
  final c = lead ? t.indexOf(': ') : -1;
  if (c > 0 && c <= 60) {
    out.add(TextSpan(text: t.substring(0, c + 1), style: TextStyle(fontWeight: FontWeight.w700, color: color)));
    t = t.substring(c + 1);
  }
  var i = 0;
  for (final m in RegExp(r'\*\*(.+?)\*\*').allMatches(t)) {
    if (m.start > i) out.add(TextSpan(text: t.substring(i, m.start), style: TextStyle(color: color)));
    out.add(TextSpan(
      text: m[1],
      style: TextStyle(fontWeight: FontWeight.w800, color: color ?? Bs.text, backgroundColor: const Color(0x33FFC400)),
    ));
    i = m.end;
  }
  if (i < t.length) out.add(TextSpan(text: t.substring(i), style: TextStyle(color: color)));
  return out;
}

/// Dòng "Trước" / "Sau": nhãn màu + cả câu cùng màu.
Widget _beforeAfterLine(String label, String text, Color c, IconData icon) => Container(
  margin: const EdgeInsets.only(top: 6),
  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
  decoration: BoxDecoration(
    color: c.withValues(alpha: .07),
    border: Border(left: BorderSide(color: c, width: 3)),
    borderRadius: BorderRadius.circular(4),
  ),
  child: Text.rich(
    TextSpan(children: [
      WidgetSpan(alignment: PlaceholderAlignment.middle, child: Icon(icon, size: 15, color: c)),
      TextSpan(text: ' $label: ', style: TextStyle(fontWeight: FontWeight.w800, color: c)),
      ...notesSpans(text, color: c),
    ]),
    style: const TextStyle(height: 1.35),
  ),
);
/// Gom dòng ghi chú thành từng mục: dòng "Trước: …" / "Sau: …" (hay dòng tiếp không có dấu "•") nối vào ý ngay trên.
List<String> notesItems(String notes) {
  final out = <String>[];
  for (final raw in notes.split('\n')) {
    final t = raw.trim();
    if (t.isEmpty) continue;
    final cont = out.isNotEmpty && parseNotesLine(t).section == null && !RegExp(r'^[•\-]').hasMatch(t) && parseNotesLine(out.last).section == null;
    if (cont) {
      out[out.length - 1] = '${out.last}\n$t';
    } else {
      out.add(t);
    }
  }
  return out;
}

/// Ghi chú bản có màu: tiêu đề nhóm thành nhãn màu kèm biểu tượng, mỗi ý có chấm màu của nhóm.
class ReleaseNotesView extends StatelessWidget {
  final String notes;
  const ReleaseNotesView(this.notes, {super.key});
  @override
  Widget build(BuildContext context) {
    var color = Bs.blue;
    final kids = <Widget>[];
    for (final raw in notesItems(notes)) {
      final l = parseNotesLine(raw);
      if (l.section != null) {
        final (c, icon) = notesSections[l.section]!;
        color = c;
        kids.add(Padding(
          padding: EdgeInsets.only(top: kids.isEmpty ? 4 : 12, bottom: 4),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: c.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 15, color: c),
              const SizedBox(width: 5),
              Text(l.section!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: c, letterSpacing: .3)),
            ]),
          ),
        ));
        continue;
      }
      kids.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 8),
            child: Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          ),
          Expanded(
            child: Builder(builder: (_) {
              final p = splitBeforeAfter(l.text);
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (p.intro.isNotEmpty) Text.rich(TextSpan(children: notesSpans(p.intro, lead: true)), style: const TextStyle(height: 1.35)),
                if (p.before.isNotEmpty) _beforeAfterLine('Trước', p.before, Bs.red, Icons.close_rounded),
                if (p.after.isNotEmpty) _beforeAfterLine('Sau', p.after, Bs.green, Icons.check_rounded),
              ]);
            }),
          ),
        ]),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: kids);
  }
}
