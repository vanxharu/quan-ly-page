// Kịch bản bot (bảng flows trên máy chủ, dùng chung với mục Tự động › Kịch bản của PC): xem, tạo, sửa, xoá,
// và tạo sẵn bộ kịch bản mẫu Văn đã duyệt (thẻ nền tảng có ảnh → gửi tin mẫu bảng giá, nút Đặt đơn để khách tự đặt).
import 'dart:convert';

import 'package:flutter/material.dart';

import 'api.dart';
import 'baostar.dart' show confirm;
import 'cloud.dart';
import 'main.dart';
import 'theme.dart';

Future<List<Map>> flowsCall([Map<String, dynamic> body = const {}]) async =>
    ((await server('flows', {'userToken': session.token, ...body}))['flows'] as List? ?? []).whereType<Map>().toList();

/// Kịch bản mới (chưa có mã) đã nằm trên máy chủ chưa: mã kịch bản trong [list] cùng tên và cùng các bước với [f], hoặc null.
/// Dùng khi lưu mà rớt mạng: máy chủ có thể đã ghi, bấm Lưu lại thì ra 2 kịch bản trùng.
String? savedFlowId(List<Map> list, Map f) {
  final want = _canon({'name': f['name'], 'steps': f['steps']});
  for (final x in list) {
    if (x['id'] != null && _canon({'name': x['name'], 'steps': x['steps']}) == want) return '${x['id']}';
  }
  return null;
}

/// JSON có khoá sắp xếp (máy chủ lưu jsonb có thể đổi thứ tự khoá).
String _canon(Object? v) {
  Object? sort(Object? v) => v is Map
      ? {for (final k in (v.keys.map((k) => '$k').toList()..sort())) k: sort(v[k])}
      : v is List
      ? [for (final x in v) sort(x)]
      : v;
  return jsonEncode(sort(v));
}

const botImg = 'https://vanxharu.github.io/quan-ly-page/img/bot';
const _nv = 'Dạ nhân viên sẽ trả lời mình ngay khi có thể ạ 🙏 Mình cứ để lại tin nhắn nhé.';

/// Thẻ nền tảng + các bước gửi tin mẫu bảng giá (dùng cho kịch bản Bảng giá và Chào khách). first = id bước hiện thẻ.
List<Map<String, dynamic>> priceSteps(String first, {String? intro, String? tpl}) {
  const plats = [
    ('Facebook', 'facebook', 'Like, follow, view, mắt live, share, bình luận', 'bgfb', 'Facebook'),
    ('TikTok', 'tiktok', 'Follow, tim, view, mắt live, share', 'bgtt', 'TikTok'),
    ('Instagram', 'instagram', 'Follow, like, view reels', 'bgig', 'Instagram'),
    ('YouTube', 'youtube', 'Sub, view, like, giờ xem', 'bgyt', 'YouTube'),
    ('Combo 4 nền tảng', 'combo', 'Tư vấn combo FB + TikTok + IG + YouTube', 'combo', ''),
    ('Mắt Livestream', 'live', 'Mắt live giữ ổn định, không tụt', 'live', ''),
  ];
  Map<String, dynamic> order(String plat) => {'title': 'Đặt đơn', 'order': true, if (plat.isNotEmpty) 'platform': plat};
  final nv = {'title': 'Gặp nhân viên', 'next': 'nv'};
  final selfOrder = {'title': '🛒 Tự đặt đơn', 'order': true}; // ngay từ đầu, cạnh Gặp nhân viên
  return [
    {
      'id': first,
      if (tpl != null) 'tpl': tpl,
      'text': intro ?? 'Mình chọn dịch vụ bên dưới để xem bảng giá nhé 👇',
      'cards': [
        for (final (i, p) in plats.indexed)
          {
            'title': p.$1,
            'subtitle': p.$3,
            'image': '$botImg/${p.$2}.jpg',
            'buttons': [
              {'title': 'Xem bảng giá', 'next': 'bg${i + 1}'},
              order(p.$5),
              nv,
            ],
          },
        {
          'title': 'Cần tư vấn?',
          'subtitle': 'Nhân viên trả lời ngay khi có thể',
          'image': '$botImg/support.jpg',
          'buttons': [selfOrder, nv],
        },
      ],
    },
    for (final (i, p) in plats.indexed)
      {
        'id': 'bg${i + 1}',
        'tpl': p.$4,
        'buttons': [
          order(p.$5),
          {'title': 'Xem nền tảng khác', 'next': first},
          nv,
        ],
      },
    {
      'id': 'nv',
      'text': _nv,
      'buttons': [selfOrder],
    },
  ];
}

