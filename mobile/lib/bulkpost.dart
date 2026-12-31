// Tạo nhiều bài cho nhiều Page một lần (ChatGPT hoặc soạn tay), rồi đăng ngay tất cả hoặc tự xếp vào giờ vàng và hẹn.
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'assets.dart' show autoOrderNewPost;
import 'baostar.dart' show BaostarStore, usdRate;
import 'cflog.dart';
import 'goldtime.dart';
import 'gpt.dart';
import 'gptweb.dart';
import 'inbox.dart' show hm;
import 'main.dart';
import 'msgbutton.dart' show bookedTimes;
import 'post.dart';
import 'posts.dart';
import 'taskbar.dart';
import 'promo.dart';
import 'theme.dart';

class BulkItem {
  FbPage page;
  final TextEditingController text;
  Uint8List? image;
  DateTime? at;
  String error = '';
  // Bài tạo khi bật "Tạo ảnh": chưa có ảnh (tạo ảnh lỗi) thì không cho hẹn, tránh lên bài thiếu ảnh.
  bool wantImage = false;
  String topic = ''; // chủ đề đã giao cho AI, dùng lại khi bấm Tạo lại bài
  bool unsure = false; // lần đăng trước rớt mạng, bài có thể đã lên: hỏi kỹ trước khi đăng lại
  BulkItem(this.page, String t, {this.image, this.at}) : text = TextEditingController(text: t);
}

/// Hẹn ([instant]: đăng ngay, bỏ qua giờ hẹn) lần lượt [todo] lên Facebook qua [publish]. Giờ hẹn được kiểm lại ngay trước mỗi bài (hộp thoại xác nhận
/// và các bài trước có thể làm giờ hẹn quá sát). Bài thành công gọi [onDone] ngay (bỏ khỏi danh sách + lưu nháp),
/// nên thoát màn hình hay lỗi giữa chừng cũng không hẹn trùng khi bấm lại. Trả về số bài hẹn được.
Future<int> scheduleEach(
  List<BulkItem> todo,
  Future<void> Function(BulkItem i, String text) publish, {
  required void Function(BulkItem i) onDone,
  required void Function(BulkItem i, String error) onError,
  void Function(int k)? onStart,
  DateTime Function()? now,
  bool instant = false,
}) async {
  var ok = 0;
  // Chụp chữ trước: màn hình đóng giữa chừng thì ô soạn bị dispose.
  final texts = [for (final i in todo) i.text.text.trim()];
  for (final (k, i) in todo.indexed) {
    onStart?.call(k);
    final err = instant
        ? null
        : i.at == null
        ? 'Chưa chọn giờ đăng.'
        : scheduleTimeError(i.at!, now?.call());
    if (err != null) {
      onError(i, err);
      continue;
    }
    try {
      await publish(i, texts[k]);
    } catch (e) {
      onError(i, postError(e));
      continue;
    }
    ok++;
    onDone(i);
  }
  return ok;
}

/// Bài [id] trên Facebook đã có ảnh chưa. Đọc lỗi (mạng, bài có nút chưa đọc được) → coi như có, không báo nhầm.
Future<bool> postHasPicture(FbPage p, String id) async {
  try {
    final j = await fbGet('/$id', p.token, {'fields': 'full_picture'});
    return '${j['full_picture'] ?? ''}'.isNotEmpty;
  } catch (_) {
    return true;
  }
}

/// Chủ đề cho bài thứ [k] (đếm chung mọi Page): mỗi dòng một chủ đề, dùng vòng lại khi hết.
/// Page có nhiều bài: nhắc ChatGPT viết khác các bài trước của Page đó.
String bulkTopic(List<String> topics, int k, int nth, int perPage) {
  final base = topics.isEmpty ? '' : topics[k % topics.length];
  if (perPage <= 1) return base;
  final hint = 'Đây là bài ${nth + 1}/$perPage cho Page này: chọn góc nhìn, mở bài và kêu gọi khác hẳn các bài còn lại.';
  return base.isEmpty ? hint : '$base. $hint';
}

/// Giờ vàng cho từng bài: bài thứ n của mỗi Page vào giờ vàng trống thứ n sắp tới (các Page đăng cùng khung giờ).
/// [booked]: bài đã hẹn trên máy chủ theo Page, khung đã có bài của Page đó thì bỏ qua.
List<DateTime> goldenTimesFor(List<String> pageIds, List<int> golden, {DateTime? now, Map<String, List<DateTime>> booked = const {}}) {
  final count = <String, int>{};
  for (final id in pageIds) {
    count[id] = (count[id] ?? 0) + 1;
  }
  final most = count.values.fold(0, (a, b) => a > b ? a : b);
  final busy = booked.values.fold(0, (a, l) => max(a, l.length));
  final slots = nextGoldenSlots(golden, most + busy + 1, now: now);
  final seen = <String, int>{};
  int next(String id) {
    var k = (seen[id] ?? -1) + 1;
    while (k < slots.length - 1 && slotTaken(slots, k, booked[id] ?? const [])) {
      k++;
    }
    return seen[id] = k;
  }

  return [for (final id in pageIds) slots[next(id)]];
}

/// Giờ ngẫu nhiên trong khung giờ vàng: bài rơi vào một phút bất kỳ trong [goldenWindow] phút kể từ giờ vàng
/// (19:30 → 19:30–20:14), không đăng đúng phút tròn giống nhau mỗi ngày như máy.
const goldenWindow = 45;

/// Hai bài bất kỳ (kể cả khác Page, cùng tài khoản) cách nhau ít nhất chừng này phút: nhiều Page đăng cùng một phút
/// dễ bị Facebook coi là spam / tự động.
const postGap = 7;

