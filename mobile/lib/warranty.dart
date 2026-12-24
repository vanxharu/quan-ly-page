import 'dart:async';

import 'package:flutter/material.dart';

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
      serviceId = '${o['serviceId'] ?? ''}';

  String get target {
    final l = link.text.trim();
    return RegExp(r'^\d{5,30}$').hasMatch(l) ? uidUrl(l) : l; // dán thẳng UID cũng được, như màn tạo đơn
  }

  int get q => parseMoney(qty.text);

  /// Lúc (ms) tạo đơn bù lần trước mà chưa rõ Baostar đã nhận, 0 = không. Lưu ở đơn gốc, chung với PC: đóng màn, tắt app hay sang máy khác vẫn còn.
  int get buUnsure => (num.tryParse('${o['buUnsure'] ?? 0}') ?? 0).toInt();

  /// Lúc (ms) Văn xác nhận đơn bù đó đã có trên Baostar, 0 = chưa. Chung với PC: hết cảnh báo nhưng không tích sẵn để bù lần nữa.
  int get buSeenAt => (num.tryParse('${o['buSeenAt'] ?? 0}') ?? 0).toInt();
  bool get risky => free ? unsure : buUnsure > 0;
}

/// Bảo hành đơn cho khách ngay trong hội thoại: chọn đơn cũ → gửi yêu cầu bù miễn phí (refill) hoặc tạo đơn bù (khách không trả tiền).
class WarrantySheet extends StatefulWidget {
  final Conversation c;
  const WarrantySheet(this.c, {super.key});
  @override
  State<WarrantySheet> createState() => _WarrantySheetState();
}

