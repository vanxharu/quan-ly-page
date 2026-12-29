import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'inbox.dart';
import 'main.dart';
import 'theme.dart';

/// Nhãn + ghi chú khách, dùng chung với PC (phần 'crm' trong kho = metaCrmV1 trên PC, mỗi khách một mục id = crmKey).
class Crm {
  final List<String> labels;
  final List<Map> notes; // [{text, at}] như PC
  final Map raw;
  Crm(this.labels, this.notes, [this.raw = const {}]);

  static Object? _src;
  static Map<String, Map> _by = {};
  static Map<String, Map> get _all {
    if (!identical(_src, Cloud.data)) {
      _src = Cloud.data;
      _by = {
        // bản 1.0.12 lưu riêng 'crmApp' (ghi chú là chuỗi) → vẫn đọc được
        for (final e in Cloud.part('crmApp').entries)
          if (e.value is Map)
            '${e.key}': {
              'labels': e.value['labels'],
              'notes': '${e.value['note'] ?? ''}'.isEmpty
                  ? []
                  : [
                      {'text': e.value['note'], 'at': e.value['at']},
                    ],
            },
        for (final x in Cloud.items('crm')) '${x['id']}': x,
      };
    }
    return _by;
  }

  static Crm of(Conversation c) {
    final v = _all[crmKey(c.page.id, c.customerName)] ?? const {};
    return Crm([for (final l in v['labels'] as List? ?? const []) '$l'], (v['notes'] as List? ?? const []).whereType<Map>().toList(), v);
  }

  static Object? _allOf;
  static List<String> _allLabels = const [];

  /// Mọi nhãn đã dùng, để gợi ý. Nhớ kết quả tới khi kho đổi: hộp thư gọi mỗi lần vẽ lại (mỗi phím gõ ô tìm).
  static List<String> all() {
    final m = _all;
    if (!identical(_allOf, m)) {
      _allOf = m;
      _allLabels = List.unmodifiable({
        for (final v in m.values)
          for (final l in v['labels'] as List? ?? const []) '$l',
      }.toList()..sort());
    }
    return _allLabels;
  }

  /// Lưu nhãn + ghi chú vào kho chung rồi gắn / gỡ nhãn tương ứng trên Meta (Hộp thư Business Suite).
  /// [auto]: nhãn app tự gắn (không tính là gắn tay, PC được tự gỡ khi lời khách không còn khớp).
  static Future<void> save(Conversation c, Crm x, {Set<String> auto = const {}}) async {
    final was = Crm.of(c), old = was.labels;
    // Nhãn Meta lần đồng bộ trước: so lại để biết nhãn nào bạn gắn / gỡ ngay trên Business Suite.
    final meta = (x.raw['metaLabels'] as List?)?.map((l) => '$l').toList();
    List<String>? synced = meta;
    if (c.page.token.isNotEmpty) {
      try {
        // Lần đầu (chưa từng đồng bộ): chỉ gắn thêm, không gỡ nhãn khách đang có sẵn trên Meta.
        await MetaLabels.apply(c, add: x.labels.where((l) => meta == null || !meta.contains(l)), remove: meta?.where((l) => !x.labels.contains(l)) ?? const []);
        synced = x.labels;
        MetaLabels.ok();
      } catch (e) {
        MetaLabels.fail(c, e);
      }
    }
    // Gắn nhãn lên Meta mất vài giây: trong lúc đó bạn thêm ghi chú / nhãn khác thì áp lần sửa này lên bản mới nhất, không đè mất.
    final fresh = Crm.of(c), labels = applyLabelEdit(fresh.labels, old, x.labels);
    String k(Map n) => '${n['text']}|${n['at']}';
    final had = {...was.notes.map(k)}, keep = {...x.notes.map(k)}, have = {...fresh.notes.map(k)};
    final notes = [
      ...fresh.notes.where((n) => keep.contains(k(n)) || !had.contains(k(n))),
      ...x.notes.where((n) => !had.contains(k(n)) && !have.contains(k(n))),
    ];
    final added = x.labels.where((l) => !old.contains(l) && !auto.contains(l));
    final manual = {...(fresh.raw['manualLabels'] as List? ?? const []).map((l) => '$l'), ...added};
    // Như PC: nhãn bỏ đi thì ghi vào noAuto để PC không tự gắn lại; gắn lại tay thì bỏ khỏi noAuto.
    final noAuto = {...(fresh.raw['noAuto'] as List? ?? const []).map((l) => '$l'), ...old.where((l) => !x.labels.contains(l))}..removeAll(added);
    final autoLabels = {...(fresh.raw['autoLabels'] as List? ?? const []).map((l) => '$l'), ...auto}..retainAll(labels);
    await Cloud.saveList(
      'crm',
      upsert: [
        {
          ...fresh.raw,
          'id': crmKey(c.page.id, c.customerName),
          'pageId': c.page.id,
          'pageName': c.page.name,
          'name': c.customerName,
          'psid': c.customerId,
          'labels': labels,
          'manualLabels': manual.where(labels.contains).toList(),
          'noAuto': noAuto.toList(),
          'autoLabels': autoLabels.toList(),
          'metaLabels': ?synced,
          'notes': notes,
          'readAt': now(),
        },
      ],
    );
  }
}