/// Chọn một phút ngẫu nhiên trong khung giờ vàng bắt đầu lúc [slot], cách mọi giờ trong [others] ít nhất [postGap] phút.
/// Khung đã kín thì lấy ngay sau bài muộn nhất cuối khung (vẫn giữ khoảng cách).
DateTime randomInWindow(DateTime slot, Iterable<DateTime> others, Random rng) {
  bool free(DateTime t) => others.every((o) => t.difference(o).inMinutes.abs() >= postGap);
  final ok = [
    for (var m = 0; m < goldenWindow; m++)
      if (free(slot.add(Duration(minutes: m)))) slot.add(Duration(minutes: m)),
  ];
  if (ok.isNotEmpty) return ok[rng.nextInt(ok.length)];
  var t = slot.add(const Duration(minutes: goldenWindow));
  while (!free(t)) {
    t = t.add(const Duration(minutes: 1));
  }
  return t.add(Duration(minutes: rng.nextInt(4)));
}

/// Như [goldenTimesFor] (bài thứ n của mỗi Page vào giờ vàng thứ n) nhưng mỗi bài một phút ngẫu nhiên trong khung giờ vàng,
/// các bài cách nhau ít nhất [postGap] phút, thứ tự các Page trong mỗi khung cũng ngẫu nhiên. Bấm lại là ra giờ khác.
List<DateTime> randomGoldenTimesFor(List<String> pageIds, List<int> golden, {DateTime? now, Random? rng, Map<String, List<DateTime>> booked = const {}}) {
  final r = rng ?? Random();
  final base = goldenTimesFor(pageIds, golden, now: now, booked: booked);
  final out = List<DateTime?>.filled(pageIds.length, null), placed = <DateTime>[for (final l in booked.values) ...l];
  // Xếp theo khung giờ, trong mỗi khung đảo thứ tự Page.
  final order = [for (var i = 0; i < base.length; i++) i]..shuffle(r);
  order.sort((a, b) => base[a].compareTo(base[b]));
  for (final i in order) {
    placed.add(out[i] = randomInWindow(base[i], placed, r));
  }
  return out.cast<DateTime>();
}

/// Một bài trong bảng tiến trình "Hẹn tất cả" / "Đăng ngay" ([at] null): wait chờ | run đang hẹn | ok đã hẹn | err lỗi.
class SchedRow {
  final FbPage page;
  final DateTime? at;
  String state = 'wait', error = '';
  SchedRow(this.page, this.at);
}

/// Bảng tiến trình chi tiết khi bấm "Hẹn tất cả": thanh tiến trình, Page đang hẹn (logo + tên + giờ) và trạng thái từng bài.
/// Bấm Ẩn vẫn hẹn tiếp ở nền.
class SchedProgressDialog extends StatelessWidget {
  final List<SchedRow> rows;
  final ValueListenable<int> tick;
  final bool instant;
  const SchedProgressDialog({super.key, required this.rows, required this.tick, this.instant = false});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: tick,
    builder: (c, _, _) {
      final n = rows.length, done = rows.where((r) => r.state == 'ok' || r.state == 'err').length;
      final cur = rows.where((r) => r.state == 'run').firstOrNull;
      Widget mark(SchedRow r) => switch (r.state) {
        'run' => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        'ok' => const Icon(Icons.check_circle, color: Bs.green, size: 20),
        'err' => const Icon(Icons.error, color: Bs.red, size: 20),
        _ => const Icon(Icons.schedule, color: Bs.text2, size: 20),
      };
      return AlertDialog(
        title: Text(done < n ? 'Đang ${instant ? 'đăng' : 'hẹn'} $n bài' : 'Đã chạy xong $n bài'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (cur != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      avatar(cur.page.picture, cur.page.name, r: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              cur.page.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(instant ? 'Đang đăng…' : 'Đang đăng hẹn${cur.at == null ? '' : ' lúc ${slotLabel(cur.at!)}'}…', style: const TextStyle(color: Bs.text2, fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              GenProgress(value: n == 0 ? 1 : done / n, label: cur == null ? 'Xong $done/$n bài' : 'Bài ${rows.indexOf(cur) + 1}/$n'),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in rows)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: avatar(r.page.picture, r.page.name, r: 14),
                        title: Text(r.page.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          r.state == 'err' ? r.error : (r.at == null ? '' : slotLabel(r.at!)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: r.state == 'err' ? Bs.red : Bs.text2, fontSize: 12),
                        ),
                        trailing: mark(r),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(done < n ? 'Ẩn (vẫn ${instant ? 'đăng' : 'hẹn'} tiếp)' : 'Đóng'))],
      );
    },
  );
}

class BulkPostScreen extends StatefulWidget {
  const BulkPostScreen({super.key, this.onInstant});
  final VoidCallback? onInstant; // đã chọn Đăng ngay: màn mở nó không cần chuyển sang thẻ Đã lên lịch
  @override
  State<BulkPostScreen> createState() => _BulkPostScreenState();
}

class _BulkPostScreenState extends State<BulkPostScreen> {
  final chosen = <String>{};
  final topics = TextEditingController();
  final promo = PromoForm();
  final items = <BulkItem>[];
  int perPage = 2;
  bool withImage = true, button = true;
  String working = ''; // việc đang chạy (hiện dưới nút), '' = rảnh
  double prog = 0; // tiến độ việc đang chạy (0–1), hiện thành thanh tiến trình
  bool stop = false;
  GptSettings gpt = GptSettings();
  GoldenHours golden = GoldenHours(defaultGoldenHours);

  List<FbPage> get pages {
    final seen = <String>{};
    return [
      for (final p in session.pages)
        if (seen.add(p.id)) p,
    ];
  }

  @override
  void initState() {
    super.initState();
    if (pages.isNotEmpty) chosen.add(pages.first.id);
    GptSettings.load().then((g) => mounted ? setState(() => gpt = g) : null);
    GoldenHours.load().then((g) => mounted ? setState(() => golden = g) : null);
    loadDraft();
    loadBooked();
  }

  /// Giờ các bài đã hẹn trên máy chủ theo Page: xếp bài mới tránh khung giờ vàng đã có bài. Lỗi mạng thì giữ như cũ.
  Map<String, List<DateTime>> _booked = {};
  Future<void> loadBooked() async {
    try {
      _booked = await bookedTimes(session.token ?? '');
    } catch (_) {}
  }

