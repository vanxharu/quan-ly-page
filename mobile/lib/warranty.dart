import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';
import 'fbuid.dart';
import 'main.dart';
import 'orderdetail.dart' show refillDone, refillVi;
import 'theme.dart';
import 'ticket.dart';

const _day = 86400000;

/// Số ngày bảo hành của máy chủ, như warrDays của PC: "Bảo hành 30 ngày" / "BH 1 tháng" trong tên; có cờ refill mà không ghi số → 30.
int warrantyDays(Map o, SmmService? s) {
  final name = '${o['serviceName'] ?? ''} ${s?.name ?? ''}';
  if (RegExp(r'không bảo hành|\bkbh\b', caseSensitive: false).hasMatch(name)) return 0;
  final m = RegExp(r'(?:bảo hành|\bbh)\s*(\d+)\s*(ngày|tháng|năm|d|m)?', caseSensitive: false).firstMatch(name);
  if (m != null) {
    final unit = (m[2] ?? '').toLowerCase();
    return int.parse(m[1]!) * (unit == 'tháng' || unit == 'm' ? 30 : (unit == 'năm' ? 365 : 1));
  }
  return o['refillable'] == true || s?.refill == true ? 30 : 0;
}

/// Đơn còn gửi được yêu cầu bảo hành miễn phí (refill) không, và lý do. Như warrState của PC.
(bool, String) warrantyState(Map o, SmmService? s, {int? at}) {
  final t = at ?? now(), days = warrantyDays(o, s), last = (o['refills'] as List?)?.lastOrNull;
  if ('${o['providerOrderId'] ?? ''}'.isEmpty) return (false, 'Đơn không có mã Baostar');
  if (last is Map && !refillDone.hasMatch('${last['status'] ?? ''}')) return (false, 'Đang bảo hành (${refillVi('${last['status'] ?? ''}').toLowerCase()})');
  if (days == 0) return (false, 'Máy chủ không bảo hành');
  if (o['status'] != 'done') return (false, 'Đơn chưa chạy xong');
  final done = ((o['completedAt'] ?? o['updatedAt'] ?? o['at'] ?? 0) as num).toInt(), end = done + days * _day;
  if (t > end) return (false, 'Hết hạn bảo hành ${shortDate(end)}');
  if (t - done < _day) return (false, 'Chưa đủ 24 giờ từ lúc chạy xong');
  return (true, 'Còn ${((end - t) / _day).ceil()} ngày bảo hành');
}

/// Đơn cũ của khách bảo hành được (90 ngày, có link, không huỷ, không phải đơn bù), mới nhất trước.
List<Map> warrantyOrders(Conversation c, {List<Map>? orders, int? at}) =>
    customerHistory(c.customerId, crmKey(c.page.id, c.customerName), quotes: const [], orders: orders ?? Cloud.items('orders'))
        .where(
          (o) =>
              o['source'] == 'service' &&
              o['warrantyFor'] == null &&
              o['status'] != 'cancelled' &&
              '${o['link'] ?? ''}'.isNotEmpty &&
              ((o['at'] ?? 0) as num) > (at ?? now()) - 90 * _day,
        )
        .toList();

/// Bài của gói VIP [o] còn thiếu [miss] like, cần một đơn like lẻ bù. [id] = mã bài Facebook.
typedef VipShort = ({Map o, String id, String link, String text, int miss});

// Không chứa "vip like" / "theo tháng": tên đó làm app và máy chủ coi đơn bù là gói tháng.
const _vipBuName = 'Bù like bài viết';
const _vipBuSvcKey = 'vipBuSvc'; // máy chủ like lẻ dùng lần trước

/// Một đơn cũ trong màn bảo hành: máy chủ, link, số lượng nhớ theo đơn đó, sửa được khi tạo đơn bù.
class _Item {
  final Map o;
  final TextEditingController link, qty;
  String serviceId;
  bool on = false, free = false, busy = false, unsure = false;
  String error = '', done = '';
  _Item(this.o)
    : link = TextEditingController(text: '${o['link']}'),
      qty = TextEditingController(text: '${orderQty(o)}'),
      serviceId = '${o['serviceId'] ?? ''}',
      post = null;
  _Item.vip(VipShort p)
    : o = p.o,
      link = TextEditingController(text: p.link),
      qty = TextEditingController(text: '${p.miss}'),
      serviceId = '',
      post = p;
  final VipShort? post; // bù cho một bài của gói VIP