/// Nhãn của Page trên Meta (Custom Labels): cùng tên với nhãn trong app, hiện ở Hộp thư Meta Business Suite.
/// Cần Page đã chấp nhận Điều khoản liên hệ của Trang (lần đầu Meta báo lỗi thì vào Business Suite gắn thử 1 nhãn).
class MetaLabels {
  static String? error; // lỗi lần đồng bộ gần nhất (hiện ở trang Chi tiết)
  static String? tosPageId; // lỗi do Page (có thể) chưa chấp nhận Điều khoản liên hệ của Trang: id Page để mở trang chấp nhận

  /// Graph mã 2 + phụ 2018344: Page chưa chấp nhận Điều khoản liên hệ (Meta vẫn ghi "Service temporarily unavailable").
  static const tosSubcode = 2018344;
  static Duration retryDelay = const Duration(seconds: 2);

  static String tosUrl(String pageId) => 'https://www.facebook.com/$pageId/inbox/page_contact_tos/';

  static void ok() {
    error = null;
    tosPageId = null;
  }

  /// Câu lỗi dễ hiểu: mã 2 của API nhãn thường là Page chưa chấp nhận điều khoản, không phải Meta bảo trì.
  static void fail(Conversation c, Object e) {
    final api = e is ApiError && e.code == 2 ? e : null;
    tosPageId = api == null ? null : c.page.id;
    error = api == null
        ? friendlyError(e)
        : api.subcode == tosSubcode
        ? 'Page ${c.page.name} chưa chấp nhận Điều khoản liên hệ của Trang nên Meta không cho gắn nhãn. Bấm nút bên dưới để chấp nhận (một lần), rồi bấm Áp dụng nhãn.'
        : 'Meta chưa nhận nhãn (đã thử lại). Nếu lỗi này lặp lại, thường là Page chưa chấp nhận Điều khoản liên hệ của Trang: bấm nút bên dưới để chấp nhận, rồi bấm Áp dụng nhãn.';
  }