/// 5 kịch bản mẫu (bản v3 Văn duyệt 16/12). Kịch bản Bảng giá tạo trước để các kịch bản khác trỏ tới.
List<Map<String, dynamic>> sampleFlows(String priceFlowId) => [
  {'name': 'Chào & chọn dịch vụ', 'steps': priceSteps('s1', tpl: 'chao')},
  {
    'name': 'Hướng dẫn chuyển khoản',
    'steps': [
      {
        'id': 's1',
        'qr': true, // bot gửi kèm ảnh VietQR (có báo giá đang chờ thì có sẵn số tiền + mã DV)
        'text': '🏦 Thông tin chuyển khoản:\nACB · STK 83301 · NGUYEN HUU VAN\n⚠️ Nội dung chuyển khoản BẮT BUỘC ghi đúng mã báo giá (dạng DVxxxxxx, có trong tin báo giá shop gửi). Ghi đúng mã thì tiền về là đơn tự chạy, không cần chờ shop xác nhận ạ.',
        'buttons': [
          {'title': 'Chưa có mã, đặt đơn', 'order': true},
          {'title': 'Đã chuyển rồi', 'next': 's3'},
        ],
      },
      {
        'id': 's3',
        'text': 'Shop cảm ơn {tên} ạ ❤️ Tiền về đúng mã là đơn tự chạy, xong shop báo mình liền. Nếu quên ghi mã thì mình gửi shop ảnh chụp giao dịch nhé.',
      },
    ],
  },
  {
    'name': 'Bảo hành - đơn bị tụt',
    'steps': [
      {
        'id': 's1',
        'text': 'Dạ shop xin lỗi vì bất tiện ạ 🙏 Mình gửi shop link đơn (hoặc mã đơn) bị tụt nhé, shop kiểm tra và bù miễn phí trong thời gian bảo hành.',
        'ask': 'note',
        'next': 's2',
      },
      {'id': 's2', 'text': 'Shop nhận rồi ạ ✅ Shop kiểm tra và gửi bảo hành ngay, có kết quả shop báo mình liền nhé.'},
    ],
  },
  {
    'name': 'Hỏi thời gian chạy',
    'steps': [
      {
        'id': 's1',
        'text': 'Dạ đơn thường bắt đầu sau 5–30 phút khi tiền về, tốc độ tuỳ dịch vụ (like/follow chạy dần cho tự nhiên, tránh bị Facebook quét). Xong shop tự nhắn mình ạ ✅',
        'buttons': [
          {'title': 'Xem bảng giá', 'flow': priceFlowId},
          {'title': 'Gặp nhân viên', 'next': 's2'},
        ],
      },
      {
        'id': 's2',
        'text': _nv,
        'buttons': [
          {'title': '🛒 Tự đặt đơn', 'order': true},
        ],
      },
    ],
  },
];

/// Kiểm tra trước khi lưu (như PC): nút trỏ tới bước đã xoá, bước rỗng. null = được.
/// Tên ngắn của một block (bước) để chọn gửi: dòng chữ đầu, tin mẫu /x, hoặc tên các thẻ.
String stepLabel(Map s) {
  final text = '${s['text'] ?? ''}'.trim().split('\n').first;
  final cards = [for (final c in (s['cards'] as List? ?? []).whereType<Map>()) '${c['title'] ?? ''}'].where((t) => t.isNotEmpty);
  final label = [
    if ('${s['tpl'] ?? ''}'.isNotEmpty) 'Tin mẫu /${s['tpl']}',
    if (text.isNotEmpty) text,
    if (cards.isNotEmpty) '🃏 ${cards.join(' · ')}',
  ].join(' · ');
  return label.isEmpty ? 'Bước ${s['id']}' : label;
}

