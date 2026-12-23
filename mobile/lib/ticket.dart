// Ảnh "vé tàu" gửi khách (báo giá, đã nhận tiền, tiến độ, hoàn thành, nhận bảo hành), cùng mẫu với bản PC: ticket() trong js/services.js.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';

enum TicketKind { quote, paid, progress, done, warranty }

const _blue = Color(0xFF1240AB), _yellow = Color(0xFFFFD23F), _ink = Color(0xFF0E1B3D), _gray = Color(0xFF4C5A7D);
const _bg = Color(0xFFDCE7FF), _dim = Color(0xFFC9D6F5), _line = Color(0xFFE3EAFB), _white = Color(0xFFFFFFFF);
const _w = 720.0, _m = 32.0, _l = _m + 40, _r = _w - _l;

/// Bút vẽ. canvas null = lượt đo chiều cao. Toạ độ y của chữ là đường chân chữ, như canvas của web.
class _Pen {
  final Canvas? canvas;
  _Pen(this.canvas);

  TextPainter _tp(String t, Color c, int w, double size, {double maxW = double.infinity, int? lines = 1}) => TextPainter(
    text: TextSpan(
      text: t,
      style: TextStyle(fontFamily: 'Be Vietnam Pro', fontWeight: FontWeight.values[w ~/ 100 - 1], fontSize: size, color: c),
    ),
    textDirection: TextDirection.ltr,
    maxLines: lines,
    ellipsis: lines == null ? null : '…',
  )..layout(maxWidth: max(0, maxW));

  /// Một dòng, dài quá [maxW] thì cắt "…". Trả bề rộng chữ.
  double text(String t, double x, double y, Color c, int w, double size, {double maxW = double.infinity, double align = 0}) {
    final p = _tp(t, c, w, size, maxW: maxW);
    if (canvas != null) p.paint(canvas!, Offset(x - p.width * align, y - p.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    return p.width;
  }

  /// Số tiền, số tài khoản, mã chuyển khoản: không được cắt, dài quá thì thu nhỏ chữ.
  double whole(String t, double x, double y, Color c, int w, double size, double maxW) {
    final full = _tp(t, c, w, size).width;
    return text(t, x, y, c, w, full > maxW ? size * maxW / full * .99 : size);
  }

  /// Nhiều dòng tự xuống hàng; [y] là chân dòng đầu. Trả chân dòng cuối.
  double wrap(String t, double x, double y, Color c, int w, double size, double maxW, double gap) {
    final p = _tp(t, c, w, size, maxW: maxW, lines: null);
    var n = 0;
    for (final m in p.computeLineMetrics()) {
      final a = p.getPositionForOffset(Offset(0, m.baseline - 1)), b = p.getLineBoundary(a);
      text(t.substring(b.start, b.end).trim(), x, y + n++ * gap, c, w, size);
    }
    return y + max(0, n - 1) * gap;
  }

  void box(double x, double y, double w, double h, double r, Color c, {Color? stroke}) {
    final rr = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));
    canvas?.drawRRect(rr, Paint()..color = c);
    if (stroke != null) canvas?.drawRRect(rr, _stroke(stroke, 4));
  }

  void dot(double x, double y, double r, Color c, {Color? stroke}) {
    canvas?.drawCircle(Offset(x, y), r, Paint()..color = c);
    if (stroke != null) canvas?.drawCircle(Offset(x, y), r, _stroke(stroke, 7));
  }

  /// Nhãn bo tròn, mép phải ở [_r]. Trả bề rộng.
  double pill(String t, double y, Color c, Color bg, double size) {
    final w = _tp(t, c, 800, size).width + 32;
    box(_r - w, y - size - 5, w, size + 18, 20, bg);
    text(t, _r - w / 2, y, c, 800, size, align: .5);
    return w;
  }

  void row(String k, String v, double y) {
    final w = text(k, _l, y, _gray, 600, 24);
    text(v, _r, y, _ink, 800, 24, maxW: _r - _l - w - 20, align: 1);
  }

  void image(ui.Image img, Rect to) =>
      canvas?.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), to, Paint()..filterQuality = FilterQuality.medium);
}