  @override
  void dispose() {
    saveDraft();
    topics.dispose();
    promo.dispose();
    for (final i in items) {
      i.text.dispose();
    }
    super.dispose();
  }

  // ── Bản nháp: bài đã tạo (chữ + ảnh + giờ) lưu trên máy, thoát màn hình không mất. ──
  Future<Directory> _dir() async => Directory('${(await getApplicationSupportDirectory()).path}/bulk-draft');

  /// Bỏ một bài khỏi danh sách và giải phóng ô soạn của nó (sau khung hình này, khi TextField đã gỡ listener).
  void dropItem(BulkItem i) {
    if (!items.remove(i)) return;
    if (!mounted) return; // dispose() của màn hình đã giải phóng mọi ô soạn
    WidgetsBinding.instance.addPostFrameCallback((_) => i.text.dispose());
  }

  // Các lần lưu nối đuôi nhau: hai lần chạy chồng (xoá thư mục / ghi tệp) làm hỏng bản nháp.

  // Chưa đọc xong bản nháp cũ thì không lưu: rời màn hình sớm sẽ ghi danh sách rỗng đè mất nháp.
  bool _draftLoaded = false;
  // Bài nháp của Page hiện không có trong danh sách (Page tạm mất quyền / chưa tải): giữ nguyên khi lưu, không xoá.
  final _otherPages = <DraftRow>[];

  Future<void> saveDraft() {
    if (!_draftLoaded) return bulkDraftSaving;
    final snap = <DraftRow>[for (final i in items) (page: i.page.id, text: i.text.text, image: i.image, at: i.at, want: i.wantImage, unsure: i.unsure, topic: i.topic), ..._otherPages];
    return bulkDraftSaving = bulkDraftSaving.then((_) async => writeDraftDir(await _dir(), snap, keep: session.token != null));
  }

  static Future<void>? _scheduling; // lượt "Hẹn tất cả" / "Đăng ngay" đang chạy (kể cả khi đã rời màn hình)
  static Future<void>? _generating; // lượt tạo bài đang chạy: rời màn rồi mở lại thì chờ bài đang tạo được cất vào nháp

  Future<void> loadDraft() async {
    // Rời màn khi đang hẹn rồi mở lại: chờ hẹn xong mới đọc nháp, không hiện lại bài đang hẹn (bấm Hẹn tất cả ra 2 bài).
    if (_scheduling case final run?) {
      setState(() => working = 'Đang gửi nốt loạt bài trước…');
      await run;
      if (mounted) setState(() => working = '');
    }
    if (_generating case final run?) {
      if (mounted) setState(() => working = 'Đang tạo nốt bài trước…');
      await run;
      if (mounted) setState(() => working = '');
    }
    try {
      await bulkDraftSaving; // màn hình trước vừa đóng còn đang lưu: chờ xong mới đọc (không đọc bản .old cũ)
      final rows = await readDraftDir(await _dir());
      final out = <BulkItem>[];
      for (final r in rows) {
        final page = pages.where((p) => p.id == r.page).firstOrNull;
        if (page == null) {
          _otherPages.add(r);
        } else {
          out.add(BulkItem(page, r.text, image: r.image, at: r.at)..wantImage = r.want..unsure = r.unsure..topic = r.topic);
        }
      }
      if (mounted && out.isNotEmpty) setState(() => items.insertAll(0, out));
    } catch (_) {
    } finally {
      _draftLoaded = true;
    }
  }

  void toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// Giờ vàng sắp tới mà Page này chưa có bài nào trong danh sách.
  DateTime nextFreeSlot(String pageId) {
    final used = [
      for (final i in items)
        if (i.page.id == pageId && i.at != null) i.at!,
      ...?_booked[pageId],
    ];
    final slots = nextGoldenSlots(golden.minutes, used.length + 1 + 50);
    // Khung giờ vàng đã có bài của Page này (giờ ngẫu nhiên nằm từ giờ vàng tới trước giờ vàng kế tiếp) thì sang khung sau.
    var k = 0;
    while (k < slots.length - 1 && slotTaken(slots, k, used)) {
      k++;
    }
    return randomInWindow(slots[k], [
      for (final i in items)
        if (i.at != null) i.at!,
      for (final l in _booked.values) ...l,
    ], Random());
  }

  /// Xếp lại giờ vàng cho mọi bài trong danh sách.
  void arrangeGolden() {
    final times = randomGoldenTimesFor([for (final i in items) i.page.id], golden.minutes, booked: _booked);
    setState(() {
      for (final (n, i) in items.indexed) {
        i.at = times[n];
      }
    });
    saveDraft();
    toast('Đã xếp lại giờ ngẫu nhiên trong khung giờ vàng, các bài cách nhau ít nhất $postGap phút. Bấm lại để ra giờ khác.');
  }