  /// Mã 1/2 (Meta tạm lỗi) thử lại 1 lần; riêng lỗi chưa chấp nhận điều khoản thì thử lại cũng vô ích.
  static Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on ApiError catch (e) {
      if ((e.code != 1 && e.code != 2) || e.subcode == tosSubcode) rethrow;
      await Future<void>.delayed(retryDelay);
      return f();
    }
  }

  static final _ids = <String, Future<Map<String, String>>>{}; // pageId → tên (chữ thường) → id nhãn
  static final _names = <String, List<String>>{}; // pageId → tên nhãn đúng chữ hoa như trên Business Suite

  /// Nhãn Page đang có trên Business Suite (cả nhãn chưa gắn cho ai trong app), để gợi ý khi chọn nhãn. Lỗi → rỗng.
  static Future<List<String>> pageLabels(FbPage p) async {
    if (p.token.isEmpty) return const [];
    try {
      await _page(p);
    } catch (_) {}
    return _names[p.id] ?? const [];
  }

  static String _k(String name) => name.trim().toLowerCase();

  static Future<Map<String, String>> _page(FbPage p) => _ids[p.id] ??=
      () async {
        final out = <String, String>{}, names = <String>[];
        var r = await _call(() => fbGet('/${p.id}/custom_labels', p.token, {'fields': 'page_label_name', 'limit': '100'}));
        for (var i = 0; i < 20; i++) {
          for (final x in (r['data'] as List? ?? const []).whereType<Map>()) {
            out[_k('${x['page_label_name'] ?? ''}')] = '${x['id']}';
            if ('${x['page_label_name'] ?? ''}'.trim().isNotEmpty) names.add('${x['page_label_name']}'.trim());
          }
          final next = r['paging']?['next'];
          if (next is! String) break;
          r = await _call(() => fbGet(next, p.token));
        }
        _names[p.id] = names;
        return out;
      }().catchError((Object e) {
        _ids.remove(p.id);
        throw e;
      });

  static final _creating = <String, Future<String>>{}; // pageId|tên → đang tạo nhãn (2 lần gọi cùng lúc không tạo 2 nhãn trùng)

  static Future<String> _id(FbPage p, String name) async {
    final m = await _page(p);
    final k = _k(name);
    if (m[k] case final id?) return id;
    final key = '${p.id}|$k';
    return _creating[key] ??= () async {
      try {
        final id = m[k] = '${(await _call(() => fbPost('/${p.id}/custom_labels', p.token, {'page_label_name': name.trim()})))['id']}';
        _names[p.id]?.add(name.trim());
        return id;
      } finally {
        _creating.remove(key);
      }
    }();
  }

  /// Gắn nhãn; nhãn đã bị xoá trên Business Suite (Facebook báo mã 100) → quên danh sách nhãn đã nhớ, tải lại, thử 1 lần nữa.
  static Future<void> _label(Conversation c, String l) async {
    try {
      final id = await _id(c.page, l);
      await _call(() => fbPost('/$id/label', c.page.token, {'user': c.customerId}));
    } on ApiError catch (e) {
      if (e.code != 100) rethrow;
      _ids.remove(c.page.id);
      final id = await _id(c.page, l);
      await _call(() => fbPost('/$id/label', c.page.token, {'user': c.customerId}));
    }
  }

  /// Nhãn khách đang có trên Meta.
  static Future<List<String>> of(Conversation c) async {
    final r = await _call(() => fbGet('/${c.customerId}/custom_labels', c.page.token, {'fields': 'page_label_name', 'limit': '100'}));
    return [
      for (final x in (r['data'] as List? ?? const []).whereType<Map>())
        if ('${x['page_label_name'] ?? ''}'.trim().isNotEmpty) '${x['page_label_name']}'.trim(),
    ];
  }

  static Future<void> apply(Conversation c, {Iterable<String> add = const [], Iterable<String> remove = const []}) async {
    for (final l in add) {
      await _label(c, l);
    }
    for (final l in remove) {
      final id = (await _page(c.page))[_k(l)];
      if (id != null) await _call(() => fbDelete('/$id/label', c.page.token, {'user': c.customerId}));
    }
  }
}

/// Quy tắc tự gắn nhãn theo lời khách: dùng chung cài đặt Hộp thư của PC (phần 'inbox' trong kho), mặc định như PC.
const _defaultRules = [
  {
    'label': 'Hỏi giá',
    'words': ['giá', 'bao nhiêu', 'bảng giá', 'báo giá', 'nhiêu tiền', 'bn tiền', 'price'],
  },
  {'label': 'Có SĐT', 'phone': true},
];
// (?<!\d): UID trong link trang cá nhân (100012345678901…) không phải số điện thoại.
final _phone = RegExp(r'(?<!\d)(?:\+?84|0)(?:[\s.-]?\d){9}\b');

/// Từ ngắn (≤ 3 chữ, vd "giá") phải đứng riêng: "giáo viên" không phải hỏi giá. Như PC (InboxRules.says).
bool _says(String said, String w) =>
    w.isNotEmpty && (w.length > 3 ? said.contains(w) : RegExp('(?<!\\p{L})${RegExp.escape(w)}(?!\\p{L})', unicode: true).hasMatch(said));