Paint _stroke(Color c, double w) => Paint()
  ..color = c
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..style = PaintingStyle.stroke;

typedef _Part = double Function(_Pen p, double y);

double _draw(_Pen p, ui.Image? logo, String shop, String tag, String code, String label, String big, String hello, _Part main, _Part stub) {
  p.canvas?.drawRRect(
    RRect.fromRectAndCorners(const Rect.fromLTWH(_m, _m, _w - _m * 2, 254), topLeft: const Radius.circular(28), topRight: const Radius.circular(28)),
    Paint()..color = _blue,
  );
  if (logo != null && p.canvas != null) {
    const r = Rect.fromLTWH(_l, _m + 24, 52, 52);
    p.canvas!.save();
    p.canvas!.clipPath(Path()..addOval(r));
    p.image(logo, r);
    p.canvas!.restore();
  }
  final sx = logo == null ? _l : _l + 66, tw = p.pill(tag, _m + 59, _blue, _white, 24);
  p.text(shop, sx, _m + 60, _white, 800, 28, maxW: _r - sx - tw - 20);
  final lw = p.text(label, _l, _m + 122, _white, 600, 24);
  p.text(code, _r, _m + 122, _white, 600, 24, maxW: _r - _l - lw - 20, align: 1);
  p.whole(big, _l, _m + 212, _yellow, 800, 84, _r - _l);
  var y = p.wrap(hello, _l, _m + 254 + 56, _ink, 700, 26, _r - _l, 36);
  y = main(p, y + 14) + 38;
  // Đường xé vé
  for (var x = _m + 44; x < _w - _m - 44; x += 20) {
    p.box(x, y - 2, 12, 4, 0, const Color(0xFFB9C8EE));
  }
  p.dot(_m, y, 24, _bg);
  p.dot(_w - _m, y, 24, _bg);
  return stub(p, y + 36) + 34;
}

String _two(int v) => v.toString().padLeft(2, '0');
String _time(dynamic ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms is num && ms > 0 ? ms.toInt() : now());
  return '${_two(d.hour)}:${_two(d.minute)} ${_two(d.day)}/${_two(d.month)}/${d.year}';
}

String _link(Map o) {
  final u = Uri.tryParse('${o['link'] ?? ''}');
  if (u == null || u.host.isEmpty) return '${o['link'] ?? ''}';
  final keep = [
    for (final e in u.queryParameters.entries)
      if (const {'id', 'story_fbid', 'fbid', 'v'}.contains(e.key)) '${e.key}=${e.value}',
  ].join('&');
  return '${u.host.replaceFirst(RegExp(r'^(www|m|web)\.'), '')}${u.path.replaceFirst(RegExp(r'/+$'), '')}${keep.isEmpty ? '' : '?$keep'}';
}