  String get target {
    final l = link.text.trim();
    return RegExp(r'^\d{5,30}$').hasMatch(l) ? uidUrl(l) : l; // dán thẳng UID cũng được, như màn tạo đơn
  }

  int get q => parseMoney(qty.text);

  /// Lúc (ms) tạo đơn bù lần trước mà chưa rõ Baostar đã nhận, 0 = không. Lưu ở đơn gốc, chung với PC: đóng màn, tắt app hay sang máy khác vẫn còn.
  /// Gói VIP có nhiều bài nên dấu ghi riêng từng bài.
  int get buUnsure => _at('buUnsure', 'buPosts');
  int _at(String k, String posts) => (num.tryParse('${(post == null ? o[k] : (o[posts] as Map?)?[post!.id]) ?? 0}') ?? 0).toInt();

  /// Lúc (ms) Văn xác nhận đơn bù đó đã có trên Baostar, 0 = chưa. Chung với PC: hết cảnh báo nhưng không tích sẵn để bù lần nữa.
  int get buSeenAt => _at('buSeenAt', 'buSeenPosts');
  bool get risky => free ? unsure : buUnsure > 0;
}

/// Bảo hành đơn cho khách ngay trong hội thoại: chọn đơn cũ → gửi yêu cầu bù miễn phí (refill) hoặc tạo đơn bù (khách không trả tiền).
class WarrantySheet extends StatefulWidget {
  final Conversation? c; // null chỉ khi bù bài VIP của đơn không gắn khách Messenger
  final List<VipShort> vip; // có = chỉ lên đơn like lẻ bù cho các bài này
  const WarrantySheet(this.c, {this.vip = const [], super.key});
  @override
  State<WarrantySheet> createState() => _WarrantySheetState();
}