/// Link Facebook nhận cho nút: http(s) có tên miền. Link sai thì Messenger từ chối cả tin của bước đó.
bool validBtnUrl(String s) {
  final u = Uri.tryParse(s.trim());
  return u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.contains('.');
}

String? flowProblem(Map f) {
  final steps = (f['steps'] as List? ?? []).whereType<Map>().toList();
  if ('${f['name'] ?? ''}'.trim().isEmpty) return 'Đặt tên kịch bản.';
  if (steps.isEmpty) return 'Kịch bản cần ít nhất 1 bước.';
  final ids = {for (final s in steps) '${s['id']}'};
  for (final s in steps) {
    final btns = [
      ...(s['buttons'] as List? ?? []),
      for (final c in (s['cards'] as List? ?? []).whereType<Map>()) ...(c['buttons'] as List? ?? []),
    ].whereType<Map>();
    if ('${s['text'] ?? ''}'.trim().isEmpty && '${s['tpl'] ?? ''}'.isEmpty && (s['cards'] as List? ?? []).isEmpty) return 'Bước ${s['id']} chưa có nội dung.';
    for (final b in btns) {
      if ('${b['title'] ?? ''}'.trim().isEmpty) return 'Bước ${s['id']} có nút chưa có chữ.';
      if (b['next'] != null && !ids.contains('${b['next']}')) return 'Nút "${b['title']}" ở bước ${s['id']} trỏ tới bước đã xoá.';
      if (b['url'] != null && !validBtnUrl('${b['url']}')) return 'Nút "${b['title']}" ở bước ${s['id']} có link chưa đúng (cần dạng https://…).';
      if (b['flow'] != null && '${b['flow']}'.isEmpty) return 'Nút "${b['title']}" ở bước ${s['id']} chưa chọn kịch bản.';
      if (b['next'] == null && b['url'] == null && b['flow'] == null && b['order'] != true) return 'Nút "${b['title']}" ở bước ${s['id']} chưa chọn làm gì.';
    }
    if (s['next'] != null && !ids.contains('${s['next']}')) return 'Bước ${s['id']} trỏ tới bước đã xoá.';
  }
  return null;
}

class FlowsScreen extends StatefulWidget {
  const FlowsScreen({super.key});
  @override
  State<FlowsScreen> createState() => _FlowsScreenState();
}