class _WarrantySheetState extends State<WarrantySheet> {
  List<_Item> items = [];
  Map<String, SmmService> svcs = {};
  bool loading = true, busy = false;
  String msg = '';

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
      items = [for (final o in warrantyOrders(widget.c)) _Item(o)];
      if (items.length == 1 && items.first.buUnsure == 0 && items.first.buSeenAt == 0) items.first.on = true;
    });
    try {
      final all = items.isEmpty ? <SmmService>[] : await (await BaostarStore.load()).services(usdRate: usdRate);
      svcs = {for (final s in all) s.id: s};
    } catch (e) {
      msg = 'Chưa tải được máy chủ Baostar: ${friendlyError(e)}';
    }
    if (!mounted) return;
    setState(() {
      loading = false;
      for (final i in items) {
        i.free = _state(i).$1; // còn bảo hành thì chọn sẵn cách miễn phí
      }
    });
  }

  (bool, String) _state(_Item i) => warrantyState(i.o, svcs['${i.o['serviceId']}']);

  /// Đơn bù đã tạo cho đơn này trước đây (trên điện thoại hoặc PC), mới nhất trước.
  Map? _made(_Item i) => (Cloud.items(
    'orders',
  ).where((o) => '${o['warrantyFor'] ?? ''}' == '${i.o['id']}').toList()..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num))).firstOrNull;

  String? _check(_Item i) {
    if (i.free) return _state(i).$1 ? null : _state(i).$2;
    final s = svcs[i.serviceId];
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
      i.serviceId = s.id;
      i.error = '';
    });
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
        }
      });
    }
    final ok = await confirm(
      context,
      'Bảo hành ${todo.length} đơn?',
      [
        for (final i in todo)
          '• ${custLabel(i.o)}: ${i.free ? 'yêu cầu Baostar bù miễn phí đơn #${i.o['providerOrderId']}' : 'tạo đơn bù ${count(i.q)}, máy chủ #${i.serviceId}, gốc ~${money(_cost(i))}\n${i.target}'}'
              '${i.risky ? '\n⚠️ Lần trước mất kết nối, có thể đã gửi rồi: xem Lịch sử trên Baostar trước khi gửi lại.' : ''}',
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
        displayName: '🛡 Bù bảo hành · ${custLabel(i.o)}',
      ),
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
        'customerKey': crmKey(c.page.id, c.customerName),
        'psid': c.customerId,
        'pageKey': c.page.id,
        'pageName': c.page.name,
        'pageAvatar': c.page.picture,
        'customer': {'name': c.customerName},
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
    await Cloud.saveList('orders', upsert: [{...o, 'buUnsure': at, 'buSeenAt': ?seen}]);
    i.o['buUnsure'] = at;
    if (seen != null) i.o['buSeenAt'] = seen;
  }

  /// Báo khách đã nhận bảo hành: chữ sửa được, chỉ gửi khi bấm Gửi.
  Future<void> _tell(List<_Item> sent) async {
    final text = TextEditingController(
      text: [
        'Dạ shop đã nhận bảo hành ${sent.length} đơn cho mình ạ:',
        for (final i in sent) '• ${custLabel(i.o)}${i.free ? '' : ': bù ${count(i.q)}'}\n${i.free ? i.o['link'] : i.target}',
        'Hệ thống đang bù, xong em báo mình ngay ạ 🙏',
      ].join('\n'),
    );
    final ok = await bsDialog<bool>(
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
            const Text('Gửi kèm ảnh thông báo bảo hành.', style: TextStyle(fontSize: 13, color: Bs.text2)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Không nhắn')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Gửi khách')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final m = ScaffoldMessenger.of(context);
    try {
      await sendTextTo(widget.c, text.text);
      unawaited(
        sendOrderTicket(widget.c.page, widget.c.customerId, TicketKind.warranty, [
          for (final i in sent)
            {
              ...i.o,
              'customer': {'name': widget.c.customerName},
              'link': i.free ? i.o['link'] : i.target,
              'bu': i.free ? 0 : i.q,
            },
        ]),
      );
      m.showSnackBar(const SnackBar(content: Text('Đã nhắn khách.')));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Đã bảo hành, nhưng nhắn khách lỗi: ${friendlyError(e)}')));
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
              title: Text('${custLabel(o)} · ${count(orderQty(o))}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                '#${o['providerOrderId'] ?? ''} · ${shortDate(o['at'])} · ${statusVi('${o['svcStatus'] ?? o['status'] ?? ''}')}\n${o['link']}',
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
                    Wrap(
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
                    Text(i.free ? '$why. Baostar bù đúng đơn cũ nên không cần sửa gì.' : why, style: small),
                    if (!i.free) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s == null ? 'Máy chủ #${i.serviceId}: ${loading ? 'đang tải…' : 'không còn trên Baostar'}' : 'Máy chủ #${s.id} · ${s.name}',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(onPressed: locked ? null : () => _pick(i), child: const Text('Đổi')),
                        ],
                      ),
                      TextField(
                        controller: i.link,
                        enabled: !locked,
                        keyboardType: TextInputType.url,
                        onChanged: (_) => setState(() => i.error = ''),
                        decoration: const InputDecoration(labelText: 'Link'),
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
          title: Text('Bảo hành · ${widget.c.customerName}'),
          bottom: loadingBar(loading || busy),
          actions: [IconButton(tooltip: 'Đóng', onPressed: busy ? null : () => Navigator.pop(context), icon: const Icon(Icons.close))],
        ),
        body: items.isEmpty
            ? Center(child: Text(loading ? 'Đang tải đơn…' : 'Khách này chưa có đơn dịch vụ nào trong 90 ngày.'))
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (msg.isNotEmpty) Text(msg, style: const TextStyle(color: Bs.red)),
                  const Text('Chọn đơn cũ cần bảo hành. Khách không trả thêm tiền, tiền gốc của đơn bù tính vào chi phí.', style: TextStyle(color: Bs.text2)),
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
                    label: Text(todo.isEmpty ? 'Chọn đơn để bảo hành' : 'Bảo hành ${todo.length} đơn${cost > 0 ? ' · gốc ~${money(cost)}' : ''}'),
                  ),
                ),
              ),
      ),
    );
  }
}