  Future<void> generate() async {
    final sel = pages.where((p) => chosen.contains(p.id)).toList();
    if (sel.isEmpty || working.isNotEmpty) return;
    if (gpt.useApi && gpt.apiKey.trim().isEmpty) return toast('Chưa có khoá OpenAI để viết bài: vào Đăng bài › ⚙, dán khoá hoặc chọn "ChatGPT" / "Cloudflare".');
    if (promo.missing case final m?) return toast(m);
    final offer = promo.take();
    final list = topics.text.split('\n').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
    final jobs = [
      for (var nth = 0; nth < perPage; nth++)
        for (final p in sel) (page: p, nth: nth),
    ];
    stop = false;
    cfLive.value = [];
    var made = 0;
    // Chạy tiếp khi ra ngoài app / tắt màn hình (thông báo "Đang tạo…"), báo một lần khi xong cả lượt.
    await GptWebScreenBg.start('Đang tạo ${jobs.length} bài…');
    final run = Completer<void>();
    _generating = run.future;
    try {
      for (final (k, job) in jobs.indexed) {
        if (stop || !mounted) break;
        setState(() {
          working = 'Đang tạo bài ${k + 1}/${jobs.length} cho ${job.page.name}…';
          prog = k / jobs.length;
        });
        cfJob = 'Bài ${k + 1}/${jobs.length} · ';
        await GptWebScreenBg.update(working);
        final topic = bulkTopic(list, k, job.nth, perPage);
        String? text;
        Uint8List? image;
        try {
          if (gpt.useApi || gpt.cloudText) {
            text = await gptWritePost(gpt..promo = offer, topic: topic, pageName: job.page.name, vary: offer == null);
          } else {
            final prompt = await freshPrompt(postMessages(gpt..promo = offer, topic, job.page.name), vary: offer == null);
            if (!mounted) break;
            final r = await Navigator.push<GptWebResult>(
              context,
              MaterialPageRoute(
                builder: (_) => GptWebScreen(
                  settings: gpt,
                  postPrompt: prompt,
                  makeImage: withImage && !gpt.cloudImage,
                  batchIndex: k,
                  batchCount: jobs.length,
                ),
              ),
            );
            if (r?.text == null) {
              // Quay lại giữa chừng: hỏi dừng hay tạo tiếp.
              if (!mounted) break;
              final go = await bsDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Dừng tạo bài?'),
                  content: Text('Đã tạo $made/${jobs.length} bài.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Dừng')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tạo tiếp')),
                  ],
                ),
              );
              if (go != true) break;
              continue;
            }
            text = r!.text;
            await rememberAiPost(text ?? '');
            image = r.image;
          }
          if (withImage && !stop && (gpt.useApi || gpt.cloudImage) && text!.trim().isNotEmpty) {
            if (mounted) {
              setState(() {
                working = 'Đang vẽ ảnh bài ${k + 1}/${jobs.length}…';
                prog = (k + 0.5) / jobs.length;
              });
            }
            image = await gptMakeImage(gpt..promo = offer, text);
          }
        } catch (e) {
          if (mounted) toast('Bài ${k + 1}: ${friendlyError(e)}');
        }
        if (text == null || text.trim().isEmpty) continue;
        if (!mounted) {
          // Đã rời màn khi bài đang tạo xong: cất bài (chữ + ảnh) vào nháp, mở lại Tạo nhiều bài là thấy; không tạo bài kế tiếp.
          final row = (page: job.page.id, text: text.trim(), image: image, at: nextFreeSlot(job.page.id), want: withImage, unsure: false, topic: topic);
          made++;
          await (bulkDraftSaving = bulkDraftSaving.then((_) async {
            final d = await _dir();
            await writeDraftDir(d, [...await readDraftDir(d).catchError((_) => <DraftRow>[]), row], keep: session.token != null);
          }));
          break;
        }
        made++;
        final at = nextFreeSlot(job.page.id);
        final item = BulkItem(job.page, text.trim(), image: image, at: at)..wantImage = withImage..topic = topic;
        if (withImage && image == null) item.error = 'Chưa có ảnh (tạo ảnh lỗi): bấm Thêm ảnh, hoặc Bỏ ảnh nếu muốn đăng không ảnh.';
        setState(() => items.add(item));
        saveDraft();
      }
    } finally {
      cfJob = '';
      _generating = null;
      run.complete();
      await GptWebScreenBg.stop(made > 0 ? 'Đã tạo xong $made bài. Bấm để mở app.' : '');
    }
    if (mounted) setState(() => working = '');
    if (mounted && made > 0) toast('Đã tạo $made bài, xếp sẵn vào giờ vàng. Xem lại rồi bấm Đăng ngay hoặc Hẹn tất cả.');
  }

  BulkItem? _redoing; // bài đang tạo lại (hiện tiến trình ngay trong thẻ bài đó)

  /// Tạo lại riêng bài hoặc ([image]) riêng ảnh của [i]; bản cũ giữ nguyên tới khi có bản mới, xong thì cho lấy lại.
  Future<void> redo(BulkItem i, {required bool image}) async {
    final oldText = i.text.text, oldImage = i.image, oldWant = i.wantImage, oldError = i.error, page = i.page, topic = i.topic;
    if (working.isNotEmpty) return;
    if (image && oldText.trim().isEmpty) return toast('Viết hoặc tạo bài trước, ảnh sẽ vẽ theo nội dung bài.');
    final byWeb = image ? !gpt.useApi && !gpt.cloudImage : !gpt.useApi && !gpt.cloudText;
    if (gpt.useApi && !(image && gpt.cloudImage) && gpt.apiKey.trim().isEmpty) return toast('Chưa có khoá OpenAI: vào Đăng bài › ⚙, dán khoá hoặc chọn "ChatGPT" / "Cloudflare".');
    if (promo.missing case final m?) return toast(m);
    final offer = promo.take();
    stop = false;
    cfLive.value = [];
    setState(() {
      _redoing = i;
      working = image ? 'Đang vẽ lại ảnh…' : 'Đang viết lại bài…';
    });
    final run = Completer<void>();
    _generating = run.future;
    String? newText;
    Uint8List? newImage;
    var done = '';
    try {
      await GptWebScreenBg.start(working);
      if (byWeb) {
        final prompt = image ? null : await freshPrompt(postMessages(gpt..promo = offer, topic, page.name), vary: offer == null);
        if (!mounted) return;
        final r = await Navigator.push<GptWebResult>(
          context,
          MaterialPageRoute(
            builder: (_) => GptWebScreen(settings: gpt..promo = offer, postPrompt: prompt, makeImage: image, imageFor: image ? oldText.trim() : null),
          ),
        );
        newText = image ? null : r?.text?.trim();
        newImage = image ? r?.image : null;
        if (newText?.isNotEmpty ?? false) await rememberAiPost(newText!);
      } else if (image) {
        newImage = await gptMakeImage(gpt..promo = offer, oldText.trim());
      } else {
        newText = (await gptWritePost(gpt..promo = offer, topic: topic, pageName: page.name, vary: offer == null)).trim();
      }
      if (newText?.isEmpty ?? false) newText = null;
      if (newText == null && newImage == null) return;
      done = image ? 'Đã vẽ lại ảnh. Bấm để mở app.' : 'Đã viết lại bài. Bấm để mở app.';
      if (!mounted) {
        // Đã rời màn: thay ngay trong nháp, mở lại Tạo nhiều bài là thấy.
        await (bulkDraftSaving = bulkDraftSaving.then((_) async {
          final d = await _dir(), rows = await readDraftDir(d);
          final at = rows.indexWhere((r) => r.page == page.id && r.text == oldText);
          if (at < 0) return;
          final r = rows[at];
          rows[at] = (page: r.page, text: newText ?? r.text, image: newImage ?? r.image, at: r.at, want: r.want, unsure: r.unsure, topic: r.topic);
          await writeDraftDir(d, rows, keep: session.token != null);
        }));
        return;
      }
      setState(() {
        if (newText != null) i.text.text = newText;
        if (newImage != null) {
          i.image = newImage;
          i.error = '';
        }
      });
      saveDraft();
      if (newImage != null && oldImage == null) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 15),
            persist: false,
            content: Text(image ? 'Đã có ảnh mới.' : 'Đã có bài mới.${i.image == null ? '' : ' Ảnh vẫn theo bài cũ, bấm Tạo lại ảnh nếu cần.'}'),
            action: SnackBarAction(
              label: image ? 'Lấy lại ảnh cũ' : 'Lấy lại bài cũ',
              onPressed: () {
                if (!mounted || working.isNotEmpty || !items.contains(i)) return;
                setState(() {
                  if (image) {
                    i.image = oldImage;
                    i.wantImage = oldWant;
                    i.error = oldError;
                  } else {
                    i.text.text = oldText;
                  }
                });
                saveDraft();
              },
            ),
          ),
        );
    } catch (e) {
      if (mounted) toast(friendlyError(e));
      done = 'Tạo lại bị lỗi. Bấm để mở app xem.';
    } finally {
      _generating = null;
      run.complete();
      if (mounted) {
        setState(() {
          _redoing = null;
          working = '';
        });
      }
      await GptWebScreenBg.stop(done);
    }
  }

  void addManual() {
    final p = pages.where((p) => chosen.contains(p.id)).firstOrNull ?? pages.firstOrNull;
    if (p == null) return;
    setState(() => items.add(BulkItem(p, '', at: nextFreeSlot(p.id))));
    saveDraft();
  }

  Future<void> scheduleAll({bool instant = false}) async {
    if (working.isNotEmpty) return;
    final run = Completer<void>();
    _scheduling = run.future;
    try {
      await _scheduleAll(instant);
    } finally {
      _scheduling = null;
      run.complete();
    }
  }

  Future<void> _scheduleAll(bool instant) async {
    final todo = items.where((i) => i.text.text.trim().isNotEmpty || i.image != null).toList();
    if (todo.isEmpty || working.isNotEmpty) return;
    for (final i in instant ? const <BulkItem>[] : todo) {
      final err = i.at == null ? 'Chưa chọn giờ đăng.' : scheduleTimeError(i.at!);
      if (err != null) {
        setState(() => i.error = err);
        return toast('Bài cho ${i.page.name}: $err');
      }
    }
    final noImg = todo.where((i) => i.wantImage && i.image == null).toList();
    if (noImg.isNotEmpty) {
      setState(() {
        for (final i in noImg) {
          i.error = 'Chưa có ảnh: bấm Thêm ảnh, hoặc Bỏ ảnh nếu muốn đăng không ảnh.';
        }
      });
      return toast('${noImg.length} bài chưa có ảnh (tạo ảnh lỗi). Thêm ảnh hoặc bấm Bỏ ảnh rồi ${instant ? 'đăng' : 'hẹn'} lại.');
    }
    final names = {for (final i in todo) i.page.name}.join(', ');
    final unsure = todo.where((i) => i.unsure).length;
    final warnTwice = unsure > 0 ? '\n\n⚠️ $unsure bài lần trước rớt mạng giữa chừng, có thể đã lên rồi. Xem Bài đã đăng trước, bài nào đã lên thì bỏ khỏi danh sách.' : '';
    final go = await bsDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${instant ? 'Đăng ngay' : 'Hẹn'} ${todo.length} bài lên Facebook?'),
        content: Text(instant
            ? 'Page: $names\nCác bài lên công khai lần lượt ngay bây giờ, không theo giờ đã xếp. Nhiều bài lên sát nhau có thể bị Facebook giảm hiển thị.$warnTwice'
            : 'Page: $names\nMáy chủ của app tự đăng đúng giờ đã chọn, kể cả khi tắt điện thoại. Xem, đổi giờ hoặc huỷ ở Bài đã lên lịch.$warnTwice'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(instant ? 'Đăng ngay' : 'Hẹn tất cả')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    if (instant) widget.onInstant?.call();
    // Đã xác nhận: đăng / hẹn hết kể cả khi người dùng rời màn hình giữa chừng; setState chỉ khi còn mounted.
    void update(VoidCallback f) => mounted ? setState(f) : f();
    final notes = <String>[]; // bài hẹn được nhưng chưa gắn được nút Gửi tin nhắn
    final autoNotes = <String>[];
    final imgNotes = <String>[]; // bài hẹn xong nhưng Facebook báo chưa có ảnh // tự lên đơn Baostar cho bài mới (Page bật ở Tài sản của tôi)
    final autos = <Future<void>>[]; // đăng ngay: đơn chạy nền, bài đã lên phải bỏ khỏi nháp ngay chứ không chờ Baostar
    Future<List<SmmService>>? svcs;
    // Bảng tiến trình chi tiết (logo Page, giờ, trạng thái từng bài); Ẩn thì vẫn hẹn tiếp.
    final rows = [for (final i in todo) SchedRow(i.page, instant ? null : i.at)];
    final tick = ValueNotifier(0);
    final task = AppTask('schedule', '${instant ? 'Đăng' : 'Hẹn'} ${todo.length} bài', todo.length);
    void mark(BulkItem i, String state, [String error = '']) {
      final r = rows[todo.indexOf(i)];
      r
        ..state = state
        ..error = error;
      tick.value++;
      task.update(
        ok: rows.where((r) => r.state == 'ok').length,
        fail: rows.where((r) => r.state == 'err').length,
        note: state == 'run' ? 'Đang ${instant ? 'đăng' : 'hẹn'}: ${i.page.name}' : null,
      );
    }

    var shown = false;
    void show(BuildContext at) {
      shown = true;
      bsDialog<void>(
        context: at,
        barrierDismissible: false,
        builder: (_) => SchedProgressDialog(rows: rows, tick: tick, instant: instant),
      ).whenComplete(() => shown = false);
    }

    // Bấm thanh trên đầu: mở lại bảng chi tiết từng bài, ở màn nào cũng được.
    task.onOpen = () {
      final at = navKey.currentContext;
      if (!shown && at != null) show(at);
    };
    show(context);
    // Đăng ngay cả loạt có thể mất nhiều phút: giữ app chạy khi tắt màn hình / ra ngoài.
    if (instant) await GptWebScreenBg.start('Đang đăng ${todo.length} bài…');
    final ok = await scheduleEach(
      todo,
      (i, text) async {
        final String id;
        try {
          id = await publishPost(
            i.page,
            text,
            image: i.image,
            filename: i.image != null && isPng(i.image!) ? 'bai-viet.png' : 'bai-viet.jpg',
            button: button,
            at: instant ? null : i.at,
          );
          i.unsure = false;
        } on PostUncertain {
          i.unsure = true;
          rethrow;
        }
        if (buttonNote.isNotEmpty) notes.add('${i.page.name}: $buttonNote');
        // Kiểm lại trên Facebook: bài có ảnh mà Facebook không giữ ảnh thì báo, không để lên bài thiếu ảnh mà không biết.
        if (i.image != null && id.isNotEmpty && !await postHasPicture(i.page, id)) {
          imgNotes.add(instant ? i.page.name : '${i.page.name} lúc ${hm(i.at!)}');
        }
        // Page bật tự lên đơn: máy chủ tạo đơn Baostar sau giờ đăng của bài (danh sách dịch vụ chỉ tải 1 lần cho cả loạt).
        final order = autoOrderNewPost(
          i.page,
          id,
          instant ? null : i.at,
          services: () => svcs ??= BaostarStore.load().then((b) => b.services(usdRate: usdRate)),
        ).then((t) => t.isEmpty ? null : autoNotes.add('${i.page.name}: $t'));
        instant ? autos.add(order) : await order;
      },
      onStart: (k) {
        mark(todo[k], 'run');
        update(() {
          working = 'Đang ${instant ? 'đăng' : 'hẹn'} bài ${k + 1}/${todo.length}…';
          prog = k / todo.length;
        });
        if (instant) unawaited(GptWebScreenBg.update('Đang đăng bài ${k + 1}/${todo.length}…'));
      },
      onDone: (i) {
        mark(i, 'ok');
        update(() => dropItem(i)); // xong: bỏ khỏi danh sách và lưu ngay, bấm lại không ra 2 bài
        saveDraft();
      },
      onError: (i, err) {
        mark(i, 'err', err);
        update(() => i.error = err);
        saveDraft(); // giữ dấu "có thể đã lên" kể cả khi app bị tắt giữa loạt
      },
      instant: instant,
    );
    final where = instant ? 'Bài đã đăng' : 'Bài đã lên lịch';
    final warn = notes.length + imgNotes.length;
    task.end(
      ok < todo.length
          ? 'Bài lỗi còn trong Tạo nhiều bài kèm lý do'
          : warn > 0
          ? 'Đã ${instant ? 'đăng' : 'hẹn'} xong, $warn bài cần xem lại nút nhắn tin / ảnh ở $where'
          : null,
    );
    await saveDraft();
    if (autos.isNotEmpty) {
      update(() => (working = 'Đang tự lên đơn cho bài mới…', prog = 1));
      await Future.wait(autos);
    }
    if (instant) await GptWebScreenBg.stop('Đã đăng $ok/${todo.length} bài. Bấm để mở app.');
    unawaited(loadBooked());
    // Xong: đóng bảng tiến trình (nếu chưa Ẩn) rồi hiện kết quả.
    if (shown && mounted) {
      await Future.delayed(const Duration(milliseconds: 600));
      if (shown && mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (!mounted) return;
    setState(() => working = '');
    await bsDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(ok == todo.length ? 'Đã ${instant ? 'đăng' : 'hẹn'} $ok bài' : '${instant ? 'Đăng' : 'Hẹn'} được $ok/${todo.length} bài'),
        content: Text(
          [
            ok < todo.length
                ? 'Bài lỗi vẫn ở danh sách kèm lý do: sửa rồi bấm ${instant ? 'Đăng ngay' : 'Hẹn tất cả'} lần nữa.'
                : instant
                ? 'Các bài đã lên Facebook.'
                : 'Máy chủ của app sẽ tự đăng đúng giờ.',
            if (notes.isNotEmpty) '\n⚠️ ${notes.length} bài chưa gắn được nút Gửi tin nhắn (đã thêm dòng link nhắn tin):\n${notes.toSet().take(3).join('\n')}',
            if (imgNotes.isNotEmpty) '\n⚠️ ${imgNotes.length} bài Facebook chưa thấy ảnh, mở $where kiểm tra:\n${imgNotes.take(5).join('\n')}',
            if (autoNotes.isNotEmpty) '\n${autoNotes.take(5).join('\n')}${autoNotes.length > 5 ? '\n… và ${autoNotes.length - 5} bài nữa' : ''}',
          ].join('\n'),
        ),
        actions: [
          if (ok > 0)
            TextButton(
              onPressed: () {
                Navigator.pop(c);
                Navigator.push(context, MaterialPageRoute(builder: (_) => PostsScreen(scheduled: !instant)));
              },
              child: Text(instant ? 'Xem bài đã đăng' : 'Xem bài đã lên lịch'),
            ),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng')),
        ],
      ),
    );
  }

  Widget itemCard(BulkItem i, int n) {
    final lock = working.isNotEmpty;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: Bs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('${n + 1}.', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                Expanded(
                  // Cỡ chữ lớn / tên Page dài: ô giờ xuống dòng thay vì tràn khỏi thẻ.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PopupMenuButton<FbPage>(
                        enabled: !lock,
                        tooltip: 'Đổi Page',
                        onSelected: (p) {
                          setState(() => i.page = p);
                          saveDraft();
                        },
                        itemBuilder: (_) => [for (final p in pages) PopupMenuItem(value: p, child: Text(pageLabel(p, pages)))],
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            avatar(i.page.picture, i.page.name, r: 10),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                pageLabel(i.page, pages),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down, color: Bs.text2),
                          ],
                        ),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.schedule, size: 16),
                        label: Text(i.at == null ? 'Chọn giờ' : slotLabel(i.at!)),
                        onPressed: lock
                            ? null
                            : () async {
                                final t = await pickPostTime(context, i.at, pageIds: {i.page.id});
                                if (t == null || !mounted) return;
                                setState(() {
                                  i.at = t;
                                  i.error = '';
                                });
                                saveDraft();
                              },
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Bỏ bài này',
                  onPressed: lock
                      ? null
                      : () {
                          setState(() => dropItem(i));
                          saveDraft();
                        },
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextField(
                controller: i.text,
                enabled: !lock,
                minLines: 3,
                maxLines: 10,
                onChanged: (_) => saveDraftSoon(),
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Nội dung bài…', border: OutlineInputBorder(), isDense: true),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (i.image != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      i.image!,
                      width: 72,
                      height: 58,
                      fit: BoxFit.cover,
                      cacheWidth: (144 * MediaQuery.devicePixelRatioOf(context)).round(), // ô 72px: không giải mã ảnh gốc 2048px
                      gaplessPlayback: true,
                    ),
                  ),
                TextButton.icon(
                  onPressed: lock
                      ? null
                      : () async {
                          final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2048);
                          if (f == null) return;
                          final b = await f.readAsBytes();
                          if (mounted) {
                            setState(() {
                              i.image = b;
                              i.error = '';
                            });
                          }
                          saveDraft();
                        },
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: Text(i.image == null ? 'Thêm ảnh' : 'Đổi ảnh'),
                ),
                if (i.image != null || i.wantImage)
                  TextButton(
                    onPressed: lock
                        ? null
                        : () {
                            setState(() {
                              i.image = null;
                              i.wantImage = false;
                              i.error = '';
                            });
                            saveDraft();
                          },
                    child: const Text('Bỏ ảnh'),
                  ),
              ],
            ),
            if (_redoing == i)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 6, 8, 0),
                child: TimedProgress(typical: Duration(seconds: working.contains('ảnh') ? 60 : 20), label: working),
              )
            else
              Wrap(
                children: [
                  TextButton.icon(onPressed: lock ? null : () => redo(i, image: false), icon: const Icon(Icons.refresh, size: 18), label: const Text('Tạo lại bài')),
                  TextButton.icon(
                    onPressed: lock ? null : () => redo(i, image: true),
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    label: Text(i.image == null ? 'Tạo ảnh AI' : 'Tạo lại ảnh'),
                  ),
                ],
              ),
            if (i.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Text(i.error, style: const TextStyle(color: Bs.red, fontSize: 13)),
              ),
          ],
        ),
      ),
    );
  }

  DateTime? _lastType;
  void saveDraftSoon() {
    final now = _lastType = DateTime.now();
    Future.delayed(const Duration(milliseconds: 800), () => _lastType == now ? saveDraft() : null);
  }

  @override
  Widget build(BuildContext context) {
    final lock = working.isNotEmpty;
    final sel = chosen.length;
    final ready = items.where((i) => i.text.text.trim().isNotEmpty || i.image != null).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tạo nhiều bài'),
        actions: [
          IconButton(
            tooltip: 'Giờ vàng & nhắc lên bài',
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const GoldenHoursScreen()));
              final g = await GoldenHours.load();
              if (mounted) setState(() => golden = g);
            },
            icon: const Icon(Icons.alarm),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Page', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          PageSelectField(
            selected: pages.where((p) => chosen.contains(p.id)).toList(),
            onTap: lock
                ? null
                : () async {
                    final picked = await showPagePicker(context, pages: pages, initial: chosen, title: 'Tạo bài cho Page');
                    if (picked != null && mounted) {
                      setState(
                        () => chosen
                          ..clear()
                          ..addAll(picked),
                      );
                    }
                  },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Số bài mỗi Page', style: TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              IconButton.outlined(onPressed: lock || perPage <= 1 ? null : () => setState(() => perPage--), icon: const Icon(Icons.remove, size: 18)),
              SizedBox(
                width: 36,
                child: Text(
                  '$perPage',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton.outlined(onPressed: lock || perPage >= 7 ? null : () => setState(() => perPage++), icon: const Icon(Icons.add, size: 18)),
            ],
          ),
          const SizedBox(height: 8),
          PromoPicker(promo, lock: lock),
          TextField(
            controller: topics,
            enabled: !lock,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Chủ đề (mỗi dòng một chủ đề)',
              hintText: 'Để trống: AI tự chọn chủ đề khác nhau cho từng bài',
              border: OutlineInputBorder(),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: withImage,
            onChanged: lock ? null : (v) => setState(() => withImage = v),
            title: const Text('Kèm ảnh AI cho mỗi bài'),
            subtitle: const Text('Tắt để tạo nhanh hơn (chỉ chữ), thêm ảnh sau.', style: TextStyle(color: Bs.text2, fontSize: 13)),
          ),
          Text(
            'Giờ vàng: ${golden.minutes.map(hhmm).join(', ')}. Bài thứ nhất của mỗi Page vào giờ vàng gần nhất, bài thứ hai vào giờ vàng kế tiếp… '
            'Mỗi bài một phút ngẫu nhiên trong $goldenWindow phút đầu khung giờ, các bài cách nhau ít nhất $postGap phút để Facebook không coi là spam.',
            style: const TextStyle(color: Bs.text2, fontSize: 13),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: lock || sel == 0 ? null : generate,
            icon: const Icon(Icons.auto_awesome),
            label: Text('Tạo ${sel * perPage} bài bằng AI'),
          ),
          if (lock && _redoing == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    child: GenProgress(value: prog, label: working),
                  ),
                  if (working.startsWith('Đang tạo') || working.startsWith('Đang vẽ'))
                    TextButton(onPressed: () => setState(() => stop = true), child: Text(stop ? 'Đang dừng…' : 'Dừng')),
                ],
              ),
            ),
          const CfLivePanel(),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text('Bài đã tạo (${items.length})', style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              TextButton.icon(
                onPressed: lock || items.isEmpty ? null : arrangeGolden,
                icon: const Icon(Icons.auto_fix_high, size: 18),
                label: const Text('Xếp giờ vàng'),
              ),
              TextButton.icon(onPressed: lock ? null : addManual, icon: const Icon(Icons.add, size: 18), label: const Text('Soạn tay')),
            ],
          ),
          const SizedBox(height: 6),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Chưa có bài. Bấm Tạo bằng ChatGPT hoặc Soạn tay.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Bs.text3),
              ),
            ),
          for (final (n, i) in items.indexed) itemCard(i, n),
          if (items.isNotEmpty) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: button,
              onChanged: lock ? null : (v) => setState(() => button = v),
              title: const Text('Gắn nút "Gửi tin nhắn"'),
              subtitle: Text(
                button ? 'Bài nào không gắn được nút thì app thêm link m.me của Page ở cuối.' : 'Đang tắt: bài vẫn có link m.me của Page ở cuối.',
                style: const TextStyle(color: Bs.text2, fontSize: 13),
              ),
            ),
            ZaloTile(enabled: !lock, padding: EdgeInsets.zero),
            FilledButton.icon(
              onPressed: lock || ready == 0 ? null : () => scheduleAll(instant: true),
              icon: const Icon(Icons.send_outlined),
              label: Text('Đăng ngay ($ready bài)'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: lock || ready == 0 ? null : scheduleAll,
              icon: const Icon(Icons.schedule_send_outlined),
              label: Text('Hẹn tất cả ($ready bài)'),
            ),
          ],
        ],
      ),
    );
  }
}