/// Nhãn nên gắn theo lời khách (không xét tin của shop), như InboxRules.detectAutoLabels trên PC.
List<String> detectAutoLabels(Iterable<String> customerTexts, [List? rules]) {
  final said = customerTexts.where((t) => t.isNotEmpty).map((t) => t.toLowerCase()).join('\n');
  if (said.isEmpty) return [];
  final list = (rules == null || rules.isEmpty ? _defaultRules : rules).whereType<Map>();
  return [
    for (final r in list)
      if ('${r['label'] ?? ''}'.isNotEmpty &&
          ((r['phone'] == true && _phone.hasMatch(said)) || (r['words'] as List? ?? const []).any((w) => _says(said, '$w'.toLowerCase()))))
        '${r['label']}',
  ];
}

/// Tự gắn nhãn cho khách khi mở hội thoại, và khớp nhãn với Meta Business Suite:
/// - nhãn theo lời khách (Hỏi giá, Có SĐT… theo cài đặt PC) và "Khách hàng" khi khách đã có đơn;
/// - nhãn bạn gắn / gỡ ngay trên Business Suite được kéo về app; nhãn trong app chưa có trên Meta được gắn lên.
/// Nhãn bạn đã tự tay bỏ thì không tự gắn lại. Trả về true khi nhãn trong app đổi.
Future<bool> syncLabels(Conversation c, {Iterable<String> customerTexts = const []}) async {
  if (session.token == null) return false;
  await Cloud.load(session.token!);
  final cur = Crm.of(c);
  final noAuto = {...(cur.raw['noAuto'] as List? ?? const []).map((l) => '$l')};
  final settings = Cloud.part('inbox');
  final auto = <String>{
    if (settings['autoTag'] != false) ...detectAutoLabels(customerTexts, settings['rules'] as List?),
    if (customerHistory(c.customerId, crmKey(c.page.id, c.customerName), quotes: const [], orders: Cloud.items('orders')).isNotEmpty) customerLabel,
  }..removeAll({...noAuto, ...cur.labels});
  var labels = [...cur.labels, ...auto];
  final before = (cur.raw['metaLabels'] as List?)?.map((l) => '$l').toSet();
  List<String>? meta;
  if (c.page.token.isNotEmpty) {
    try {
      meta = await MetaLabels.of(c);
      MetaLabels.ok();
    } catch (e) {
      MetaLabels.fail(c, e);
    }
  }
  var fromMeta = <String>{};
  if (meta != null) {
    final m = meta;
    fromMeta = {...m.where((l) => !labels.contains(l) && (before == null || !before.contains(l)))};
    final goneInMeta = before?.where((l) => !m.contains(l)).toSet() ?? const <String>{};
    labels = [...labels.where((l) => !goneInMeta.contains(l)), ...fromMeta];
    bool eq(Iterable<String> x, Iterable<String> y) => x.toSet().length == y.toSet().length && x.toSet().containsAll(y);
    // Đã khớp sẵn (không đổi gì) thì khỏi ghi.
    if (eq(labels, cur.labels) && eq(labels, m) && before != null && eq(before, m)) return false;
    // Nhãn Meta coi như đã gắn sẵn trên Meta: lần lưu chỉ gắn phần còn thiếu.
    await Crm.save(c, Crm(labels, cur.notes, {...cur.raw, 'metaLabels': m}), auto: auto);
  } else {
    if (auto.isEmpty) return false;
    await Crm.save(c, Crm(labels, cur.notes, cur.raw), auto: auto);
  }
  return !(labels.toSet().length == cur.labels.toSet().length && labels.toSet().containsAll(cur.labels));
}

const businessSuitePackage = 'com.facebook.pages.app';
const bsPageKey = 'bsPageNow'; // Page app đã mở lần cuối trong Business Suite
const _main = MethodChannel('quanlypage/update');

