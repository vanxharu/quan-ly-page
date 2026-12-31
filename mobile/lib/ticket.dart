// Ảnh "vé tàu" gửi khách (báo giá, đã nhận tiền, tiến độ, hoàn thành, nhận bảo hành), cùng mẫu với bản PC: ticket() trong js/services.js.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'baostar.dart';
import 'cloud.dart';

enum TicketKind { quote, paid, progress, done, warranty }

const _yellow = Color(0xFFFFD23F), _ink = Color(0xFF0E1B3D), _gray = Color(0xFF4C5A7D);
const _line = Color(0xFFE3EAFB), _white = Color(0xFFFFFFFF);
// Màu chữ (giống TK, TKC, TKD, TKB của js/services.js): theo loại dịch vụ, chấm màu đầu vé (x, y, bán kính, màu), các bước của đơn.
const _navy = Color(0xFF1D4ED8), _hot = Color(0xFFE11D48), _orange = Color(0xFFC2410C), _green = Color(0xFF15803D), _purple = Color(0xFF7C3AED), _pink = Color(0xFFBE185D), _teal = Color(0xFF0F766E);
const _kindColor = {'follow': _purple, 'like': _navy, 'tim': _hot, 'view': _orange, 'cmt': _teal, 'live': _pink, 'share': _green};
const _dots = [
  (584.0, 264.0, 9.0, Color(0xFFFF6B9D)), (540.0, 274.0, 6.0, _yellow), (600.0, 182.0, 7.0, Color(0xFF4ADE80)), (656.0, 236.0, 10.0, Color(0xFF60A5FA)), //
  (562.0, 224.0, 5.0, _white), (492.0, 272.0, 5.0, Color(0xFFC084FC)), (668.0, 272.0, 5.0, Color(0xFFFB923C)),
];
const _stepColors = [_navy, _orange, _purple, _green];
const _w = 720.0, _m = 32.0, _l = _m + 40, _r = _w - _l;

/// Màu vé theo nền tảng (Văn chọn 25/12/2026), giống TKP của js/services.js. bg = nền từ trên xuống, c = chữ và link, b = nền nhạt, a = số to và nút chạy.
class TicketTheme {
  final List<Color> bg, logo;
  final Color head, c, b, a, a2, bar;
  const TicketTheme(this.bg, this.head, this.c, this.b, this.bar, {this.a = _yellow, this.a2 = const Color(0xFFFF9F43), this.logo = const []});
}

const _plain = TicketTheme([Color(0xFFDCE7FF)], Color(0xFF1240AB), Color(0xFF1240AB), Color(0xFFC9D6F5), Color(0xFF1240AB));
const _mixed = TicketTheme([Color(0xFF1B2A5C)], Color(0xFF101A3D), Color(0xFF1B2A5C), Color(0xFFE3E8F7), Color(0xFF1B2A5C));
const _themes = {
  'Facebook': TicketTheme([Color(0xFF1877F2)], Color(0xFF0A3F9C), Color(0xFF0F56C4), Color(0xFFDCE9FF), Color(0xFF1877F2), logo: [Color(0xFF1877F2)]),
  'TikTok': TicketTheme(
    [Color(0xFF010101)],
    Color(0xFF22232B),
    Color(0xFFC2123D),
    Color(0xFFE9EBF0),
    Color(0xFFFE2C55), //
    a: Color(0xFF25F4EE),
    a2: Color(0xFFB8F35A),
    logo: [Color(0xFF010101)],
  ),
  'Instagram': TicketTheme(
    [Color(0xFF5A32C8), Color(0xFFA3219B), Color(0xFFD3225F), Color(0xFFE5601C)],
    Color(0xFF6A1B8E),
    Color(0xFFA3219B),
    Color(0xFFF9DFF1),
    Color(0xFFC9267E), //
    logo: [Color(0xFF8134AF), Color(0xFFDD2A7B), Color(0xFFF58529)],
  ),
  'YouTube': TicketTheme([Color(0xFFE00000)], Color(0xFF8E0000), Color(0xFFB80000), Color(0xFFFFDEDC), Color(0xFFE00000), logo: [Color(0xFFFF0000)]),
};