Future<ui.Image?> _fetch(String url) async {
  if (!url.startsWith('http')) return null;
  try {
    final r = await client.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
    return r.statusCode == 200 ? (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image : null;
  } catch (_) {
    return null;
  }
}

/// Ảnh PNG của báo giá [items] = [báo giá], hoặc của các đơn cùng một khách (tiến độ / hoàn thành).
/// Bảo hành: [items] = các đơn cũ được bảo hành, 'bu' = số lượng bù (không có = Baostar bù số tụt).
/// null khi báo giá cần mã QR mà không tải được: nơi gọi gửi thẳng ảnh QR cho Facebook tự tải.
Future<Uint8List?> ticketPng(TicketKind kind, List<Map> items, {FbPage? page, List<String> ids = const []}) async {
  final o = items.first, inv = invoice, quote = kind == TicketKind.quote, qrLink = quote ? qrUrl(inv, o) : '';
  final (logo, qr) = await (_fetch(page?.picture ?? ''), _fetch(qrLink)).wait;
  if (qrLink.isNotEmpty && qr == null) return null;
  final name = '${o['customer']?['name'] ?? ''}'.trim(), who = name.isEmpty ? 'bạn' : name;
  final shop = [page?.name, o['pageName'], inv['shop']].map((s) => '${s ?? ''}').firstWhere((s) => s.isNotEmpty, orElse: () => 'Cửa hàng');
  num n(String k) => (o[k] ?? 0) as num;
  final String tag, code, label, big, hello;
  final _Part main, stub;
  double bye(_Pen p, double y, String t) => p.wrap(t, _l, y + 32, _blue, 700, 22, _r - _l, 30);

  if (quote || kind == TicketKind.paid) {
    final ls = linesOf(o), renew = o['renewOf'] != null, due = quote && n('paidAmount') > 0;
    tag = quote ? (renew ? 'Gia hạn' : 'Báo giá') : 'Đã nhận tiền';
    code = ids.isEmpty ? '#${o['payCode'] ?? ''}' : ids.map((i) => '#$i').join(', ');
    label = due
        ? 'Còn phải trả'
        : quote
        ? 'Tổng cần thanh toán'
        : 'Đã thanh toán';
    big = money(
      quote
          ? quoteDue(o)
          : n('paidAmount') > 0
          ? n('paidAmount')
          : n('sell'),
    );
    hello = !quote
        ? 'Shop nhận được tiền rồi nha $who, đơn đang chạy!'
        : renew
        ? 'Chào $who, gói của bạn sắp hết hạn, shop gửi giá gia hạn nè!'
        : 'Chào $who, shop gửi bạn báo giá nè!';
    main = (p, y) {
      for (final l in ls.take(12)) {
        final sell = (l['sell'] ?? 0) as num, vip = o['termMonths'] != null || o['vipEnd'] != null;
        final pw = p.text(sell > 0 ? money(sell) : '—', _r, y + 46, _ink, 800, 28, align: 1);
        y = p.wrap(custLabel(l), _l, y + 46, _ink, 800, 28, _r - _l - pw - 20, 34) + 34;
        final qw = p.text(vip ? 'gói tháng' : 'SL ${count((l['qty'] ?? 0) as num)}', _r, y, _gray, 600, 22, align: 1);
        p.text(_link(l), _l, y, _blue, 600, 22, maxW: _r - _l - qw - 20);
        p.box(_l, y += 18, _r - _l, 2, 0, _line);
      }
      if (ls.length > 12) p.text('… và ${ls.length - 12} dịch vụ khác (xem trong tin nhắn nha)', _l, y += 38, _gray, 600, 22);
      if (due) {
        p.row('Tổng đơn', money(n('sell')), y += 42);
        p.row('Đã nhận', '− ${money(n('paidAmount'))}', y += 38);
      }
      return y;
    };
    stub = (p, y) {
      if (qr != null) {
        const rx = _l + 282;
        final rows = [
          ('Ngân hàng', banks['${inv['bin']}'] ?? '${inv['bin']}'),
          ('Số tài khoản', '${inv['acc']}'),
          if ('${inv['holder'] ?? ''}'.isNotEmpty) ('Chủ tài khoản', '${inv['holder']}'),
          ('Nội dung chuyển khoản', '${o['payCode']}'),
        ];
        const bh = 256.0;
        p.box(_l + 2, y + 4, 248, 248, 20, _white, stroke: _blue);
        p.image(qr, Rect.fromLTWH(_l + 16, y + 18, 220, 220));
        for (final (i, (k, v)) in rows.indexed) {
          final ry = y + i * 64 + (bh - rows.length * 64) / 2, last = i == rows.length - 1;
          p.text(k, rx, ry + 20, _gray, 600, 20);
          if (last) p.box(rx, ry + 26, min(_r - rx, p._tp(v, _ink, 800, 26).width + 24), 36, 8, _yellow);
          p.whole(v, last ? rx + 12 : rx, ry + 52, _ink, 800, 26, _r - rx - (last ? 24 : 0));
        }
        y += bh + 10;
      }
      if (!quote) {
        p.text('Trạng thái', _l, y += 28, _gray, 600, 24);
        p.pill('Đang chạy', y, _ink, _yellow, 22);
        y += 18;
      }
      for (final (k, v) in [
        quote ? ('Hạn thanh toán', _time(o['expiresAt'])) : ('Lên đơn lúc', _time(now())),
        if (quote && o['renewEnd'] != null) ('Gói hiện tại hết hạn', _time(o['renewEnd'])),
        if (quote && o['termMonths'] != null) ('Thời hạn', '${o['termMonths']} tháng'),
      ]) {
        p.row(k, v, y += 28);
        y += 12;
      }
      final note = '${inv['note'] ?? ''}'.trim();
      if (note.isNotEmpty) {
        final end = _Pen(null).wrap('Lưu ý: $note', _l + 18, y + 43, _ink, 600, 20, _r - _l - 36, 28);
        p.box(_l, y + 10, _r - _l, end - y + 8, 14, const Color(0xFFFFF3C4));
        p.wrap('Lưu ý: $note', _l + 18, y + 43, _ink, 600, 20, _r - _l - 36, 28);
        y = end + 22;
      }
      return bye(p, y, quote ? 'Chuyển khoản xong nhắn shop một tiếng nha' : 'Cảm ơn $who đã ủng hộ shop');
    };
  } else if (kind == TicketKind.warranty) {
    final bu = items.length == 1 ? (o['bu'] ?? 0) as num : 0;
    tag = 'Bảo hành';
    code = items.map((it) => '#${it['providerOrderId']}').join(', ');
    label = bu > 0 ? 'Shop bù thêm' : 'Đã nhận bảo hành';
    big = bu > 0 ? '+${count(bu)}' : '${items.length} đơn';
    hello = 'Shop đã nhận bảo hành đơn cho $who rồi nha!';
    main = (p, y) {
      for (final it in items.take(12)) {
        final b = (it['bu'] ?? 0) as num, w = p.text(b > 0 ? '+${count(b)}' : 'Bù số tụt', _r, y + 46, _ink, 800, 26, align: 1);
        y = p.wrap(custLabel(it), _l, y + 46, _ink, 800, 28, _r - _l - w - 20, 34) + 34;
        p.text(_link(it), _l, y, _blue, 600, 22, maxW: _r - _l);
        p.box(_l, y += 18, _r - _l, 2, 0, _line);
      }
      if (items.length > 12) p.text('… và ${items.length - 12} đơn khác (xem trong tin nhắn nha)', _l, y += 38, _gray, 600, 22);
      return y;
    };
    stub = (p, y) {
      p.text('Trạng thái', _l, y += 28, _gray, 600, 24);
      p.pill('Đang bù', y, _ink, _yellow, 22);
      p.row('Nhận lúc', _time(now()), y += 46);
      return bye(p, y + 12, 'Bù xong shop báo bạn liền, cảm ơn $who nha');
    };
  } else {
    final done = kind == TicketKind.done, one = items.length == 1;
    // Làm tròn xuống: chưa xong hết thì không hiện 100%.
    final rows = [
      for (final it in items)
        () {
          final total = orderQty(it), d = done ? total : orderProgress(it)?.$1 ?? 0;
          return (
            o: it,
            d: d,
            total: total,
            pct: done
                ? 100
                : total > 0
                ? d * 100 ~/ total
                : 0,
          );
        }(),
    ];
    tag = done ? 'Hoàn thành' : 'Tiến độ đơn';
    code = [
      for (final it in items)
        if ('${it['providerOrderId'] ?? ''}'.isNotEmpty) '#${it['providerOrderId']}',
    ].join(', ');
    label = done
        ? 'Đã chạy đủ'
        : one && o['status'] != 'shipping'
        ? 'Chờ chạy'
        : 'Đã chạy được';
    big = '${rows.fold(0, (t, r) => t + r.pct) ~/ rows.length}%';
    hello = done ? 'Đơn của $who chạy xong rồi nha!' : '$who ơi, đơn đang chạy tới đây rồi nè!';
    main = (p, y) {
      for (final r in rows.take(12)) {
        final sz = one ? 32.0 : 26.0;
        y = p.wrap(custLabel(r.o), _l, y + 36, _ink, 800, sz, _r - _l, 36);
        if ('${r.o['link'] ?? ''}'.isNotEmpty) p.text(_link(r.o), _l, y += 32, _blue, 600, 22, maxW: _r - _l);
        final ty = y + 46, w = _r - _l - 28, cx = _l + 14 + w * r.pct / 100;
        p.box(_l + 14, ty - 5, w, 10, 5, _dim);
        p.box(_l + 14, ty - 5, w * r.pct / 100, 10, 5, _blue);
        p.dot(_l + 14, ty, 10.5, _white, stroke: _blue);
        p.dot(_r - 14, ty, 10.5, _white, stroke: _dim);
        p.dot(cx, ty, 22, _yellow);
        if (r.pct == 100) {
          p.canvas?.drawPath(Path()..addPolygon([Offset(cx - 9, ty + 1), Offset(cx - 3, ty + 7), Offset(cx + 9, ty - 6)], false), _stroke(_ink, 4.5));
        } else {
          p.dot(cx, ty, 7, _ink);
        }
        y = ty + 22;
        final start = num.tryParse('${r.o['startCount'] ?? ''}');
        if (!one) {
          p.text('${count(r.d)} / ${count(r.total)}', _l, y += 30, _ink, 800, 24);
          p.text('${r.pct}%', _r, y, _blue, 800, 24, align: 1);
          y += 22;
        } else if (start != null) {
          for (final (k, v, x, a) in [('Ban đầu', start, _l, 0.0), ('Hiện tại', start + r.d, _w / 2, .5), ('Mục tiêu', start + r.total, _r, 1.0)]) {
            p.text(k, x, y + 36, _gray, 600, 22, align: a);
            p.text(count(v), x, y + 74, _ink, 800, 32, align: a);
          }
          y += 84;
        }
      }
      if (rows.length > 12) p.text('… và ${rows.length - 12} đơn khác (xem trong tin nhắn nha)', _l, y += 38, _gray, 600, 22);
      return y;
    };
    stub = (p, y) {
      if (one) {
        p.row('Đã lên', '${count(rows.first.d)} / ${count(rows.first.total)}', y += 26);
        y += 18;
      }
      final at = done ? items.map((it) => (it['completedAt'] ?? 0) as num).reduce(max) : 0;
      p.row(at > 0 ? 'Xong lúc' : 'Cập nhật lúc', _time(at), y += 28);
      return bye(p, y + 16, done ? 'Cảm ơn $who, cần thêm cứ nhắn shop nha' : 'Chạy xong shop báo bạn liền');
    };
  }

  double draw(_Pen p) => _draw(p, logo, shop, tag, code, label, big, hello, main, stub);
  final h = draw(_Pen(null)).ceilToDouble();
  final rec = ui.PictureRecorder(), c = Canvas(rec)..scale(2);
  c.drawRect(Rect.fromLTWH(0, 0, _w, h + _m), Paint()..color = _bg);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(_m, _m, _w - _m * 2, h - _m), const Radius.circular(28)), Paint()..color = _white);
  draw(_Pen(c));
  final img = await rec.endRecording().toImage((_w * 2).toInt(), ((h + _m) * 2).toInt());
  return (await img.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
}

/// Gửi ảnh vé báo giá kèm QR; không vẽ / không gửi được thì gửi riêng ảnh QR như trước (khách vẫn quét được).
Future<void> sendQuoteTicket(Conversation c, Map q) async {
  try {
    final png = await ticketPng(TicketKind.quote, [q], page: c.page);
    if (png != null) return await sendImageTo(c.page, c.customerId, png, 'bao-gia.png');
  } catch (_) {}
  final qr = qrUrl(invoice, q);
  if (qr.isNotEmpty) await sendImageUrl(c, qr);
}

/// Gửi ảnh vé sau tin chữ báo đơn. Tin chữ đã đủ thông tin nên ảnh lỗi thì bỏ qua, không báo là nhắn khách lỗi.
Future<void> sendOrderTicket(FbPage? page, String psid, TicketKind kind, List<Map> items, {List<String> ids = const []}) async {
  if (page == null || psid.isEmpty) return;
  try {
    final png = await ticketPng(kind, items, page: page, ids: ids);
    if (png != null) await sendImageTo(page, psid, png, 'don-hang.png');
  } catch (_) {}
}