/// Mở link bằng đúng một app Android: "ok" / "nolink" (có cài, không nhận link này) / "missing" (chưa cài) / "error".
/// [bounce]: sau khi mở, app còn được mở tiếp một màn hình khác trong khoảng 10 giây dù đã ở nền (xem BounceActivity).
Future<String> openInApp(String url, String package, {bool bounce = false}) async {
  try {
    final r = '${await _main.invokeMethod('openIn', {'url': url, 'package': package, 'bounce': bounce})}';
    // Link vừa mở có thể đổi Page trong Business Suite: bỏ Page đã nhớ, ai mở đúng Page thì tự ghi lại.
    if (r == 'ok' && package == businessSuitePackage) await (await SharedPreferences.getInstance()).remove(bsPageKey);
    return r;
  } catch (_) {
    return 'error';
  }
}

/// Mở link Facebook ngay trong app Facebook (link https thường bị app Facebook bỏ qua và chỉ hiện Bảng feed):
/// trang cá nhân theo UID → fb://profile/UID; link khác → fb://facewebmodal (app Facebook mở đúng trang web đó);
/// không có app Facebook → trình duyệt.
Future<bool> openInFacebook(String link) async {
  final uid = RegExp(r'profile\.php\?id=(\d+)').firstMatch(link)?.group(1);
  final tries = [if (uid != null) 'fb://profile/$uid', 'fb://facewebmodal/f?href=${Uri.encodeComponent(link)}'];
  for (final u in tries) {
    try {
      if (await launchUrl(Uri.parse(u), mode: LaunchMode.externalNonBrowserApplication)) return true;
    } catch (_) {}
  }
  try {
    return await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Nhãn đánh dấu khách đã là khách hàng (nút "Đánh dấu là khách hàng" trên khung chat, như Meta Business Suite).
const customerLabel = 'Khách hàng';

/// Bật / tắt một nhãn của khách. Tải kho mới nhất trước để không ghi đè nhãn / ghi chú máy khác vừa lưu.
Future<void> toggleLabel(Conversation c, String label, bool on) async {
  await Cloud.load(session.token!);
  final cur = Crm.of(c);
  final labels = [...cur.labels.where((l) => l != label), if (on) label];
  await Crm.save(c, Crm(labels, cur.notes, cur.raw));
}

/// Áp lần sửa nhãn trên bảng chọn (từ [before] thành [after]) lên danh sách nhãn mới nhất [fresh]:
/// chỉ thêm nhãn bạn tick thêm, gỡ nhãn bạn bỏ tick; nhãn PC / máy khác vừa gắn trong lúc mở bảng được giữ.
List<String> applyLabelEdit(List<String> fresh, List<String> before, List<String> after) {
  final removed = before.where((l) => !after.contains(l)).toSet();
  final out = [...fresh.where((l) => !removed.contains(l))];
  for (final l in after) {
    if (!before.contains(l) && !out.contains(l)) out.add(l);
  }
  return out;
}

/// Bỏ một ghi chú khỏi bản mới tải (so theo chữ + mốc giờ, vì bản mới tải là đối tượng khác bản đang hiện).
List<Map> withoutNote(List<Map> notes, Map n) {
  var done = false;
  return [
    for (final x in notes)
      if (!done && '${x['text']}' == '${n['text']}' && '${x['at']}' == '${n['at']}') ...(() {
        done = true;
        return const <Map>[];
      })() else x,
  ];
}

/// Bảng chọn nhãn (nút "Áp dụng nhãn"). Trả về danh sách nhãn mới, null khi bỏ.
/// [meta]: nhãn của Page trên Business Suite, gợi ý thêm.
Future<List<String>?> pickLabels(BuildContext context, List<String> current, {List<String> meta = const []}) {
  final labels = [...current];
  final add = TextEditingController();
  // Bỏ trùng không phân biệt hoa thường: nhãn Business Suite "khách quen" và nhãn app "Khách quen" chỉ hiện một chip.
  final seen = <String>{};
  final suggestions = [
    for (final l in [...current, ...Crm.all(), ...meta, customerLabel, 'Đã mua', 'Khách quen', 'Chờ chuyển khoản', 'Bom hàng'])
      if (seen.add(l.trim().toLowerCase())) l,
  ];
  void addTyped(void Function(void Function()) set) => set(() {
    final typed = add.text.trim();
    // Gõ "khách quen" khi đã có "Khách quen": dùng nhãn sẵn có, không tạo nhãn trùng khác hoa thường.
    final t = suggestions.firstWhere((l) => l.toLowerCase() == typed.toLowerCase(), orElse: () => typed);
    if (t.isNotEmpty && !labels.contains(t)) labels.add(t);
    if (t.isNotEmpty && !suggestions.contains(t)) suggestions.add(t);
    add.clear();
  });
  return showModalBottomSheet<List<String>>(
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
              const Text('Áp dụng nhãn', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final l in suggestions)
                    FilterChip(label: Text(l), selected: labels.contains(l), onSelected: (v) => set(() => v ? labels.add(l) : labels.remove(l))),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: add,
                decoration: InputDecoration(
                  hintText: 'Tạo nhãn mới…',
                  suffixIcon: IconButton(tooltip: 'Thêm nhãn', icon: const Icon(Icons.add), onPressed: () => addTyped(set)),
                ),
                onSubmitted: (_) => addTyped(set),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    addTyped(set); // nhãn gõ dở chưa bấm Enter vẫn được áp dụng
                    Navigator.pop(ctx, labels);
                  },
                  child: const Text('Áp dụng'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Trang "Chi tiết" khách, như Meta Business Suite: ảnh + tên, giới thiệu, nhãn, ghi chú, đơn đã mua.
class CustomerDetailScreen extends StatefulWidget {
  final Conversation conv;
  const CustomerDetailScreen(this.conv, {super.key});
  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  Conversation get c => widget.conv;
  late Crm crm = Crm.of(c);
  bool ready = false, saving = false; // ready: đã tải kho mới nhất (chưa tải thì chưa cho sửa, kẻo ghi đè)
  String error = '';
  final note = TextEditingController();

  @override
  void initState() {
    super.initState();
    _profile = customerProfileLink(c);
    _profile.then((l) => mounted ? setState(() => _link = l) : null);
    _load();
    MetaLabels.pageLabels(c.page); // tải sẵn nhãn Business Suite: bấm "Áp dụng nhãn" mở bảng ngay
  }

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  late Future<String> _profile; // link trang cá nhân của khách (Facebook chỉ trả cho một số khách / Page)

  /// Như Meta Business Suite: mở trang cá nhân Facebook của khách (app Facebook nếu có cài).
  /// Facebook không trả link thì tìm theo tên khách trên Facebook.
  Future<void> _openFacebook() async {
    final m = ScaffoldMessenger.of(context);
    final link = await _profile;
    if (!mounted) return;
    setState(() => _link = link);
    // Có link trang cá nhân (ít khách): mở thẳng. Không có (Facebook không cho app biết UID khách): mở hội thoại
    // trong Meta Business Suite, chạm tên khách ở đó để vào trang cá nhân.
    if (link.isNotEmpty) {
      if (!await openInFacebook(link)) m.showSnackBar(const SnackBar(content: Text('Không mở được Facebook')));
      return;
    }
    m.showSnackBar(const SnackBar(content: Text('Mở hội thoại trong Meta Business Suite: chạm tên khách để vào trang cá nhân')));
    // Link hội thoại do Facebook trả (mở đúng khách). Không có thì mở hộp thư của đúng Page (khách vừa nhắn nằm trên cùng):
    // Business Suite không nhận PSID làm selected_item_id (mở ra hội thoại trống).
    final l = await conversationLink(c);
    final inbox = 'https://business.facebook.com/latest/inbox/messenger?asset_id=${c.page.id}&mailbox_id=${c.page.id}';
    // Ép mở bằng app Business Suite (link facebook.com mà để hệ thống chọn thì app Facebook bắt và chỉ hiện Bảng feed).
    // Thử link hội thoại, bản đổi sang business.facebook.com, rồi hộp thư của đúng Page.
    final tries = <String>{if (l.isNotEmpty) l, if (l.isNotEmpty) Uri.parse(l).replace(host: 'business.facebook.com').toString(), inbox};
    var installed = false;
    for (final u in tries) {
      final r = await openInApp(u, businessSuitePackage);
      if (r == 'ok') return;
      if (r == 'nolink') installed = true;
      if (r == 'missing' || r == 'error') break;
    }
    // Business Suite có cài nhưng không nhận link nào: mở Business Suite (vào hộp thư chọn khách).
    if (installed && await _main.invokeMethod('launchApp', businessSuitePackage) == true) return;
    // Chưa cài Business Suite: mở trong trình duyệt (không qua app Facebook).
    if (!await launchUrl(Uri.parse(l.isNotEmpty ? l : inbox), mode: LaunchMode.inAppBrowserView)) {
      m.showSnackBar(const SnackBar(content: Text('Không mở được Meta Business Suite')));
    }
  }

  String? _link; // link trang cá nhân đã tìm (null: chưa tìm xong)

  Future<void> _load() async {
    setState(() => error = '');
    try {
      await Cloud.load(session.token!);
      if (mounted) setState(() => (crm = Crm.of(c), ready = true));
      // Kéo nhãn bạn gắn trên Meta Business Suite về (lỗi Meta không chặn sửa nhãn trong app).
      await syncLabels(c).catchError((_) => false);
      if (mounted) setState(() => crm = Crm.of(c));
    } catch (e) {
      if (mounted) setState(() => error = 'Chưa tải được nhãn & ghi chú: ${friendlyError(e)}');
    }
  }

  /// [change] áp lên bản vừa tải về (không phải bản đang hiện): nhãn / ghi chú PC hay máy khác vừa thêm không bị đè mất.
  Future<void> _save(Crm Function(Crm fresh) change) async {
    setState(() => saving = true);
    try {
      await Cloud.load(session.token!);
      await Crm.save(c, change(Crm.of(c)));
      if (mounted) setState(() => crm = Crm.of(c));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Chưa lưu được: ${friendlyError(e)}')));
      rethrow;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _labels() async {
    // Chờ nhãn Business Suite tối đa 1,5 giây: mạng chậm thì mở bảng ngay, lần sau đã có sẵn.
    final meta = await MetaLabels.pageLabels(c.page).timeout(const Duration(milliseconds: 1500), onTimeout: () => const <String>[]);
    if (!mounted) return;
    final before = crm.labels, v = await pickLabels(context, before, meta: meta);
    if (v != null) await _save((f) => Crm(applyLabelEdit(f.labels, before, v), f.notes, f.raw)).catchError((_) {});
  }

  Future<void> _addNote() async {
    final t = note.text.trim();
    if (t.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final n = {'text': t, 'at': now()};
      await _save((f) => Crm(f.labels, [...f.notes, n], f.raw));
      note.clear();
    } catch (_) {}
  }

  Future<void> _removeNote(Map n) => _save((f) => Crm(f.labels, withoutNote(f.notes, n), f.raw)).catchError((_) {});

  Widget _section(String title, {Widget? action, required List<Widget> children}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
    decoration: const BoxDecoration(
      color: Bs.surface,
      border: Border(top: BorderSide(color: Bs.divider)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Bs.text),
              ),
            ),
            ?action,
          ],
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );

  Widget _row(IconData icon, Widget text, {VoidCallback? onTap}) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: Bs.text2, size: 24),
          const SizedBox(width: 14),
          Expanded(
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontSize: 16, color: Bs.text),
              child: text,
            ),
          ),
          if (onTap != null) const Icon(Icons.chevron_right, color: Bs.text3),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final all = customerHistory(c.customerId, crmKey(c.page.id, c.customerName), quotes: Cloud.items('quotes'), orders: Cloud.items('orders'));
    final orders = all.where((x) => !x.containsKey('state')).toList();
    final spent = orders
        .where((o) => o['status'] != 'cancelled' && !RegExp('cancel|refund', caseSensitive: false).hasMatch('${o['svcStatus']}'))
        .fold<num>(0, (s, o) => s + orderSell(o));
    final paused = c.botPaused?.isAfter(DateTime.now()) ?? false;
    final edit = ready && !saving;
    return Scaffold(
      backgroundColor: Bs.surface,
      appBar: AppBar(
        title: const Text('Chi tiết'),
        actions: [IconButton(tooltip: 'Mở trang Facebook của khách', icon: const Icon(Icons.facebook, size: 28), onPressed: _openFacebook)],
        bottom: saving || (!ready && error.isEmpty)
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
            child: Row(
              children: [
                avatar(c.pic, c.customerName, r: 36),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    c.customerName,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Bs.text),
                  ),
                ),
              ],
            ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(error, style: const TextStyle(color: Bs.red)),
                  ),
                  TextButton(onPressed: _load, child: const Text('Thử lại')),
                ],
              ),
            ),
          _section(
            'Giới thiệu',
            children: [
              _row(
                Icons.flag_rounded,
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Nhắn tới Page '),
                      TextSpan(
                        text: c.page.name,
                        style: const TextStyle(fontWeight: FontWeight.w700, color: Bs.blue),
                      ),
                    ],
                  ),
                ),
              ),
              _row(
                Icons.facebook,
                Text(
                  _link == null
                      ? 'Đang tìm trang Facebook của khách…'
                      : (_link!.isEmpty ? 'Mở hội thoại trong Business Suite' : _link!.replaceFirst('https://www.facebook.com/', 'facebook.com/')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: _openFacebook,
              ),
              if (c.lastCustomer case final t?)
                _row(Icons.schedule_rounded, Text('Tin cuối của khách: ${ago(t) == 'vừa xong' ? 'vừa xong' : '${ago(t)} trước'}')),
              _row(Icons.smart_toy_rounded, Text(paused ? 'Bot tạm dừng tới ${hm(c.botPaused!)}' : 'Bot không bị tạm dừng với khách này')),
              _row(
                Icons.shopping_bag_rounded,
                Text(orders.isEmpty ? 'Chưa có đơn nào' : '${orders.length} đơn · đã mua ${money(spent)}'),
                onTap: () => showCustomerHistory(context, c),
              ),
            ],
          ),
          _section(
            'Nhãn',
            children: [
              if (crm.labels.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final l in crm.labels)
                        Chip(
                          label: Text(l),
                          backgroundColor: Bs.blueSoft,
                          side: BorderSide.none,
                          labelStyle: const TextStyle(color: Bs.blue, fontWeight: FontWeight.w600),
                          onDeleted: edit ? () => _save((f) => Crm([...f.labels.where((x) => x != l)], f.notes, f.raw)).catchError((_) {}) : null,
                          deleteIconColor: Bs.blue,
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      MetaLabels.error == null ? Icons.sync_rounded : Icons.sync_problem_rounded,
                      size: 18,
                      color: MetaLabels.error == null ? Bs.text3 : Bs.amber,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        MetaLabels.error == null
                            ? 'Nhãn tự gắn theo lời khách và đồng bộ với Hộp thư Meta Business Suite.'
                            : 'Chưa đồng bộ được nhãn với Meta: ${MetaLabels.error}',
                        style: const TextStyle(fontSize: 13, color: Bs.text2),
                      ),
                    ),
                  ],
                ),
              ),
              if (MetaLabels.error != null && MetaLabels.tosPageId == c.page.id)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse(MetaLabels.tosUrl(c.page.id)), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Chấp nhận Điều khoản liên hệ của Trang'),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: edit ? _labels : null,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Bs.field,
                    foregroundColor: Bs.text,
                    side: const BorderSide(color: Bs.border),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('Áp dụng nhãn', style: TextStyle(fontSize: 16)),
                ),
              ),
            ],
          ),
          _section(
            'Ghi chú',
            children: [
              const Text(
                'Với ghi chú, bạn có thể ghi nhớ những chi tiết quan trọng về người liên hệ. Chỉ những người quản lý Trang của bạn mới nhìn thấy ghi chú.',
                style: TextStyle(color: Bs.text2, fontSize: 14),
              ),
              const SizedBox(height: 8),
              for (final n in crm.notes.reversed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${n['text'] ?? ''}'),
                  subtitle: n['at'] is num ? Text(ago(DateTime.fromMillisecondsSinceEpoch((n['at'] as num).toInt()))) : null,
                  trailing: IconButton(tooltip: 'Xoá ghi chú', icon: const Icon(Icons.delete_outline), onPressed: edit ? () => _removeNote(n) : null),
                ),
              TextField(
                controller: note,
                minLines: 1,
                maxLines: 5,
                enabled: ready,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Thêm ghi chú…'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: edit ? _addNote : null, child: const Text('Lưu ghi chú')),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