/// Hình vẽ khung 24×24 (chỉ lệnh M L C Z toạ độ tuyệt đối), giống TKI của js/services.js.
const _icons = {
  'facebook': 'M15.12 5.32L17 5.32L17 2.14C16.09 2.05 15.18 2 14.26 2C11.54 2 9.68 3.66 9.68 6.7L9.68 9.32L6.61 9.32L6.61 12.88L9.68 12.88L9.68 22L13.36 22L13.36 12.88L16.42 12.88L16.88 9.32L13.36 9.32L13.36 7.05C13.36 6 13.64 5.32 15.12 5.32Z',
  'tiktok': 'M12.53 0.02C13.84 0 15.13 0.01 16.44 0C16.52 1.53 17.07 3.09 18.19 4.17C19.31 5.28 20.89 5.79 22.43 5.96L22.43 9.99C20.99 9.94 19.54 9.64 18.23 9.02C17.66 8.76 17.13 8.43 16.61 8.09C16.6 11.01 16.62 13.93 16.59 16.84C16.51 18.24 16.05 19.63 15.24 20.78C13.93 22.7 11.66 23.95 9.33 23.99C7.9 24.07 6.47 23.68 5.25 22.96C3.23 21.77 1.81 19.59 1.6 17.25C1.58 16.75 1.57 16.25 1.59 15.76C1.77 13.86 2.71 12.04 4.17 10.8C5.83 9.36 8.15 8.67 10.32 9.08C10.34 10.56 10.28 12.04 10.28 13.52C9.29 13.2 8.13 13.29 7.26 13.89C6.63 14.3 6.15 14.93 5.9 15.64C5.69 16.15 5.75 16.71 5.76 17.25C6 18.89 7.58 20.27 9.26 20.12C10.38 20.11 11.45 19.46 12.03 18.51C12.22 18.18 12.43 17.84 12.44 17.45C12.54 15.66 12.5 13.88 12.51 12.09C12.52 8.06 12.5 4.04 12.53 0.02Z',
  'youtube': 'M23.5 6.19C23.22 5.15 22.41 4.33 21.38 4.05C19.5 3.54 12 3.54 12 3.54C12 3.54 4.5 3.54 2.62 4.05C1.59 4.33 0.78 5.15 0.5 6.19C0 8.07 0 12 0 12C0 12 0 15.93 0.5 17.81C0.78 18.85 1.59 19.67 2.62 19.95C4.49 20.45 12 20.45 12 20.45C12 20.45 19.5 20.45 21.38 19.95C22.41 19.67 23.22 18.85 23.5 17.81C24 15.93 24 12 24 12C24 12 24 8.07 23.5 6.19ZM9.54 15.57L9.54 8.43L15.82 12L9.54 15.57Z',
  'instagram': 'M7.5 1L16.5 1C20.09 1 23 3.91 23 7.5L23 16.5C23 20.09 20.09 23 16.5 23L7.5 23C3.91 23 1 20.09 1 16.5L1 7.5C1 3.91 3.91 1 7.5 1ZM7.6 3.2L16.4 3.2C18.83 3.2 20.8 5.17 20.8 7.6L20.8 16.4C20.8 18.83 18.83 20.8 16.4 20.8L7.6 20.8C5.17 20.8 3.2 18.83 3.2 16.4L3.2 7.6C3.2 5.17 5.17 3.2 7.6 3.2ZM6.4 12C6.4 8.91 8.91 6.4 12 6.4C15.09 6.4 17.6 8.91 17.6 12C17.6 15.09 15.09 17.6 12 17.6C8.91 17.6 6.4 15.09 6.4 12ZM8.5 12C8.5 10.07 10.07 8.5 12 8.5C13.93 8.5 15.5 10.07 15.5 12C15.5 13.93 13.93 15.5 12 15.5C10.07 15.5 8.5 13.93 8.5 12ZM16.45 6.2C16.45 5.45 17.05 4.85 17.8 4.85C18.55 4.85 19.15 5.45 19.15 6.2C19.15 6.95 18.55 7.55 17.8 7.55C17.05 7.55 16.45 6.95 16.45 6.2Z',
  'threads': 'M18.26 11.1C18.23 7.61 16.34 5.51 13.15 5.51C11.02 5.51 9.23 6.47 8.29 8.01L10.35 9.45C10.89 8.61 11.62 7.91 12.98 7.91C14.51 7.91 15.3 8.76 15.52 10.34C14.78 10.22 14.04 10.16 13.29 10.16C9.16 10.16 7.22 12.03 7.22 14.5C7.22 16.97 9.16 18.49 12.02 18.49C15.16 18.49 17.04 16.37 17.8 13.75C18.6 14.12 19.15 14.96 19.15 16.22C19.15 19.61 15.25 21.46 11.93 21.46C7.05 21.46 3.86 18.25 3.86 13.03C3.86 6.64 8.08 2.54 13.76 2.54C17.56 2.54 19.45 4.22 20.73 6.46L22.83 4.98C21.44 2.08 18.33 0 13.66 0C6.23 0 1.17 5.28 1.17 12.93C1.17 19.93 6.12 24 12.02 24C16.9 24 21.83 21.15 21.83 16.28C21.83 13.74 20.37 12.05 18.26 11.1M11.93 15.95C10.86 15.95 9.91 15.44 9.91 14.5C9.91 13.02 11.73 12.56 13.51 12.56C14.19 12.56 14.85 12.61 15.44 12.74C15.02 14.66 13.77 15.95 11.93 15.95Z',
  'follow': 'M6.4 7.1C6.4 4.01 8.91 1.5 12 1.5C15.09 1.5 17.6 4.01 17.6 7.1C17.6 10.19 15.09 12.7 12 12.7C8.91 12.7 6.4 10.19 6.4 7.1ZM1.8 22.5C1.8 17.5 6.2 14.5 12 14.5C17.8 14.5 22.2 17.5 22.2 22.5L1.8 22.5Z',
  'like': 'M2 10L6.6 10L6.6 21.5L2 21.5L2 10ZM8 10.4L12 1.8C14 1.8 15.3 3.1 15.3 5.1L15.3 8.8L20 8.8C21.4 8.8 22.4 10 22.2 11.4L20.9 19.3C20.7 20.6 19.7 21.5 18.4 21.5L8 21.5L8 10.4Z',
  'tim': 'M12 21.6C5 16 1.6 12.4 1.6 8.2C1.6 5 4 2.6 7 2.6C9.1 2.6 10.9 3.7 12 5.5C13.1 3.7 14.9 2.6 17 2.6C20 2.6 22.4 5 22.4 8.2C22.4 12.4 19 16 12 21.6Z',
  'view': 'M5 3.5L19 3.5C21.21 3.5 23 5.29 23 7.5L23 16.5C23 18.71 21.21 20.5 19 20.5L5 20.5C2.79 20.5 1 18.71 1 16.5L1 7.5C1 5.29 2.79 3.5 5 3.5ZM9.5 8L9.5 16L16.5 12L9.5 8Z',
  'cmt': 'M4.5 2.5L19.5 2.5C21.43 2.5 23 4.07 23 6L23 15C23 16.93 21.43 18.5 19.5 18.5L12 18.5L6 23L6 18.5L4.5 18.5C2.57 18.5 1 16.93 1 15L1 6C1 4.07 2.57 2.5 4.5 2.5Z',
  'live':
      'M12 4C6.2 4 2.5 8.4 0.8 12C2.5 15.6 6.2 20 12 20C17.8 20 21.5 15.6 23.2 12C21.5 8.4 17.8 4 12 4ZM8 12C8 9.79 9.79 8 12 8C14.21 8 16 9.79 16 12C16 14.21 14.21 16 12 16C9.79 16 8 14.21 8 12Z',
  'share': 'M13.5 3L23 11.5L13.5 20L13.5 14.8C7.5 14.8 3.8 16.8 1 21C1.6 13.5 6 8.6 13.5 8.2L13.5 3Z',
};