/// want: bài bật "Tạo ảnh" (chưa có ảnh thì chưa cho hẹn). unsure: lần đăng trước rớt mạng, có thể đã lên.
typedef DraftRow = ({String page, String text, Uint8List? image, DateTime? at, bool want, bool unsure, String topic});

/// Ghi bản nháp an toàn khi app bị tắt giữa chừng: ghi hết vào thư mục tạm rồi mới đổi tên thay bản cũ
/// (lúc nào trên máy cũng còn một bản đầy đủ). [keep] = false (đã đăng xuất) hoặc danh sách rỗng → xoá nháp.
Future<void> writeDraftDir(Directory dir, List<DraftRow> snap, {bool keep = true}) async {
  final tmp = Directory('${dir.path}.tmp'), old = Directory('${dir.path}.old');
  try {
    if (snap.isEmpty || !keep) {
      for (final d in [dir, tmp, old]) {
        if (await d.exists()) await d.delete(recursive: true);
      }
      return;
    }
    if (await tmp.exists()) await tmp.delete(recursive: true);
    await tmp.create(recursive: true);
    final list = [];
    for (final (n, i) in snap.indexed) {
      if (i.image != null) await File('${tmp.path}/$n.img').writeAsBytes(i.image!);
      list.add({'page': i.page, 'text': i.text, 'img': i.image != null, 'want': i.want, 'unsure': i.unsure, 'topic': i.topic, 'at': i.at?.millisecondsSinceEpoch});
    }
    await File('${tmp.path}/items.json').writeAsString(jsonEncode(list), flush: true);
    if (await old.exists()) await old.delete(recursive: true);
    if (await dir.exists()) await dir.rename(old.path);
    await tmp.rename(dir.path);
    if (await old.exists()) await old.delete(recursive: true);
  } catch (e) {
    debugPrint('bulkpost: không lưu được bản nháp: $e');
  }
}

/// Đọc bản nháp; nếu app bị tắt đúng lúc đổi tên (chỉ còn bản `.old`) thì đọc bản đó.
Future<List<DraftRow>> readDraftDir(Directory dir) async {
  var d = dir;
  if (!await File('${d.path}/items.json').exists()) {
    d = Directory('${dir.path}.old');
    if (!await File('${d.path}/items.json').exists()) return [];
  }
  final list = jsonDecode(await File('${d.path}/items.json').readAsString());
  if (list is! List) return [];
  final out = <DraftRow>[];
  for (final (n, j) in list.indexed) {
    if (j is! Map) continue;
    final img = j['img'] == true ? await File('${d.path}/$n.img').readAsBytes() : null;
    final at = j['at'] is int ? DateTime.fromMillisecondsSinceEpoch(j['at']) : null;
    out.add((page: '${j['page']}', text: '${j['text'] ?? ''}', image: img, at: at, want: j['want'] == true, unsure: j['unsure'] == true, topic: '${j['topic'] ?? ''}'));
  }
  return out;
}

/// Hàng đợi lưu bản nháp dùng chung cho mọi lần mở màn hình (và cho đăng xuất chờ lần lưu dở xong rồi mới xoá).
Future<void> bulkDraftSaving = Future.value();