class _WarrantySheetState extends State<WarrantySheet> {
  List<_Item> items = [];
  Map<String, SmmService> svcs = {};
  bool loading = true, busy = false;
  String msg = '';
  bool get vip => widget.vip.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final i in items) {
      i.link.dispose();
      i.qty.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    await Cloud.load(session.token!).catchError((_) {}); // lỗi mạng: dùng bản đã lưu trên máy
    if (!mounted) return;
    setState(() {
      items = vip ? [for (final p in widget.vip) _Item.vip(p)] : [for (final o in warrantyOrders(widget.c!)) _Item(o)];
      for (final i in items) {
        if (vip && _made(i) == null && i.buUnsure == 0 && i.buSeenAt == 0) i.on = true;
      }
      if (!vip && items.length == 1 && items.first.buUnsure == 0 && items.first.buSeenAt == 0) items.first.on = true;
    });
    try {
      final all = items.isEmpty ? <SmmService>[] : await (await BaostarStore.load()).services(usdRate: usdRate);
      svcs = {for (final s in all) s.id: s};
      final last = svcs[vip ? (await SharedPreferences.getInstance()).getString(_vipBuSvcKey) : null];
      for (final i in items) {
        if (last != null) _use(i, last);
      }
    } catch (e) {
      msg = 'Chưa tải được máy chủ Baostar: ${friendlyError(e)}';
    }
    if (!mounted) return;
    setState(() {
      loading = false;
      for (final i in items) {
        i.free = !vip && _state(i).$1; // còn bảo hành thì chọn sẵn cách miễn phí
      }
    });
  }

  void _use(_Item i, SmmService s) {
    i.serviceId = s.id;
    i.error = '';
    if (vip && i.q < s.min) i.qty.text = '${s.min}'; // thiếu ít hơn mức tối thiểu của máy chủ
  }

  (bool, String) _state(_Item i) => warrantyState(i.o, svcs['${i.o['serviceId']}']);

  /// Đơn bù đã tạo cho đơn này trước đây (trên điện thoại hoặc PC), mới nhất trước.
  Map? _made(_Item i) => (Cloud.items(
    'orders',
  ).where((o) => i.post != null ? '${o['vipPost']}' == i.post!.id && o['status'] != 'cancelled' : '${o['warrantyFor'] ?? ''}' == '${i.o['id']}').toList()..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num))).firstOrNull;

  String? _check(_Item i) {
    if (i.free) return _state(i).$1 ? null : _state(i).$2;
    final s = svcs[i.serviceId];
    if (vip && i.serviceId.isEmpty) return 'Chưa chọn máy chủ like lẻ, bấm Chọn.';
    if (vip && s != null && isVipOrder({'serviceName': s.name})) return 'Đây là gói theo tháng, hãy chọn máy chủ tăng like bài viết.';
    if (s == null) return 'Máy chủ cũ #${i.serviceId} không còn trên Baostar, bấm Đổi để chọn máy chủ khác.';
    if (!RegExp(r'^https?://\S+$').hasMatch(i.target)) return 'Link chưa đúng.';
    if (i.q < s.min || i.q > s.max) return 'Số lượng phải từ ${count(s.min)} đến ${count(s.max)}.';
    if (s.needsComments && '${i.o['comments'] ?? ''}'.trim().isEmpty) return 'Đơn cũ không lưu nội dung bình luận: hãy tạo ở "Tạo đơn đặt hàng".';
    return null;
  }

  List<_Item> get _todo => [
    for (final i in items)
      if (i.on && i.done.isEmpty) i,
  ];
  num _cost(_Item i) => i.free ? 0 : (svcs[i.serviceId]?.cost(i.q) ?? 0);

  Future<void> _pick(_Item i) async {
    final p = platformOf('${svcs[i.serviceId]?.category ?? ''} ${i.o['serviceName']} ${i.o['link']}')?.$1;
    final s = await Navigator.push<SmmService>(context, MaterialPageRoute(builder: (_) => NewOrderScreen(pickOnly: true, platform: p)));
    if (s == null || !mounted) return;
    setState(() {
      svcs[s.id] = s;
      for (final x in vip ? items.where((x) => x.done.isEmpty) : [i]) {
        _use(x, s); // các bài bù cùng một loại like: chọn một lần
      }
    });
    if (vip) (await SharedPreferences.getInstance()).setString(_vipBuSvcKey, s.id).ignore();
  }

  Future<void> _go() async {
    final todo = _todo;
    if (busy || todo.isEmpty) return;
    for (final i in todo) {
      i.error = _check(i) ?? '';
    }
    setState(() {});
    if (todo.any((i) => i.error.isNotEmpty)) return;
    if (todo.any((i) => !i.free)) {
      setState(() => busy = true);
      final fresh = await freshOrders([for (final i in todo) i.o]); // máy tính có thể vừa tạo đơn bù dở cho chính đơn này
      if (!mounted) return;
      setState(() {
        busy = false;
        for (final (k, i) in todo.indexed) {
          i.o['buUnsure'] = fresh[k]['buUnsure'] ?? 0;
          i.o['buPosts'] = fresh[k]['buPosts'];
        }
      });
    }
    final ok = await confirm(
      context,
      vip ? 'Lên gói lẻ bù ${todo.length} bài?' : 'Bảo hành ${todo.length} đơn?',
      [
        for (final i in todo)
          '• ${vip ? _vipBuName : custLabel(i.o)}: ${i.free ? 'yêu cầu Baostar bù miễn phí đơn #${i.o['providerOrderId']}' : 'tạo đơn bù ${count(i.q)}, máy chủ #${i.serviceId}, gốc ~${money(_cost(i))}\n${i.target}'}'
              '${i.risky ? '\n⚠️ Lần trước mất kết nối, có thể đã gửi rồi: xem Lịch sử trên Baostar trước khi gửi lại.' : ''}',
        if (vip && widget.c != null) 'Lên đơn xong app tự gửi khách tin báo kèm ảnh.',
      ].join('\n\n'),
    );
    if (!ok || !mounted || busy) return;
    setState(() => busy = true);
    try {
      final sent = <_Item>[];
      for (final i in todo) {
        setState(() => i.busy = true);
        try {
          i.free ? await _refill(i) : await _place(i);
          i.unsure = false;
          sent.add(i);
        } catch (e) {
          i.error = friendlyError(e);
          if (placeUnsure(e)) {
            i.unsure = true;
            i.on = false; // bấm lại không tự gửi thêm lần nữa
            i.error = '${i.error} · Chưa rõ Baostar đã nhận chưa. Xem Lịch sử trên Baostar trước khi gửi lại.';
          }
        }
        if (!mounted) return;
        setState(() => i.busy = false);
      }
      if (sent.isNotEmpty) await _tell(sent);
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && items.every((i) => i.error.isEmpty) && items.any((i) => i.done.isNotEmpty)) Navigator.pop(context);
  }

  Future<void> _refill(_Item i) async {
    // Bản mới nhất: PC có thể vừa gửi yêu cầu cho chính đơn này.
    final o = (await freshOrders([i.o])).first, st = warrantyState(o, svcs['${o['serviceId']}']);
    if (!st.$1) throw ApiError(st.$2);
    final id = await (await BaostarStore.load()).refill('${o['providerOrderId']}');
    i.done = 'Đã gửi yêu cầu bảo hành (mã $id)';
    o['refills'] = [
      ...(o['refills'] as List? ?? []),
      {'id': id, 'at': now(), 'status': 'Pending'},
    ];
    try {
      await Cloud.saveList('orders', upsert: [o]);
    } catch (e) {
      i.done += ', chưa lưu được lên máy chủ';
    }
  }

  Future<void> _place(_Item i) async {
    final s = svcs[i.serviceId]!, c = widget.c;
    final line = {
      ...newLine(
        svc: s,
        link: i.target,
        qty: i.q,
        sell: 0,
        comments: s.needsComments ? '${i.o['comments'] ?? ''}' : '',
        displayName: '🛡 ${vip ? _vipBuName : 'Bù bảo hành · ${custLabel(i.o)}'}',
      ),
      'vipPost': ?i.post?.id,
      'warrantyFor': i.o['id'],
      'warrantyCode': i.o['providerOrderId'],
    };
    final uids = await askUids(context, [line]);
    if (uids == null) throw ApiError('Máy chủ này cần UID, chưa tạo đơn.');
    if (uids['${line['id']}'] case final u?) line['uid'] = u;
    // Ghi dấu trước khi gửi: app bị tắt giữa chừng thì lần sau vẫn biết mà hỏi. Không ghi được thì chưa gửi gì.
    try {
      await _mark(i, now());
    } catch (e) {
      throw ApiError('Chưa tạo đơn bù, chưa lưu được lên máy chủ: ${friendlyError(e)}');
    }
    final String id;
    try {
      id = await placeLine({
        if (c == null || vip)
          for (final k in const ['customerKey', 'psid', 'pageKey', 'pageName', 'pageAvatar', 'customer']) k: i.o[k]
        else ...{
          'customerKey': crmKey(c.page.id, c.customerName),
          'psid': c.customerId,
          'pageKey': c.page.id,
          'pageName': c.page.name,
          'pageAvatar': c.page.picture,
          'customer': {'name': c.customerName},
        },
        'paidAmount': 0,
      }, line);
    } catch (e) {
      if (!placeUnsure(e)) await _mark(i, 0).catchError((_) {}); // Baostar từ chối rõ ràng
      rethrow;
    }
    i.done = 'Đã tạo đơn bù #$id';
    await _mark(i, 0).catchError((_) {}); // không xoá được dấu thì lần sau chỉ bị hỏi thừa
  }

  /// Văn đã xem Baostar thấy đơn bù có rồi: bỏ dấu, thôi hỏi.
  Future<void> _clear(_Item i) async {
    setState(() => busy = true);
    try {
      await _mark(i, 0, seen: now());
      i.on = false;
      i.error = '';
    } catch (e) {
      i.error = 'Chưa bỏ được cảnh báo: ${friendlyError(e)}';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _mark(_Item i, int at, {int? seen}) async {
    if (!mounted) throw ApiError('Màn bảo hành đã đóng'); // đang gửi thì không tự đóng được: đã đăng xuất, không ghi vào kho người khác
    final o = Cloud.items('orders').where((o) => o['id'] == i.o['id']).firstOrNull ?? i.o;
    final id = i.post?.id;
    final patch = id == null
        ? {'buUnsure': at, 'buSeenAt': ?seen}
        : {
            'buPosts': {...?(o['buPosts'] as Map?), id: at},
            if (seen != null) 'buSeenPosts': {...?(o['buSeenPosts'] as Map?), id: seen},
          };
    await Cloud.saveList('orders', upsert: [{...o, ...patch}]);
    patch.forEach((k, v) => i.o[k] = v);
  }

  /// Báo khách. Bảo hành: chữ sửa được, chỉ gửi khi bấm Gửi. Bù bài VIP: tự gửi, nên chữ và ảnh không nhắc bảo hành.
  Future<void> _tell(List<_Item> sent) async {
    final text = TextEditingController(
      text: vip
          ? [
              'Dạ gói VIP like có ${sent.length} bài lên chưa đủ, shop đã lên thêm like bù cho mình rồi ạ, mình không phải trả thêm nha:',
              for (final i in sent) '• Bù ${count(i.q)} like\n${i.target}',
              'Like đang lên dần, mình để ý giúp shop nhé ❤️',
            ].join('\n')
          : [
        'Dạ shop đã nhận bảo hành ${sent.length} đơn cho mình ạ:',
        for (final i in sent) '• ${custLabel(i.o)}${i.free ? '' : ': bù ${count(i.q)}'}\n${i.free ? i.o['link'] : i.target}',
        'Hệ thống đang bù, xong em báo mình ngay ạ 🙏',
      ].join('\n'),
    );
    // Bù bài VIP: Văn đã bấm lên đơn thì gửi luôn (chốt 31/12/2026).
    final ok = vip && widget.c != null || await bsDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Nhắn khách'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [for (final i in sent) i.done].join('\n'),
              style: const TextStyle(color: Bs.green, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Flexible(child: TextField(controller: text, maxLines: 8, minLines: 3)),
            const SizedBox(height: 8),
            Text(widget.c == null ? 'Đơn này không gắn khách Messenger: chép tin rồi gửi khách ở nơi mình đang nhắn.' : 'Gửi kèm ảnh thông báo bảo hành.', style: TextStyle(fontSize: 13, color: Bs.text2)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Không nhắn')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(widget.c == null ? 'Chép tin' : 'Gửi khách')),
        ],
      ),
    ) == true;
    if (!ok || !mounted) return;
    final m = ScaffoldMessenger.of(context), c = widget.c;
    if (c == null) {
      await Clipboard.setData(ClipboardData(text: text.text));
      m.showSnackBar(const SnackBar(content: Text('Đã chép tin.')));
      return;
    }
    try {
      await sendTextTo(c, text.text);
      unawaited(
        sendOrderTicket(c.page, c.customerId, TicketKind.warranty, [
          for (final i in sent)
            {
              ...i.o,
              if (vip) ...{'displayName': _vipBuName, 'vipPost': i.post!.id},
              'customer': {'name': c.customerName},
              'link': i.free ? i.o['link'] : i.target,
              'bu': i.free ? 0 : i.q,
            },
        ]),
      );
      m.showSnackBar(SnackBar(content: Text(vip ? 'Đã lên ${sent.length} đơn bù và nhắn khách.' : 'Đã nhắn khách.')));
    } catch (e) {
      if (vip) await Clipboard.setData(ClipboardData(text: text.text)).catchError((_) {});
      m.showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(vip ? 'Đã lên đơn bù, nhưng chưa nhắn được khách: ${friendlyError(e)}. Tin đã chép sẵn để dán.' : 'Đã bảo hành, nhưng nhắn khách lỗi: ${friendlyError(e)}')));
    }
  }

  Widget _card(_Item i) {
    final o = i.o, s = svcs[i.serviceId], made = _made(i), locked = busy || i.done.isNotEmpty;
    final (free, why) = _state(i);
    const small = TextStyle(fontSize: 13, color: Bs.text2);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CheckboxListTile(
              value: i.on,
              onChanged: locked ? null : (v) => setState(() => i.on = v!),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: Text(i.post == null ? '${custLabel(o)} · ${count(orderQty(o))}' : i.post!.text.isEmpty ? '(bài không có chữ)' : i.post!.text, maxLines: i.post == null ? null : 2, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                i.post != null ? 'Thiếu ${count(i.post!.miss)} like · gói #${o['providerOrderId'] ?? ''}\n${i.post!.link}' : '#${o['providerOrderId'] ?? ''} · ${shortDate(o['at'])} · ${statusVi('${o['svcStatus'] ?? o['status'] ?? ''}')}\n${o['link']}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (made != null)
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 4),
                child: Text(
                  'Đã có đơn bù #${made['providerOrderId']} (${count(orderQty(made))}) ngày ${shortDate(made['at'])} · ${statusVi('${made['svcStatus'] ?? ''}')}',
                  style: const TextStyle(fontSize: 13, color: Bs.amber, fontWeight: FontWeight.w600),
                ),
              ),
            if (i.buUnsure > 0 && i.done.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 4),
                child: Text(
                  '⚠️ Tạo đơn bù lúc ${shortDate(i.buUnsure)} chưa rõ Baostar đã nhận chưa. Xem Lịch sử đơn trên Baostar trước khi tạo lại.',
                  style: const TextStyle(fontSize: 13, color: Bs.red),
                ),
              ),
            if (i.buUnsure > 0 && i.done.isEmpty) TextButton(onPressed: locked ? null : () => _clear(i), child: const Text('Đã có đơn, bỏ cảnh báo')),
            if (i.buSeenAt > 0 && i.buUnsure == 0 && i.done.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 4),
                child: Text('Bạn đã xác nhận có đơn bù trên Baostar (${shortDate(i.buSeenAt)})', style: small),
              ),
            if (i.on && i.done.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!vip) Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Baostar bù miễn phí'),
                          selected: i.free,
                          onSelected: locked || !free ? null : (_) => setState(() => i.free = true),
                        ),
                        ChoiceChip(label: const Text('Tạo đơn bù'), selected: !i.free, onSelected: locked ? null : (_) => setState(() => i.free = false)),
                      ],
                    ),
                    if (!vip) Text(i.free ? '$why. Baostar bù đúng đơn cũ nên không cần sửa gì.' : why, style: small),
                    if (!i.free) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s == null && i.serviceId.isEmpty ? (loading ? 'Đang tải máy chủ…' : 'Chưa chọn máy chủ like lẻ') : s == null ? 'Máy chủ #${i.serviceId}: ${loading ? 'đang tải…' : 'không còn trên Baostar'}' : 'Máy chủ #${s.id} · ${s.name}',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(onPressed: locked ? null : () => _pick(i), child: Text(i.serviceId.isEmpty ? 'Chọn' : 'Đổi')),
                        ],
                      ),
                      TextField(
                        controller: i.link,
                        enabled: !locked,
                        keyboardType: TextInputType.url,
                        onChanged: (_) => setState(() => i.error = ''),
                        decoration: InputDecoration(
                          labelText: 'Link',
                          suffixIcon: locked ? null : CopyPaste(i.link, onChanged: (_) => setState(() => i.error = '')),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: i.qty,
                        enabled: !locked,
                        keyboardType: TextInputType.phone,
                        inputFormatters: qtyInput,
                        onChanged: (_) => setState(() => i.error = ''),
                        decoration: InputDecoration(
                          labelText: 'Số lượng bù',
                          helperText: s == null ? null : 'Từ ${count(s.min)} đến ${count(s.max)} · gốc ~${money(_cost(i))}',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (i.busy) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
            if (i.done.isNotEmpty || i.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 6),
                child: Text(i.done.isNotEmpty ? i.done : i.error, style: TextStyle(color: i.done.isNotEmpty ? Bs.green : Bs.red)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final todo = _todo, cost = todo.fold<num>(0, (t, i) => t + _cost(i));
    return PopScope(
      canPop: !busy, // đang gửi dở: không cho đóng, tránh bỏ sót đơn
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text('${vip ? 'Lên gói lẻ bù' : 'Bảo hành'} · ${widget.c?.customerName ?? 'Khách'}'),
          bottom: loadingBar(loading || busy),
          actions: [IconButton(tooltip: 'Đóng', onPressed: busy ? null : () => Navigator.pop(context), icon: const Icon(Icons.close))],
        ),
        body: items.isEmpty
            ? Center(child: Text(loading ? 'Đang tải đơn…' : 'Khách này chưa có đơn dịch vụ nào trong 90 ngày.'))
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (msg.isNotEmpty) Text(msg, style: const TextStyle(color: Bs.red)),
                  Text('${vip ? 'Mỗi bài lên một đơn like lẻ cho đủ số của gói' : 'Chọn đơn cũ cần bảo hành'}. Khách không trả thêm tiền, tiền gốc của đơn bù tính vào chi phí.', style: TextStyle(color: Bs.text2)),
                  for (final i in items) _card(i),
                ],
              ),
        bottomNavigationBar: items.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.icon(
                    onPressed: busy || loading || todo.isEmpty ? null : _go,
                    icon: const Icon(Icons.shield_outlined),
                    label: Text(todo.isEmpty ? (vip ? 'Chọn bài để lên gói bù' : 'Chọn đơn để bảo hành') : '${vip ? 'Lên gói bù ${todo.length} bài' : 'Bảo hành ${todo.length} đơn'}${cost > 0 ? ' · gốc ~${money(cost)}' : ''}'),
                  ),
                ),
              ),
      ),
    );
  }
}