Path _shape(String k) {
  final path = Path()..fillType = PathFillType.evenOdd;
  for (final m in RegExp(r'([MLCZ])([^MLCZ]*)').allMatches(_icons[k]!)) {
    final n = [
      for (final v in m[2]!.split(' '))
        if (v.isNotEmpty) double.parse(v),
    ];
    switch (m[1]) {
      case 'M':
        path.moveTo(n[0], n[1]);
      case 'L':
        path.lineTo(n[0], n[1]);
      case 'C':
        path.cubicTo(n[0], n[1], n[2], n[3], n[4], n[5]);
      default:
        path.close();
    }
  }
  return path;
}

/// Logo Facebook / Threads / Instagram vẽ sẵn trong app (không cần mạng): ô màu bo góc, hình trắng.
class NetLogo extends StatelessWidget {
  const NetLogo(this.net, {super.key, this.size = 20});
  final String net; // khoá của socialNets: facebook, threads, instagram
  final double size;
  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _NetLogoPainter(net));
}

class _NetLogoPainter extends CustomPainter {
  const _NetLogoPainter(this.net);
  final String net;
  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size, g = size.width * .64;
    final paint = Paint()..color = net == 'facebook' ? const Color(0xFF1877F2) : const Color(0xFF000000);
    if (net == 'instagram') {
      paint.shader = LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: _themes['Instagram']!.logo).createShader(r);
    }
    canvas
      ..drawRRect(RRect.fromRectAndRadius(r, Radius.circular(size.width * .26)), paint)
      ..translate((size.width - g) / 2, (size.width - g) / 2)
      ..scale(g / 24)
      ..drawPath(_shape(net), Paint()..color = const Color(0xFFFFFFFF));
  }

  @override
  bool shouldRepaint(_NetLogoPainter old) => old.net != net;
}

/// Nền tảng có mẫu vé riêng của một dòng dịch vụ: xem link trước, link không rõ (chỉ có UID) thì xem tên.
String? _plat(Map o) => ['${o['link'] ?? ''}', '${o['displayName'] ?? ''}', '${o['serviceName'] ?? ''}'].map((s) => platformOf(s)?.$1).where(_themes.containsKey).firstOrNull;

final _kinds = {
  'follow': r'follow|theo dõi|thành viên|member|\bsub', 'cmt': 'bình luận|comment|cmt', 'share': 'share|chia sẻ', 'tim': r'\btim\b|cảm xúc', //
  'like': 'like|thích', 'live': 'mắt|live', 'view': 'view|lượt xem',
};
String? _kind(Map o) => _kinds.entries.where((e) => RegExp(e.value, caseSensitive: false).hasMatch(custLabel(o))).firstOrNull?.key;

/// Một nền tảng → màu nền tảng đó; nhiều nền tảng → nền xanh đậm, hiện đủ logo; nền tảng chưa có mẫu → vé xanh dương.
/// Trả (màu, các logo, hình chìm ở đầu vé khi mọi dòng cùng một dịch vụ).
@visibleForTesting
(TicketTheme, List<String>, String?) ticketLook(List<Map> lines) {
  final ps = lines.map(_plat).toSet(), ks = lines.map(_kind).toSet();
  return (ps.length > 1 ? _mixed : _themes[ps.first] ?? _plain, [...ps.nonNulls], ks.length == 1 ? ks.first : null);
}

/// Bút vẽ. canvas null = lượt đo chiều cao. Toạ độ y của chữ là đường chân chữ, như canvas của web.
class _Pen {
  final Canvas? canvas;
  final TicketTheme th;
  final List<String> logos;
  _Pen(this.canvas, this.th, this.logos);

  TextPainter _tp(String t, Color c, int w, double size, {double maxW = double.infinity, int? lines = 1, Paint? fill}) => TextPainter(
    text: TextSpan(
      text: t,
      style: TextStyle(fontFamily: 'Be Vietnam Pro', fontWeight: FontWeight.values[w ~/ 100 - 1], fontSize: size, color: fill == null ? c : null, foreground: fill),
    ),
    textDirection: TextDirection.ltr,
    maxLines: lines,
    ellipsis: lines == null ? null : '…',
  )..layout(maxWidth: max(0, maxW));