class _FlowsScreenState extends State<FlowsScreen> {
  // Mở lại màn: hiện ngay danh sách lần trước, tải bản mới ở nền.
  static (String?, List<Map>)? _last; // theo tài khoản: đổi tài khoản không thấy kịch bản của tài khoản cũ
  List<Map> flows = _last?.$1 == session.token ? _last!.$2 : [];
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    run();
  }

  Future<void> run([Map<String, dynamic> body = const {}]) async {
    setState(() => loading = true);
    try {
      flows = await flowsCall(body);
      _last = (session.token, flows);
      error = '';
    } catch (e) {
      error = friendlyError(e);
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> seed() async {
    setState(() => loading = true);
    try {
      // Đọc lại danh sách trên máy chủ trước: lần tải trước lỗi (danh sách rỗng) thì không tạo thêm bộ mẫu trùng.
      flows = await flowsCall();
      // Đã có kịch bản mẫu: ghi đè đúng kịch bản cùng tên (giữ mã để nút Bắt đầu / menu vẫn trỏ đúng).
      String? idOf(String name) => flows.where((f) => f['name'] == name).map((f) => '${f['id']}').firstOrNull;
      Map withId(Map f) => {...f, if (idOf('${f['name']}') != null) 'id': idOf('${f['name']}')};
      var list = await flowsCall({
        'save': [
          withId({'name': 'Bảng giá theo nền tảng', 'steps': priceSteps('s1')}),
        ],
      });
      final priceId = '${list.lastWhere((f) => f['name'] == 'Bảng giá theo nền tảng')['id']}';
      list = await flowsCall({'save': sampleFlows(priceId).map(withId).toList()});
      flows = list;
      _last = (session.token, flows);
      error = '';
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Đã tạo 5 kịch bản mẫu. Chọn "Chào & chọn dịch vụ" cho nút Bắt đầu ở Cài đặt bot › Page › Menu.')));
      }
    } catch (e) {
      error = friendlyError(e);
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> open([Map? f]) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => FlowEditScreen(f)));
    if (saved == true) run();
  }

  @override
  Widget build(BuildContext context) {
    final hasSamples = flows.any((f) => f['name'] == 'Bảng giá theo nền tảng');
    return Scaffold(
      appBar: AppBar(title: const Text('Kịch bản bot'), bottom: loadingBar(loading)),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => open(), icon: const Icon(Icons.add), label: const Text('Kịch bản')),
      body: RefreshIndicator(
        onRefresh: run,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: [
            if (error.isNotEmpty) errorBanner(error),
            if (!loading)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: hasSamples
                    ? OutlinedButton.icon(
                        onPressed: () async {
                          if (await confirm(
                            context,
                            'Cập nhật 5 kịch bản mẫu?',
                            'Ghi đè kịch bản mẫu bằng bản mới nhất (có nút Tự đặt đơn). Kịch bản Văn tự tạo giữ nguyên.',
                          ))
                            seed();
                        },
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('Cập nhật kịch bản mẫu bản mới'),
                      )
                    : FilledButton.icon(
                        onPressed: seed,
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('Tạo 5 kịch bản mẫu (bảng giá có ảnh, đặt đơn)'),
                      ),
              ),
            const SectionHeader('Kịch bản'),
            if (loading && flows.isEmpty)
              const SkeletonList(count: 4, card: true)
            else
            BsGroup(
              children: [
                if (flows.isEmpty && !loading) const ListTile(title: Text('Chưa có kịch bản')),
                for (final (i, f) in flows.indexed)
                  FadeSlideIn(
                    id: 'flow${f['id']}',
                    index: i,
                    child: ListTile(
                    leading: const BsIcon(Icons.account_tree_outlined, color: Bs.blue),
                    title: Text('${f['name']}'),
                    subtitle: Text(_summary(f), maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(f),
                  ),
                  ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Dùng kịch bản cho nút Bắt đầu, câu hỏi gợi ý, menu hoặc câu trả lời từ khoá (Cài đặt bot › Page). Nút "Đặt đơn" cho khách tự chọn dịch vụ, gói VIP/thường, gửi link, nhận báo giá + QR; tiền về đúng mã là app tự chạy đơn.',
                style: TextStyle(fontSize: 13, color: Bs.text2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _summary(Map f) {
    final steps = (f['steps'] as List? ?? []).whereType<Map>();
    final cards = steps.fold<int>(0, (n, s) => n + (s['cards'] as List? ?? []).length);
    final tpls = steps.where((s) => '${s['tpl'] ?? ''}'.isNotEmpty).map((s) => '/${s['tpl']}');
    return [
      '${steps.length} bước',
      if (cards > 0) '$cards thẻ',
      if (tpls.isNotEmpty) 'gửi ${tpls.join(', ')}',
      if (steps.any((s) => '$s'.contains('order: true'))) 'có Đặt đơn',
    ].join(' · ');
  }
}

/// Sửa 1 kịch bản: mỗi bước = tin mẫu / lời bot / thẻ / nút / hỏi khách.
class FlowEditScreen extends StatefulWidget {
  final Map? flow;
  const FlowEditScreen(this.flow, {super.key});
  @override
  State<FlowEditScreen> createState() => _FlowEditScreenState();
}

class _FlowEditScreenState extends State<FlowEditScreen> {
  late final Map<String, dynamic> f = _copy(
    widget.flow ??
        {
          'name': '',
          'steps': [
            {'id': 's1', 'text': ''},
          ],
        },
  );
  bool saving = false;
  late final String _start = _content; // bản lúc mở, để biết đã sửa gì chưa
  String get _content => _canon(_noEmpty(f));

  /// Bỏ danh sách nút / thẻ rỗng mà màn này tự thêm khi vẽ: không tính là đã sửa.
  static Object? _noEmpty(Object? v) => v is Map
      ? {
          for (final e in v.entries)
            if (e.value is! List || (e.value as List).isNotEmpty) e.key: _noEmpty(e.value),
        }
      : v is List
      ? [for (final x in v) _noEmpty(x)]
      : v;

  @override
  void initState() {
    super.initState();
    _start;
  }

  /// Kịch bản khác của tài khoản (danh sách màn trước vừa tải) để nút trỏ sang.
  List<Map> get others => [
    if (_FlowsScreenState._last case (final tok, final l) when tok == session.token)
      for (final x in l)
        if ('${x['id']}' != '${f['id']}') x,
  ];

  Future<void> _back() async {
    if (_content == _start || await confirm(context, 'Bỏ thay đổi chưa lưu?', 'Nội dung vừa sửa trong kịch bản này sẽ mất.')) {
      if (mounted) Navigator.pop(context);
    }
  }

  List<String> get ids => [for (final s in steps) '${s['id']}'];
  List<Map> get steps => (f['steps'] as List).cast<Map>();
  List<String> get tpls => [
    for (final t in (Cloud.part('tpl')['templates'] as List? ?? []).whereType<Map>())
      if ('${t['shortcut'] ?? ''}'.isNotEmpty) '${t['shortcut']}'.replaceFirst('/', ''),
  ];

  static Map<String, dynamic> _copy(Map m) => Map<String, dynamic>.from(_deep(m) as Map);
  static dynamic _deep(dynamic v) => v is Map
      ? {for (final e in v.entries) '${e.key}': _deep(e.value)}
      : v is List
      ? [for (final x in v) _deep(x)]
      : v;

  Future<void> save() async {
    final why = flowProblem(f);
    if (why != null) return _snack(why);
    if (saving) return; // chạm đúp: không lưu 2 kịch bản, không lùi 2 màn
    setState(() => saving = true);
    try {
      await flowsCall({
        'save': [f],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      // Kịch bản mới, rớt mạng: máy chủ có thể đã ghi. Đã có bản giống hệt thì coi như lưu xong (bấm Lưu lại không ra 2 kịch bản).
      String? id;
      if (f['id'] == null && isNetworkError(e)) {
        try {
          id = savedFlowId(await flowsCall(), f);
        } catch (_) {}
      }
      if (id != null) {
        f['id'] = id;
        if (mounted) Navigator.pop(context, true);
      } else {
        _snack(friendlyError(e));
      }
    }
    if (mounted) setState(() => saving = false);
  }

  Future<void> remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Xoá kịch bản "${f['name']}"?'),
        content: const Text('Câu trả lời từ khoá / nút Bắt đầu đang dùng kịch bản này sẽ bị gỡ.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Xoá')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await flowsCall({
        'remove': [f['id']],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _snack(friendlyError(e));
    }
  }

  void _snack(String m) => mounted ? ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m))) : null;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (did, _) => did ? null : _back(),
    child: Scaffold(
    appBar: AppBar(
      title: Text(widget.flow == null ? 'Kịch bản mới' : 'Sửa kịch bản'),
      actions: [
        if (f['id'] != null) IconButton(onPressed: remove, icon: const Icon(Icons.delete_outline), tooltip: 'Xoá'),
        TextButton(onPressed: saving ? null : save, child: const Text('Lưu')),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
      children: [
        TextFormField(
          initialValue: '${f['name'] ?? ''}',
          decoration: const InputDecoration(labelText: 'Tên kịch bản'),
          onChanged: (v) => f['name'] = v,
        ),
        for (final s in steps) _step(s),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => setState(() {
            var n = steps.length + 1;
            while (ids.contains('s$n')) {
              n++;
            }
            steps.add({'id': 's$n', 'text': ''});
          }),
          icon: const Icon(Icons.add),
          label: const Text('Thêm bước'),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            '{tên} = tên khách. ≤ 3 nút: hiện nút bấm; nhiều hơn: nút trả lời nhanh. Thẻ: tối đa 10 thẻ, mỗi thẻ 3 nút. Nút ≤ 20 ký tự.',
            style: TextStyle(fontSize: 12, color: Bs.text2),
          ),
        ),
      ],
    ),
  ));

  Widget _step(Map s) {
    final buttons = (s['buttons'] ??= <Map>[]) as List;
    final cards = (s['cards'] ??= <Map>[]) as List;
    return Card(
      key: ObjectKey(s), // xoá một bước không làm ô nhập của bước sau hiện chữ của bước vừa xoá
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Chip(label: Text('Bước ${s['id']}')),
                const Spacer(),
                if (steps.length > 1) IconButton(onPressed: () => setState(() => steps.remove(s)), icon: const Icon(Icons.close), tooltip: 'Xoá bước'),
              ],
            ),
            DropdownButtonFormField<String>(
              initialValue: tpls.contains('${s['tpl'] ?? ''}') ? '${s['tpl']}' : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Gửi tin mẫu (chữ + ảnh)'),
              items: [
                const DropdownMenuItem(value: '', child: Text('— không —')),
                for (final t in tpls) DropdownMenuItem(value: t, child: Text('/$t')),
              ],
              onChanged: (v) => setState(() => v == null || v.isEmpty ? s.remove('tpl') : s['tpl'] = v),
            ),
            TextFormField(
              initialValue: '${s['text'] ?? ''}',
              minLines: 2,
              maxLines: 8,
              decoration: const InputDecoration(labelText: 'Bot nói'),
              onChanged: (v) => s['text'] = v,
            ),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: '${s['ask'] ?? ''}',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Hỏi khách'),
                    items: const [
                      DropdownMenuItem(value: '', child: Text('không hỏi')),
                      DropdownMenuItem(value: 'name', child: Text('tên')),
                      DropdownMenuItem(value: 'phone', child: Text('SĐT')),
                      DropdownMenuItem(value: 'address', child: Text('địa chỉ')),
                      DropdownMenuItem(value: 'note', child: Text('ghi chú / link')),
                    ],
                    onChanged: (v) => setState(() => v == null || v.isEmpty ? s.remove('ask') : s['ask'] = v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: _target('Rồi sang', s['next'], (v) => setState(() => v == null ? s.remove('next') : s['next'] = v))),
              ],
            ),
            for (final b in buttons.cast<Map>()) _button(b, () => setState(() => buttons.remove(b))),
            for (final c in cards.cast<Map>()) _card(c, () => setState(() => cards.remove(c))),
            Wrap(
              spacing: 8,
              children: [
                if (buttons.length < 13 && cards.isEmpty)
                  TextButton.icon(
                    onPressed: () => setState(() => buttons.add(<String, dynamic>{'title': ''})),
                    icon: const Icon(Icons.smart_button_outlined),
                    label: const Text('Nút'),
                  ),
                if (cards.length < 10 && buttons.isEmpty)
                  TextButton.icon(
                    onPressed: () => setState(() => cards.add(<String, dynamic>{'title': '', 'buttons': <Map>[]})),
                    icon: const Icon(Icons.view_carousel_outlined),
                    label: const Text('Thẻ có ảnh'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _target(String label, dynamic value, void Function(String?) set) => DropdownButtonFormField<String>(
    initialValue: ids.contains('$value') ? '$value' : '',
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      const DropdownMenuItem(value: '', child: Text('— kết thúc —')),
      for (final id in ids) DropdownMenuItem(value: id, child: Text('Bước $id')),
    ],
    onChanged: (v) => set(v == null || v.isEmpty ? null : v),
  );

  /// Nút: sang bước / Đặt đơn / mở link / chạy kịch bản khác.
  Widget _button(Map b, VoidCallback remove) {
    final kind = b['order'] == true ? 'order' : (b['url'] != null ? 'url' : (b['flow'] != null ? 'flow' : 'step'));
    void setKind(String? k) => setState(() {
      for (final x in ['next', 'url', 'flow', 'order', 'platform']) {
        b.remove(x);
      }
      if (k == 'order') b['order'] = true;
      if (k == 'url') b['url'] = 'https://';
      if (k == 'flow') b['flow'] = '';
    });
    return Padding(
      key: ObjectKey(b),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          const Icon(Icons.smart_button_outlined, size: 18, color: Bs.text2),
          const SizedBox(width: 6),
          Expanded(
            flex: 3,
            child: TextFormField(
              initialValue: '${b['title'] ?? ''}',
              maxLength: 20,
              decoration: const InputDecoration(labelText: 'Chữ trên nút', counterText: ''),
              onChanged: (v) => b['title'] = v,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              initialValue: kind,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Khi bấm'),
              items: [
                const DropdownMenuItem(value: 'step', child: Text('sang bước')),
                const DropdownMenuItem(value: 'order', child: Text('Đặt đơn')),
                const DropdownMenuItem(value: 'url', child: Text('mở link')),
                if (kind == 'flow' || others.isNotEmpty) const DropdownMenuItem(value: 'flow', child: Text('kịch bản khác')),
              ],
              onChanged: setKind,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 3,
            child: switch (kind) {
              'step' => _target('Bước', b['next'], (v) => setState(() => v == null ? b.remove('next') : b['next'] = v)),
              'url' => TextFormField(
                initialValue: '${b['url']}',
                decoration: const InputDecoration(labelText: 'Link'),
                onChanged: (v) => b['url'] = v.trim(),
              ),
              'order' => DropdownButtonFormField<String>(
                initialValue: '${b['platform'] ?? ''}',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Nền tảng'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('khách chọn')),
                  for (final p in ['Facebook', 'TikTok', 'Instagram', 'YouTube', 'Shopee', 'Threads']) DropdownMenuItem(value: p, child: Text(p)),
                ],
                onChanged: (v) => setState(() => v == null || v.isEmpty ? b.remove('platform') : b['platform'] = v),
              ),
              _ => DropdownButtonFormField<String>(
                initialValue: others.any((x) => '${x['id']}' == '${b['flow']}') ? '${b['flow']}' : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Kịch bản'),
                items: [for (final x in others) DropdownMenuItem(value: '${x['id']}', child: Text('${x['name']}', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => b['flow'] = v ?? ''),
              ),
            },
          ),
          IconButton(onPressed: remove, icon: const Icon(Icons.close, size: 18)),
        ],
      ),
    );
  }

  Widget _card(Map c, VoidCallback remove) {
    final btns = (c['buttons'] ??= <Map>[]) as List;
    const images = ['facebook', 'tiktok', 'instagram', 'youtube', 'combo', 'live', 'support', 'order'];
    final img = '${c['image'] ?? ''}';
    return Container(
      key: ObjectKey(c),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: Bs.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (img.startsWith('http'))
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 1.91,
                child: Image.network(
                  img,
                  fit: BoxFit.cover,
                  cacheWidth: (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round(),
                  frameBuilder: Motion.fadeInFrame,
                  errorBuilder: (_, _, _) => const ColoredBox(color: Bs.bg),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: images.map((k) => '$botImg/$k.jpg').contains(img) ? img : '',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Ảnh thẻ'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('— không / link riêng —')),
                    for (final k in images) DropdownMenuItem(value: '$botImg/$k.jpg', child: Text(k)),
                  ],
                  onChanged: (v) => setState(() => v == null || v.isEmpty ? c.remove('image') : c['image'] = v),
                ),
              ),
              IconButton(onPressed: remove, icon: const Icon(Icons.close), tooltip: 'Xoá thẻ'),
            ],
          ),
          TextFormField(
            initialValue: img.startsWith('http') && !img.startsWith(botImg) ? img : '',
            decoration: const InputDecoration(labelText: 'Hoặc link ảnh riêng (tỉ lệ 1.91:1)'),
            onChanged: (v) => setState(() => v.trim().isEmpty ? c.remove('image') : c['image'] = v.trim()),
          ),
          TextFormField(
            initialValue: '${c['title'] ?? ''}',
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Tiêu đề', counterText: ''),
            onChanged: (v) => c['title'] = v,
          ),
          TextFormField(
            initialValue: '${c['subtitle'] ?? ''}',
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Dòng phụ', counterText: ''),
            onChanged: (v) => c['subtitle'] = v,
          ),
          for (final b in btns.cast<Map>()) _button(b, () => setState(() => btns.remove(b))),
          if (btns.length < 3)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => setState(() => btns.add(<String, dynamic>{'title': ''})), icon: const Icon(Icons.add), label: const Text('Nút trên thẻ')),
            ),
        ],
      ),
    );
  }
}