  /// Một dòng, dài quá [maxW] thì cắt "…". Trả bề rộng chữ.
  double text(String t, double x, double y, Color c, int w, double size, {double maxW = double.infinity, double align = 0, Paint? fill}) {
    final p = _tp(t, c, w, size, maxW: maxW, fill: fill);
    if (canvas != null) p.paint(canvas!, Offset(x - p.width * align, y - p.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    return p.width;
  }

  /// Số tiền, số tài khoản, mã chuyển khoản: không được cắt, dài quá thì thu nhỏ chữ.
  double whole(String t, double x, double y, Color c, int w, double size, double maxW, {double align = 0, Paint? fill}) {
    final full = _tp(t, c, w, size).width;
    return text(t, x, y, c, w, full > maxW ? size * maxW / full * .99 : size, align: align, fill: fill);
  }

  /// Đoạn chữ nhiều màu, tự xuống dòng. Trả chân dòng cuối.
  double rich(List<(String, Color)> segs, double x, double y, int w, double size, double maxW, double gap) {
    double wide(String t) => _tp(t, _ink, w, size).width;
    final sp = wide('a a') - wide('aa');
    var cx = x;
    for (final (t, c) in segs) {
      var run = '', rx = cx;
      void put() {
        if (run.isNotEmpty) text(run.trimRight(), rx, y, c, w, size);
        run = '';
      }

      for (final m in RegExp(r'\s+|\S+').allMatches(t)) {
        final k = m[0]!;
        if (k.trim().isEmpty) {
          if (cx == x) continue;
          cx += sp;
          run.isEmpty ? rx = cx : run += ' ';
          continue;
        }
        final kw = wide(k);
        if (cx > x && cx + kw > x + maxW) {
          put();
          cx = rx = x;
          y += gap;
        }
        run += k;
        cx += kw;
      }
      put();
    }
    return y;
  }

  /// Tiêu đề mục có vạch màu.
  double sect(String t, double y, Color c) {
    box(_l, y + 14, 8, 26, 4, c);
    text(t, _l + 20, y + 35, c, 800, 22);
    return y + 44;
  }

  /// Nhãn số lượng nền nhạt, mép phải ở [_r].
  double chip(String t, double y, Color c) => pill(t, y, c, c.withValues(alpha: .1), 20);

  /// Tên dịch vụ + tiền, link, số lượng. Link dài không đứng chung dòng với số lượng được thì số lượng xuống dòng, không cắt link.
  double service(Map o, String right, Color rc, String qty, double y) {
    final c = _kindColor[_kind(o)] ?? _ink, pw = text(right, _r, y + 46, rc, 800, 28, align: 1), x = badge(o, y + 16);
    y = wrap(custLabel(o), x, y + 46, c, 800, 28, _r - x - pw - 20, 34) + 36;
    final lw = text(_link(o), x, y, th.c, 600, 22, maxW: _r - x);
    if (qty.isNotEmpty) {
      if (lw > _r - x - _tp(qty, c, 800, 20).width - 52) y += 38;
      chip(qty, y, c == _ink ? _navy : c);
    }
    box(_l, y += 22, _r - _l, 2, 0, _line);
    return y;
  }

  /// Ba ô số: ban đầu, hiện tại, mục tiêu.
  double cells(List<(String, String, Color)> list, double y) {
    final w = (_r - _l - 12 * (list.length - 1)) / list.length;
    for (final (i, (k, v, c)) in list.indexed) {
      final x = _l + i * (w + 12);
      box(x, y, w, 88, 16, c.withValues(alpha: .08));
      text(k, x + w / 2, y + 32, c, 700, 20, align: .5);
      whole(v, x + w / 2, y + 70, c, 800, 32, w - 16, align: .5);
    }
    return y + 88;
  }

  /// Các bước của đơn: đã qua có dấu tick, đang ở có vòng sáng, chưa tới màu xám.
  double steps(List<String> names, int at, double y) {
    box(_l, y, _r - _l, 104, 18, const Color(0xFFF6F8FE));
    final n = names.length, d = (_r - _l - 132) / (n - 1), cols = n == 4 ? _stepColors : [_stepColors[0], _stepColors[2], _stepColors[3]];
    for (final (i, t) in names.indexed) {
      final cx = _l + 66 + i * d, on = i <= at, c = on ? cols[i] : _gray;
      if (i > 0) box(cx - d + 26, y + 36, d - 52, 5, 2.5, on ? c : const Color(0xFFD5DCEC));
      if (i == at) dot(cx, y + 38, 27, c.withValues(alpha: .2));
      dot(cx, y + 38, 20, on ? c : const Color(0xFFE3E8F4));
      if (i < at) {
        canvas?.drawPath(Path()..addPolygon([Offset(cx - 9, y + 39), Offset(cx - 3, y + 45), Offset(cx + 9, y + 32)], false), _stroke(_white, 5));
      } else {
        text('${i + 1}', cx, y + 46, on ? _white : _gray, 800, 22, align: .5);
      }
      text(t, cx, y + 88, c, i == at ? 800 : 600, 18, align: .5);
    }
    return y + 104;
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

  void dot(double x, double y, double r, Color c) => canvas?.drawCircle(Offset(x, y), r, Paint()..color = c);

  /// Nhãn bo tròn, mép phải ở [_r]. Trả bề rộng.
  double pill(String t, double y, Color c, Color bg, double size) {
    final w = _tp(t, c, 800, size).width + 32;
    box(_r - w, y - size - 5, w, size + 18, 20, bg);
    text(t, _r - w / 2, y, c, 800, size, align: .5);
    return w;
  }

  void icon(String? k, double x, double y, double s, Color c) {
    if (canvas == null || k == null) return;
    canvas!
      ..save()
      ..translate(x, y)
      ..scale(s / 24)
      ..drawPath(_shape(k), Paint()..color = c)
      ..restore();
  }

  void logo(String plat, double x, double y, double s) {
    final r = Rect.fromLTWH(x, y, s, s), rr = RRect.fromRectAndRadius(r, Radius.circular(s * .26)), cs = _themes[plat]!.logo;
    final g = s * .58, d = (s - g) / 2, k = plat.toLowerCase();
    canvas?.drawRRect(rr, _fill(cs, r, Alignment.topRight, Alignment.bottomLeft));
    canvas?.drawRRect(rr, _stroke(_white, 3));
    if (k == 'tiktok') {
      icon(k, x + d - g / 24, y + d - g / 30, g, const Color(0xFF25F4EE));
      icon(k, x + d + g / 24, y + d + g / 30, g, const Color(0xFFFE2C55));
    }
    icon(k, x + d, y + d, g, _white);
  }

  /// Ô logo nền tảng kèm hình dịch vụ ở đầu dòng; trả lề trái của chữ (đơn không rõ nền tảng nào thì không thụt).
  double badge(Map o, double y) {
    if (logos.isEmpty) return _l;
    final plat = _plat(o), k = _kind(o), t = _themes[plat] ?? _plain;
    if (plat == null) {
      box(_l, y, 64, 64, 17, t.b);
      icon(k, _l + 13, y + 13, 38, t.c);
    } else {
      logo(plat, _l, y, 64);
      if (k != null) box(_l + 40, y + 34, 36, 36, 18, _white);
      icon(k, _l + 45, y + 39, 26, t.c);
    }
    return _l + 94;
  }

  void row(String k, String v, double y, [Color c = _ink]) {
    final w = text(k, _l, y, _gray, 600, 24);
    text(v, _r, y, c, 800, 24, maxW: _r - _l - w - 20, align: 1);
  }

  void image(ui.Image img, Rect to) => canvas?.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), to, Paint()..filterQuality = FilterQuality.medium);
}

Paint _stroke(Color c, double w) => Paint()
  ..color = c
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..style = PaintingStyle.stroke;

Paint _fill(List<Color> cs, Rect r, Alignment from, Alignment to) =>
    cs.length == 1 ? (Paint()..color = cs.first) : (Paint()..shader = LinearGradient(begin: from, end: to, colors: cs).createShader(r));

typedef _Part = double Function(_Pen p, double y);

double _draw(_Pen p, Paint bg, String? mark, ui.Image? logo, String shop, String tag, String code, String label, String big, String hello, String who, (List<String>, int)? steps, _Part main, _Part stub) {
  final head = RRect.fromRectAndCorners(const Rect.fromLTWH(_m, _m, _w - _m * 2, 254), topLeft: const Radius.circular(28), topRight: const Radius.circular(28));
  p.canvas?.drawRRect(head, Paint()..color = p.th.head);
  if (mark != null && p.logos.isNotEmpty && p.canvas != null) {
    p.canvas!
      ..save()
      ..clipRRect(head)
      ..translate(_w - _m - 107, _m + 163)
      ..rotate(-pi / 18);
    p.icon(mark, -125, -125, 250, _white.withValues(alpha: .24));
    p.canvas!.restore();
  }
  // Ảnh đại diện Page (không tải được thì chữ cái đầu của tên), logo nền tảng nằm bên phải dòng dưới.
  p.dot(_l + 30, _m + 50, 30, p.th.b);
  if (logo == null) p.text(shop.trim().characters.first.toUpperCase(), _l + 30, _m + 61, p.th.c, 800, 32, align: .5);
  if (logo != null && p.canvas != null) {
    const r = Rect.fromLTWH(_l, _m + 20, 60, 60);
    p.canvas!.save();
    p.canvas!.clipPath(Path()..addOval(r));
    p.image(logo, r);
    p.canvas!.restore();
  }
  p.canvas?.drawCircle(const Offset(_l + 30, _m + 50), 30, _stroke(_white, 3));
  for (final (x, y, r, c) in _dots) {
    p.dot(x, y, r, c);
  }
  final lx = _r + 8 - p.logos.length * 48;
  for (final (i, plat) in p.logos.indexed) {
    p.logo(plat, lx + i * 48, _m + 93, 40);
  }
  // Tên Page dài: thu nhỏ một chút, vẫn không vừa thì viết hai dòng (không cắt mất tên).
  const sx = _l + 76;
  final room = _r - sx - p.pill(tag, _m + 59, p.th.c, _white, 24) - 20, full = p._tp(shop, _white, 800, 28).width;
  if (full * 24 / 28 <= room) {
    p.whole(shop, sx, _m + 60, _white, 800, 28, room);
  } else {
    var ns = 22.0;
    int lines() => p._tp(shop, _white, 800, ns, maxW: room, lines: null).computeLineMetrics().length;
    while (ns > 15 && lines() > 2) {
      ns--;
    }
    lines() > 2 ? p.text(shop, sx, _m + 60, _white, 800, ns, maxW: room) : p.wrap(shop, sx, _m + 46, _white, 800, ns, room, ns + 5);
  }
  final lw = p.text(label, _l, _m + 122, _white, 600, 24);
  if (code.isNotEmpty) {
    p.text('·', _l + lw + 8, _m + 122, _white, 600, 24);
    p.whole(code, _l + lw + 24, _m + 122, p.th.a, 800, 24, lx - _l - lw - 40);
  }
  p.whole(big, _l, _m + 212, p.th.a, 800, 84, _r - _l, fill: Paint()..shader = LinearGradient(colors: [p.th.a, p.th.a2]).createShader(const Rect.fromLTWH(_l, _m, 380, 254)));
  // Lời chào: tên khách màu nổi (kèm dấu câu liền sau).
  final hi = hello.indexOf(who), he = hi + who.length + (hello.startsWith(RegExp('[,!]'), hi + who.length) ? 1 : 0);
  var y = p.rich([(hello.substring(0, hi), _ink), (hello.substring(hi, he), _hot), (hello.substring(he), _ink)], _l, _m + 254 + 56, 700, 26, _r - _l, 36);
  if (steps != null) y = p.steps(steps.$1, steps.$2, y + 20);
  y = main(p, y + 14) + 38;
  // Đường xé vé
  for (var x = _m + 44; x < _w - _m - 44; x += 20) {
    p.box(x, y - 2, 12, 4, 0, p.th.c.withValues(alpha: .35));
  }
  p.canvas?.drawCircle(Offset(_m, y), 24, bg);
  p.canvas?.drawCircle(Offset(_w - _m, y), 24, bg);
  return stub(p, y + 36) + 34;
}

const _unit = {'follow': 'follower', 'like': 'lượt thích', 'tim': 'lượt thích', 'cmt': 'bình luận', 'share': 'chia sẻ', 'view': 'lượt xem', 'live': 'lượt xem'};
String _two(int v) => v.toString().padLeft(2, '0');
String _time(dynamic ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms is num && ms > 0 ? ms.toInt() : now());
  return '${_two(d.hour)}:${_two(d.minute)} ${_two(d.day)}/${_two(d.month)}/${d.year}';
}

/// Mã đơn trên đầu vé: 4 mã đầu, còn lại ghi "+n".
String _codes(Iterable ids) {
  final a = {for (final i in ids) if ('${i ?? ''}'.isNotEmpty) '#$i'}.toList();
  return a.take(4).join(', ') + (a.length > 4 ? ' +${a.length - 4}' : '');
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

/// Ảnh đại diện Page. Link lưu sẵn chỉ 64px và hay hết hạn: xin Facebook bản lớn trước.
Future<ui.Image?> _face(FbPage? p) async =>
    p == null ? null : await _fetch('$graph/${p.id}/picture?width=200&access_token=${Uri.encodeQueryComponent(p.token)}') ?? await _fetch(p.picture);

/// Ảnh PNG của báo giá [items] = [báo giá], hoặc của các đơn cùng một khách (tiến độ / hoàn thành).
/// Bảo hành: [items] = các đơn cũ được bảo hành, 'bu' = số lượng bù (không có = Baostar bù số tụt).
/// null khi báo giá cần mã QR mà không tải được: nơi gọi gửi thẳng ảnh QR cho Facebook tự tải.
Future<Uint8List?> ticketPng(TicketKind kind, List<Map> items, {FbPage? page, List<String> ids = const []}) async {
  final o = items.first, inv = invoice, quote = kind == TicketKind.quote, qrLink = quote ? qrUrl(inv, o) : '';
  final (th, logos, mark) = ticketLook(quote || kind == TicketKind.paid ? linesOf(o) : items);
  final (logo, qr) = await (_face(page), _fetch(qrLink)).wait;
  if (qrLink.isNotEmpty && qr == null) return null;
  final name = '${o['customer']?['name'] ?? ''}'.trim(), who = name.isEmpty ? 'bạn' : name;
  final shop = [page?.name, o['pageName'], inv['shop']].map((s) => '${s ?? ''}').firstWhere((s) => s.trim().isNotEmpty, orElse: () => 'Cửa hàng');
  num n(String k) => (o[k] ?? 0) as num;
  final String tag, code, label, big, hello;
  final _Part main, stub;
  (List<String>, int)? steps;
  double bye(_Pen p, double y, String t) {
    p.icon('tim', _l, y + 13, 23, _hot);
    return p.rich([(t, _pink)], _l + 34, y + 32, 700, 22, _r - _l - 34, 30);
  }

  if (quote || kind == TicketKind.paid) {
    final ls = linesOf(o), renew = o['renewOf'] != null, due = quote && n('paidAmount') > 0, vipQ = allVip(o);
    tag = quote ? (renew ? 'Gia hạn' : 'Báo giá') : 'Đã nhận tiền';
    code = ids.isEmpty ? '#${o['payCode'] ?? ''}' : _codes(ids);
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
        ? 'Shop nhận được tiền rồi nha $who, ${vipQ ? 'gói đang được kích hoạt' : 'đơn đang chạy'}!'
        : renew
        ? 'Chào $who, gói của bạn sắp hết hạn, shop gửi giá gia hạn nè!'
        : 'Chào $who, shop gửi bạn báo giá nè!';
    steps = (['Báo giá', 'Thanh toán', ...vipQ ? ['Kích hoạt', 'Bài mới tự lên'] : ['Đang chạy', 'Hoàn thành']], quote ? 1 : 2);
    main = (p, y) {
      y = p.sect(ls.length > 1 ? '${ls.length} DỊCH VỤ' : 'DỊCH VỤ', y, th.c);
      for (final l in ls.take(12)) {
        final sell = (l['sell'] ?? 0) as num, n = count((l['qty'] ?? 0) as num), unit = _unit[_kind(l)];
        y = p.service(l, sell > 0 ? money(sell) : '—', _hot, vipQ || isVipOrder(l) ? vipQty(l) : unit == null ? 'SL $n' : '$n $unit', y);
      }
      if (ls.length > 12) p.text('… và ${ls.length - 12} dịch vụ khác (xem trong tin nhắn nha)', _l, y += 38, _gray, 600, 22);
      if (due) {
        p.row('Tổng đơn', money(n('sell')), y += 42, _purple);
        p.row('Đã nhận', '− ${money(n('paidAmount'))}', y += 38, _green);
      } else if (ls.length > 1) {
        p.row('Tổng ${ls.length} dịch vụ', money(n('sell')), y += 42, _hot);
      }
      return y;
    };
    stub = (p, y) {
      if (qr != null) {
        y = p.sect('QUÉT MÃ ĐỂ CHUYỂN KHOẢN', y - 14, _green) + 12;
        const rx = _l + 270, tx = rx + 16;
        final rows = [
          ('Ngân hàng', banks['${inv['bin']}'] ?? '${inv['bin']}', _navy),
          ('Số tài khoản', '${inv['acc']}', _hot),
          if ('${inv['holder'] ?? ''}'.isNotEmpty) ('Chủ tài khoản', '${inv['holder']}', _purple),
          ('Số tiền', money(quoteDue(o)), _green),
          ('Nội dung chuyển khoản', '${o['payCode']}', _orange),
        ];
        final bh = max(300.0, rows.length * 64.0), qy = y + (bh - 300) / 2;
        p.box(_l + 2, qy + 2, 248, 248, 20, _white, stroke: th.c);
        p.image(qr, Rect.fromLTWH(_l + 16, qy + 16, 220, 220));
        p.text('Quét bằng app ngân hàng', _l + 126, qy + 284, _green, 700, 19, align: .5);
        for (final (i, (k, v, c)) in rows.indexed) {
          final ry = y + i * 64 + (bh - rows.length * 64) / 2, last = i == rows.length - 1;
          p.box(rx, ry + 4, 5, 52, 2.5, c);
          p.text(k, tx, ry + 20, _gray, 600, 20);
          if (last) p.box(tx, ry + 26, min(_r - tx, p._tp(v, _ink, 800, 26).width + 24), 36, 8, _yellow);
          p.whole(v, last ? tx + 12 : tx, ry + 52, last ? _ink : c, 800, 26, _r - tx - (last ? 24 : 0));
        }
        y += bh + 10;
      }
      if (!quote) {
        p.text('Trạng thái', _l, y += 28, _gray, 600, 24);
        p.pill(vipQ ? 'Chờ kích hoạt' : 'Đang chạy', y, _ink, _yellow, 22);
        y += 18;
      }
      for (final (k, v) in [
        quote ? ('Hạn thanh toán', _time(o['expiresAt'])) : ('Lên đơn lúc', _time(now())),
        if (quote && o['renewEnd'] != null) ('Gói hiện tại hết hạn', _time(o['renewEnd'])),
        if (vipQ && ls.length == 1 && vipLimit(ls.first).isNotEmpty) ('Gói', vipLimit(ls.first)) else if (quote && n('termMonths') > 0) ('Thời hạn', '${o['termMonths']} tháng'),
      ]) {
        p.row(k, v, y += 28, k == 'Hạn thanh toán' ? _hot : _navy);
        y += 12;
      }
      final note = '${inv['note'] ?? ''}'.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (note.isNotEmpty) {
        final end = _Pen(null, th, logos).rich([('Lưu ý: $note', _ink)], _l + 18, y + 43, 600, 20, _r - _l - 36, 28);
        p.box(_l, y + 10, _r - _l, end - y + 8, 14, const Color(0xFFFFF3C4));
        p.rich([('Lưu ý:', _orange), (' $note', _ink)], _l + 18, y + 43, 600, 20, _r - _l - 36, 28);
        y = end + 22;
      }
      return bye(p, y, quote ? 'Chuyển khoản xong nhắn shop một tiếng nha' : 'Cảm ơn $who đã ủng hộ shop');
    };
  } else if (kind == TicketKind.warranty) {
    final bu = items.length == 1 ? (o['bu'] ?? 0) as num : 0;
    final vip = o['vipPost'] != null; // tin tự gửi: không nhắc bảo hành
    tag = vip ? 'Bù like' : 'Bảo hành';
    code = _codes(items.map((it) => it['providerOrderId']));
    label = bu > 0 ? 'Shop bù thêm' : vip ? 'Shop bù like' : 'Đã nhận bảo hành';
    big = bu > 0 ? '+${count(bu)}' : '${items.length} ${vip ? 'bài' : 'đơn'}';
    hello = vip ? 'Shop đã lên thêm like bù cho $who rồi nha!' : 'Shop đã nhận bảo hành đơn cho $who rồi nha!';
    steps = (const ['Đã nhận', 'Đang bù', 'Bù xong'], 1);
    main = (p, y) {
      y = p.sect('CHI TIẾT BÙ', y, th.c);
      for (final it in items.take(12)) {
        final b = (it['bu'] ?? 0) as num;
        y = p.service(it, b > 0 ? '+${count(b)}' : 'Bù số tụt', _green, '', y);
      }
      if (items.length > 12) p.text('… và ${items.length - 12} đơn khác (xem trong tin nhắn nha)', _l, y += 38, _gray, 600, 22);
      return y;
    };
    stub = (p, y) {
      p.text('Trạng thái', _l, y += 28, _gray, 600, 24);
      p.pill('Đang bù', y, _ink, _yellow, 22);
      p.row('Nhận lúc', _time(now()), y += 46, _navy);
      return bye(p, y + 12, vip ? 'Like đang lên dần, cảm ơn $who nha' : 'Bù xong shop báo bạn liền, cảm ơn $who nha');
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
    code = _codes(items.map((it) => it['providerOrderId']));
    label = done
        ? 'Đã chạy đủ'
        : one && o['status'] != 'shipping'
        ? 'Chờ chạy'
        : 'Đã chạy được';
    big = '${rows.fold(0, (t, r) => t + r.pct) ~/ rows.length}%';
    hello = done ? 'Đơn của $who chạy xong rồi nha!' : '$who ơi, đơn đang chạy tới đây rồi nè!';
    steps = (['Nhận đơn', !done && items.every((it) => it['status'] != 'shipping') ? 'Chờ chạy' : 'Đang chạy', 'Hoàn thành'], done ? 3 : 1);
    main = (p, y) {
      y = p.sect(one ? 'DỊCH VỤ' : '${rows.length} DỊCH VỤ', y, th.c);
      for (final r in rows.take(12)) {
        final sz = one ? 32.0 : 26.0, x = one ? _l : p.badge(r.o, y + 12);
        y = p.wrap(custLabel(r.o), x, y + 36, _kindColor[_kind(r.o)] ?? _ink, 800, sz, _r - x, 36);
        if ('${r.o['link'] ?? ''}'.isNotEmpty) p.text(_link(r.o), x, y += 32, th.c, 600, 22, maxW: _r - x);
        final ty = y + 54, w = _r - _l - 28, cx = _l + 14 + w * r.pct / 100, own = _themes[_plat(r.o)] ?? th, k = _kind(r.o);
        p.box(_l + 14, ty - 5, w, 10, 5, own.b);
        p.box(_l + 14, ty - 5, w * r.pct / 100, 10, 5, own.bar);
        p.dot(cx, ty, 32, own.a);
        if (k != null) {
          p.icon(k, cx - 18, ty - 18, 36, _ink);
        } else if (r.pct == 100) {
          p.canvas?.drawPath(Path()..addPolygon([Offset(cx - 13, ty + 1), Offset(cx - 4, ty + 10), Offset(cx + 13, ty - 9)], false), _stroke(_ink, 6));
        } else {
          p.dot(cx, ty, 10, _ink);
        }
        y = ty + 28;
        final start = num.tryParse('${r.o['startCount'] ?? ''}');
        if (!one) {
          final dw = p.text(count(r.d), _l, y += 30, _green, 800, 24);
          p.text('/ ${count(r.total)}', _l + dw + 7, y, _gray, 800, 24);
          p.text('${r.pct}%', _r, y, th.c, 800, 24, align: 1);
          y += 22;
        } else if (start != null) {
          y = p.cells([('Ban đầu', count(start), _orange), ('Hiện tại', count(start + r.d), _green), ('Mục tiêu', count(start + r.total), _purple)], y + 12) + 6;
        } else if (!done) {
          y = p.wrap(o['status'] == 'shipping' ? 'Đang cập nhật số ban đầu…' : 'Hệ thống đang xếp đơn, thường bắt đầu chạy trong ít phút', _l, y + 32, _gray, 600, 22, _r - _l, 32);
        }
      }
      if (rows.length > 12) p.text('… và ${rows.length - 12} đơn khác (xem trong tin nhắn nha)', _l, y += 38, _gray, 600, 22);
      return y;
    };
    stub = (p, y) {
      if (one) {
        final r = rows.first, unit = _unit[_kind(o)] ?? '';
        p.row('Đã lên', '${count(r.d)} / ${count(r.total)} $unit'.trim(), y += 26, _green);
        if (r.d < r.total) p.row('Còn lại', '${count(r.total - r.d)} $unit'.trim(), y += 40, _orange);
        y += 12;
      }
      final at = done ? items.map((it) => (it['completedAt'] ?? 0) as num).reduce(max) : 0;
      p.row(at > 0 ? 'Xong lúc' : 'Cập nhật lúc', _time(at), y += 28, _navy);
      return bye(p, y + 14, done ? 'Cảm ơn $who, cần thêm cứ nhắn shop nha' : 'Chạy xong shop báo bạn liền');
    };
  }

  double draw(Canvas? c, Paint bg) => _draw(_Pen(c, th, logos), bg, mark, logo, shop, tag, code, label, big, hello, who, steps, main, stub);
  final h = draw(null, Paint()).ceilToDouble(), all = Rect.fromLTWH(0, 0, _w, h + _m), bg = _fill(th.bg, all, Alignment.topCenter, Alignment.bottomCenter);
  final rec = ui.PictureRecorder(), c = Canvas(rec)..scale(2);
  c.drawRect(all, bg);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(_m, _m, _w - _m * 2, h - _m), const Radius.circular(28)), Paint()..color = _white);
  draw(c, bg);
  final img = await rec.endRecording().toImage((_w * 2).toInt(), ((h + _m) * 2).toInt());
  return (await img.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
}

/// Gửi ảnh vé báo giá kèm QR; không vẽ / không gửi được thì gửi riêng ảnh QR như trước (khách vẫn quét được).
/// Không có tài khoản ngân hàng, hoặc cả ảnh QR cũng không gửi được: ném lỗi để người bán biết khách chưa có QR.
Future<void> sendQuoteTicket(Conversation c, Map q) async {
  final qr = qrUrl(invoice, q);
  if (qr.isEmpty) throw ApiError(noBankMsg);
  try {
    final png = await ticketPng(TicketKind.quote, [q], page: c.page);
    if (png != null) return await sendImageTo(c.page, c.customerId, png, 'bao-gia.png');
  } catch (_) {}
  await sendImageUrl(c, qr);
}

/// Gửi ảnh vé sau tin chữ báo đơn. Tin chữ đã đủ thông tin nên ảnh lỗi thì bỏ qua, không báo là nhắn khách lỗi.
Future<void> sendOrderTicket(FbPage? page, String psid, TicketKind kind, List<Map> items, {List<String> ids = const []}) async {
  if (page == null || psid.isEmpty) return;
  try {
    final png = await ticketPng(kind, items, page: page, ids: ids);
    if (png != null) await sendImageTo(page, psid, png, 'don-hang.png');
  } catch (_) {}
}
