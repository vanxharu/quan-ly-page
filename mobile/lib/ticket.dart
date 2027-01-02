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

  /// Chia chữ thành các dòng vừa [maxW] (để đo trước khi vẽ khung, hoặc canh giữa từng dòng).
  List<String> lines(String t, int w, double size, double maxW) {
    final r = [''];
    for (final x in t.trim().split(RegExp(r'\s+'))) {
      final n = r.last.isEmpty ? x : '${r.last} $x';
      if (r.last.isNotEmpty && _tp(n, _ink, w, size).width > maxW) {
        r.add(x);
      } else {
        r.last = n;
      }
    }
    return r;
  }

  /// Vẽ các dòng của [lines]; [y] là chân dòng đầu, trả chân dòng cuối.
  double para(List<String> ls, double x, double y, Color c, int w, double size, double gap, {double align = 0}) {
    for (final (i, t) in ls.indexed) {
      text(t, x, y + i * gap, c, w, size, align: align);
    }
    return y + (ls.length - 1) * gap;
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

/// Lời cảm ơn cuối vé, có trái tim.
double _bye(_Pen p, double y, String t) {
  p.icon('tim', _l, y + 13, 23, _hot);
  return p.rich([(t, _pink)], _l + 34, y + 32, 700, 22, _r - _l - 34, 30);
}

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
      return _bye(p, y, quote ? 'Chuyển khoản xong nhắn shop một tiếng nha' : 'Cảm ơn $who đã ủng hộ shop');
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
      return _bye(p, y + 12, vip ? 'Like đang lên dần, cảm ơn $who nha' : 'Bù xong shop báo bạn liền, cảm ơn $who nha');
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
      return _bye(p, y + 14, done ? 'Cảm ơn $who, cần thêm cứ nhắn shop nha' : 'Chạy xong shop báo bạn liền');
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
    // Văn chọn 02/01/2027: sau ảnh hoàn thành tự gửi thêm ảnh cảm ơn + nhờ giới thiệu.
    if (kind == TicketKind.done) await sendThanks(page, psid, '${items.first['customer']?['name'] ?? ''}', doneOf(page.id, psid, items));
  } catch (_) {}
}

// ── Ảnh cảm ơn + nhờ giới thiệu (Văn chọn cả 8 mẫu 02/01/2027, gửi ngẫu nhiên), cùng mẫu với thanksTicket của server/ticket.ts. ──
const thanksOffer = 'Cả hai được tặng thêm 10% số lượng cho một đơn';
const _blue = Color(0xFF1240AB);

/// Mã giới thiệu: tên khách bỏ dấu, 8 chữ đầu viết hoa ("Tuấn Khoa" → TUANKHOA).
String refCode(String who) {
  final s = foldVi(who).replaceAll(RegExp('[^a-z0-9]'), '').toUpperCase();
  return s.isEmpty ? 'BANBE' : s.substring(0, min(8, s.length));
}

/// Các đơn đã xong của khách (cùng Page + PSID, cũ trước mới sau), không tính đơn cho tài sản của mình. Không có thì dùng [fallback].
List<Map> doneOf(String pageId, String psid, [List<Map> fallback = const []]) {
  final all = [
    for (final o in Cloud.items('orders'))
      if (o['status'] == 'done' && o['own'] != true && '${o['pageKey']}' == pageId && '${o['psid'] ?? ''}' == psid) o,
  ]..sort((a, b) => ((a['at'] ?? 0) as num).compareTo((b['at'] ?? 0) as num));
  return all.isEmpty ? fallback : all;
}

/// Gửi ảnh cảm ơn (mẫu ngẫu nhiên). Lỗi thì ném ra cho nơi gọi tự quyết.
Future<void> sendThanks(FbPage page, String psid, String who, List<Map> done) async {
  final png = await thanksPng(page: page, who: who, done: done);
  if (png != null) await sendImageTo(page, psid, png, 'cam-on.png');
}

const _thanksThemes = [
  null,
  TicketTheme([Color(0xFFE11D48)], Color(0xFF9F1239), Color(0xFFBE123C), Color(0xFFFFE4E6), Color(0xFFE11D48)),
  TicketTheme([Color(0xFF1B2A5C)], Color(0xFF101A3D), Color(0xFF1B2A5C), Color(0xFFE3E8F7), Color(0xFF1B2A5C)),
  TicketTheme([Color(0xFF15803D)], Color(0xFF14532D), Color(0xFF15803D), Color(0xFFDCFCE7), Color(0xFF15803D)),
];

/// [done]: các đơn đã xong của khách, đơn vừa xong ở cuối (rỗng được: gửi tay lúc chưa có đơn). [pick] 0–7, mặc định ngẫu nhiên.
Future<Uint8List?> thanksPng({FbPage? page, required String who, List<Map> done = const [], int? pick}) async {
  final last = done.lastOrNull, name = who.trim().isEmpty ? 'bạn' : who.trim(), ref = refCode(name);
  // Chưa có đơn nào thì bỏ mẫu số liệu (ghi "0 đơn xong" thì kỳ).
  final k = pick ?? [for (var i = 0; i < 8; i++) if (done.isNotEmpty || i != 3) i][Random().nextInt(done.isEmpty ? 7 : 8)];
  final shop = [page?.name, last?['pageName'], invoice['shop']].map((s) => '${s ?? ''}'.trim()).firstWhere((s) => s.isNotEmpty, orElse: () => 'Cửa hàng');
  final code = '${last?['providerOrderId'] ?? ''}'.isEmpty ? '' : '#${last!['providerOrderId']}';
  final unit = last == null ? '' : _unit[_kind(last)] ?? 'lượt', lower = thanksOffer.toLowerCase();
  final logo = await _face(page);

  double steps3(_Pen p, double y, List<String> list, List<Color> cols) {
    for (final (i, t) in list.indexed) {
      y += 18;
      p.dot(_l + 24, y + 24, 24, cols[i]);
      p.text('${i + 1}', _l + 24, y + 34, _white, 800, 24, align: .5);
      final ls = p.lines(t, 700, 24, _r - _l - 68);
      p.para(ls, _l + 68, y + 33, _ink, 700, 24, 32);
      y += max(48, 14 + ls.length * 32);
    }
    return y;
  }

  double shopBox(_Pen p, double y, Color c, Color bg) {
    final ls = p.lines(shop, 800, 24, _r - _l - 48);
    p.box(_l, y, _r - _l, 66.0 + ls.length * 32, 18, bg);
    p.text('Tìm shop trên Facebook', _l + 24, y + 38, _gray, 600, 20);
    p.para(ls, _l + 24, y + 74, c, 800, 24, 32);
    return y + 66 + ls.length * 32;
  }

  double note(_Pen p, double y, String t, Color bg, Color bar) {
    final ls = p.lines(t, 600, 22, _r - _l - 60), h = ls.length * 32 + 36.0;
    p.box(_l, y, _r - _l, h, 18, bg);
    p.box(_l, y, 8, h, 4, bar);
    p.para(ls, _l + 32, y + 42, _ink, 600, 22, 32);
    return y + h;
  }

  Future<Uint8List?> png(double Function(_Pen p) draw, TicketTheme th, List<String> logos, Paint Function(Rect all) bg, {bool card = true}) async {
    final h = draw(_Pen(null, th, logos)).ceilToDouble(), all = Rect.fromLTWH(0, 0, _w, card ? h + _m : h), paint = bg(all);
    final rec = ui.PictureRecorder(), c = Canvas(rec)..scale(2);
    c.drawRect(all, paint);
    if (card) c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(_m, _m, _w - _m * 2, h - _m), const Radius.circular(28)), Paint()..color = _white);
    draw(_Pen(c, th, logos));
    final img = await rec.endRecording().toImage((_w * 2).toInt(), (all.height * 2).toInt());
    return (await img.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
  }

  // Mẫu 1–4: khung vé như ảnh hoàn thành.
  Future<Uint8List?> ve(String tag, String label, String code2, String big, String hello, _Part main, _Part stub) {
    final (th0, logos, mark) = ticketLook([
      {'displayName': 'tim', 'link': last?['link'] ?? ''},
    ]);
    final th = _thanksThemes[k] ?? th0, lg = _thanksThemes[k] == null ? logos : <String>[];
    return png(
      (p) => _draw(p, _fill(th.bg, Rect.fromLTWH(0, 0, _w, 2000), Alignment.topCenter, Alignment.bottomCenter), mark, logo, shop, tag, code2, label, big, hello, name, null, main, stub),
      th,
      lg,
      (all) => _fill(th.bg, all, Alignment.topCenter, Alignment.bottomCenter),
    );
  }

  Paint grad(Rect all, int a, int b, {bool diag = false}) => _fill([Color(a), Color(b)], all, Alignment.topLeft, diag ? Alignment.bottomRight : Alignment.bottomLeft);
  void ring(_Pen p, double x, double y, double r) => p.canvas?.drawCircle(Offset(x, y), r, _stroke(_white, 4));
  String first(String t) => t.trim().isEmpty ? '?' : t.trim().characters.first.toUpperCase();

  switch (k) {
    case 0:
      return ve('Cảm ơn', 'Đơn đã xong', code, 'Cảm ơn bạn!', 'Cảm ơn $name đã tin tưởng shop!', (p, y) => steps3(p, p.sect('NHỜ BẠN MỘT VIỆC NHỎ', y, p.th.c), ['Gửi tên shop cho bạn bè đang cần tăng like, follow', 'Bạn bè nhắn shop và nhắc tên bạn', thanksOffer], [_navy, _purple, _green]), (p, y) => _bye(p, shopBox(p, y - 20, p.th.c, p.th.b) + 18, 'Giới thiệu giúp shop nha, shop cảm ơn nhiều!'));
    case 1:
      return ve('Cảm ơn', code.isEmpty ? 'Đơn của bạn' : 'Đơn $code', 'xong rồi', 'Thương lắm!', '$name ơi, cảm ơn bạn đã chọn shop nha!', (p, y) {
        if (last != null) {
          y = p.sect('ĐƠN CỦA BẠN', y, p.th.c) + 44;
          final cw = p.chip('${count(orderQty(last))} $unit', y, _green);
          p.text(custLabel(last), _l, y, _navy, 800, 28, maxW: _r - _l - cw - 16);
          y += 30;
        }
        y = note(p, p.sect('GỬI BẠN BÈ GIÚP SHOP', y + 10, p.th.c) + 12, 'Mình hay dùng dịch vụ ở page "$shop", làm nhanh, giá rẻ. Cần thì nhắn page, nhắc tên $name nha!', const Color(0xFFFFF1F2), p.th.c);
        return note(p, y + 16, 'Bạn bè nhắc tên bạn khi đặt: $lower', const Color(0xFFFFF3C4), _orange);
      }, (p, y) {
        p.text('Chép tin trên gửi bạn bè là được nè', _l, y + 4, _gray, 600, 22);
        return _bye(p, y + 24, 'Có bạn giới thiệu là shop vui cả ngày!');
      });
    case 2:
      return ve('Khách quen', 'Mã giới thiệu của bạn', '', ref, 'Cảm ơn $name đã ủng hộ shop!', (p, y) => steps3(p, p.sect('CÁCH DÙNG MÃ', y, p.th.c), ['Gửi mã $ref cho bạn bè', 'Bạn bè nhắn shop kèm mã khi đặt đơn', thanksOffer], [_orange, _purple, _green]), (p, y) {
        if (code.isNotEmpty) p.row('Đơn vừa xong', code, y + 4, _navy);
        return _bye(p, code.isEmpty ? y - 20 : y + 18, 'Cảm ơn bạn đã giới thiệu shop!');
      });
    case 3:
      {
      final since = done.isEmpty ? now() : done.map((o) => (o['at'] ?? now()) as num).reduce(min);
      final paid = done.fold<num>(0, (t, o) => t + ((o['paidAmount'] ?? 0) as num)), qty = done.fold<num>(0, (t, o) => t + orderQty(o));
      return ve('Cảm ơn', 'Cùng shop', 'từ ${_time(since).split(' ')[1]}', '${count(done.length)} đơn xong', '$name ơi, shop cảm ơn bạn nhiều nha!', (p, y) {
        y = p.cells([('Đơn đã xong', count(done.length), _navy), ('Lượt đã lên', count(qty), _green), ('Đã ủng hộ', money(paid), _purple)], y + 20) + 20;
        final ls = p.lines('Giới thiệu shop, bạn bè nhắc tên bạn: $lower', 700, 24, _r - _l - 48);
        p.box(_l, y, _r - _l, 84.0 + ls.length * 34, 18, const Color(0xFFFFF3C4));
        p.text('Bạn bè cần tăng tương tác?', _l + 24, y + 44, _orange, 800, 26);
        p.para(ls, _l + 24, y + 86, _ink, 700, 24, 34);
        return y + 84 + ls.length * 34;
      }, (p, y) => _bye(p, shopBox(p, y - 20, p.th.c, p.th.b) + 18, 'Mỗi lời giới thiệu là một món quà cho shop'));
      }
    case 4:
      return png((p) {
        for (final (x, y, s, op) in [(90.0, 120.0, 46.0, .9), (620.0, 90.0, 30.0, .6), (650.0, 300.0, 54.0, .8), (70.0, 420.0, 26.0, .5), (600.0, 560.0, 22.0, .5)]) {
          p.icon('tim', x - s / 2, y - s / 2, s, _hot.withValues(alpha: op));
        }
        p.text('CẢM ƠN', 360, 250, _ink, 800, 132, align: .5);
        p.text('bạn nhiều lắm!', 360, 330, _hot, 800, 52, align: .5);
        p.dot(360, 440, 52, _blue);
        ring(p, 360, 440, 52);
        p.text(first(name), 360, 459, _white, 800, 52, align: .5);
        p.whole(name, 360, 540, _ink, 800, 34, 600, align: .5);
        final ls = p.lines('Giới thiệu shop cho bạn bè giúp mình nha. Bạn bè nhắn page, nhắc tên bạn: $lower!', 700, 24, 520), sl = p.lines(shop, 800, 19, 540);
        final h = 110 + ls.length * 34 + sl.length * 26 + 30.0;
        p.box(60, 584, 600, h, 30, _white);
        p.text('Thấy shop làm ổn?', 360, 644, _blue, 800, 34, align: .5);
        final y = p.para(ls, 360, 694, _ink, 700, 24, 34, align: .5);
        p.box(80, y + 22, 560, sl.length * 26 + 18.0, 20, const Color(0xFFFFE9A8));
        p.para(sl, 360, y + 50, _orange, 800, 19, 26, align: .5);
        return 584 + h + 56;
      }, _plain, [], (all) => grad(all, 0xFFFFE27A, 0xFFFFB347), card: false);
    case 5:
      return png((p) {
        p.canvas?.drawRect(const Rect.fromLTWH(0, 0, 720, 200), grad(const Rect.fromLTWH(0, 0, 720, 200), 0xFF0866FF, 0xFF6B3CF5, diag: true));
        p.text('Chia sẻ shop cho bạn bè', 360, 90, _white, 800, 44, align: .5);
        p.whole('Cảm ơn $name đã tin tưởng shop!', 360, 144, _yellow, 700, 26, 640, align: .5);
        p.text('Bạn gửi bạn bè tin như này nè:', 60, 260, _gray, 700, 22);
        final bl = p.lines('Ê, cần tăng like, follow thì nhắn page này nè, nhớ nhắc tên $name nha!', 700, 24, 480);
        p.box(120, 290, 540, 56.0 + bl.length * 34, 30, const Color(0xFF0084FF));
        p.para(bl, 150, 340, _white, 700, 24, 34);
        var y = 290 + 56 + bl.length * 34.0;
        p.dot(84, y - 24, 24, _yellow);
        p.text(first(name), 84, y - 15, _ink, 800, 24, align: .5);
        final sl = p.lines(shop, 800, 22, 370), top = y + 22, ch = max(92.0, sl.length * 29 + 56.0);
        p.box(120, top, 540, ch + 100, 30, _white, stroke: const Color(0xFFD6E0F5));
        p.dot(200, top + 20 + ch / 2, 46, _blue);
        p.text(first(shop), 200, top + 36 + ch / 2, _white, 800, 46, align: .5);
        p.para(sl, 266, top + 52, _ink, 800, 22, 29);
        p.text('Trang Facebook · Tăng tương tác', 266, top + 52 + sl.length * 29 + 4, _gray, 600, 18);
        y = top + ch + 24;
        p.box(150, y, 480, 56, 16, const Color(0xFFE7F0FF));
        p.icon('cmt', 284, y + 14, 28, const Color(0xFF0866FF));
        p.text('Nhắn tin', 384, y + 38, const Color(0xFF0866FF), 800, 24, align: .5);
        y += 100;
        final ol = p.lines('$thanksOffer. Shop chăm đơn của bạn bè chu đáo như đơn của bạn.', 600, 22, 540);
        p.box(60, y, 600, 104.0 + ol.length * 32, 26, _white);
        p.icon('tim', 90, y + 30, 34, _hot);
        p.text('Bạn bè nhắn page nhớ nhắc tên bạn', 138, y + 56, _hot, 800, 24);
        p.para(ol, 90, y + 110, _ink, 600, 22, 32);
        return y + 104 + ol.length * 32 + 40;
      }, _plain, [], (all) => Paint()..color = const Color(0xFFEEF3FF), card: false);
    case 6:
      return png((p) {
        const ink2 = Color(0xFF2B3654);
        // Đo chữ trước để vẽ khung giấy đủ cao rồi mới viết chữ lên.
        final body = p.lines('${code.isEmpty ? '' : 'Đơn $code đã chạy xong. '}Shop cảm ơn bạn đã chọn shop giữa rất nhiều nơi khác.', 600, 25, 540);
        final body2 = p.lines('Nếu thấy shop làm tốt, bạn giới thiệu giúp shop cho bạn bè, người quen đang cần tăng tương tác nha. Bạn bè nhắn shop và nhắc tên bạn thì $lower.', 600, 25, 540);
        final sl = p.lines(shop, 800, 24, 540);
        final yEnd = 300 + (body.length - 1) * 38 + 60 + (body2.length - 1) * 38 + 124 + (sl.length - 1) * 32.0, h = yEnd + 150;
        p.box(40, 40, 640, h - 80, 24, const Color(0xFFFFFDF8), stroke: const Color(0xFFE7DCC8));
        p.box(40, 40, 640, 14, 7, _blue);
        p.text('Thư cảm ơn', 90, 150, _blue, 800, 56);
        p.box(90, 176, 90, 6, 3, const Color(0xFFFFB020));
        p.dot(600, 150, 44, const Color(0xFFFFE4E6));
        p.icon('tim', 578, 128, 44, _hot);
        p.whole('Gửi $name,', 90, 246, _ink, 700, 28, 540);
        var y = p.para(body, 90, 300, ink2, 600, 25, 38);
        y = p.para(body2, 90, y + 60, ink2, 600, 25, 38);
        p.text('Thương mến,', 90, y + 80, _ink, 700, 26);
        y = p.para(sl, 90, y + 124, _blue, 800, 24, 32);
        p.box(90, y + 50, 540, 60, 30, _blue);
        p.icon('tim', 132, y + 65, 30, _yellow);
        p.text('Giới thiệu shop giúp mình nha', 376, y + 90, _white, 800, 24, align: .5);
        return h;
      }, _plain, [], (all) => Paint()..color = const Color(0xFFF4EFE6), card: false);
    default:
      return png((p) {
        for (final (x, y, r) in [(80.0, 80.0, 6.0), (640.0, 120.0, 8.0), (110.0, 300.0, 5.0), (620.0, 380.0, 6.0), (360.0, 60.0, 4.0), (660.0, 260.0, 4.0)]) {
          p.dot(x, y, r, _yellow);
        }
        p.dot(360, 230, 130, _yellow);
        p.dot(360, 230, 106, _purple);
        p.canvas?.drawPath(
          Path()..addPolygon(const [Offset(360, 160), Offset(379, 202), Offset(425, 207), Offset(391, 238), Offset(401, 283), Offset(360, 260), Offset(319, 283), Offset(329, 238), Offset(295, 207), Offset(341, 202)], true),
          Paint()..color = _yellow,
        );
        p.box(230, 340, 260, 52, 26, _hot);
        p.text('KHÁCH QUÝ', 360, 376, _white, 800, 26, align: .5);
        p.whole('Cảm ơn $name', 360, 470, _white, 800, 34, 620, align: .5);
        p.text('đã đồng hành cùng shop!', 360, 516, const Color(0xFFE9D5FF), 700, 28, align: .5);
        final sl = p.lines(shop, 800, 19, 560);
        p.box(60, 570, 600, 290 + sl.length * 26.0, 30, _white);
        p.text('Nhờ bạn một chút nha', 360, 630, _purple, 800, 30, align: .5);
        for (final (i, (ic, t, c)) in [('share', 'Giới thiệu shop cho bạn bè', _teal), ('cmt', 'Bạn bè nhắn page, nhắc tên bạn', _navy), ('tim', 'Cả hai được tặng thêm 10% số lượng', _hot)].indexed) {
          final y = 666 + i * 64.0;
          p.dot(120, y + 18, 26, c.withValues(alpha: .13));
          p.icon(ic, 104, y + 2, 32, c);
          p.whole(t, 164, y + 28, _ink, 700, 25, 480);
        }
        p.para(sl, 360, 880, _purple, 800, 19, 26, align: .5);
        return 570 + 290 + sl.length * 26 + 50.0;
      }, _plain, [], (all) => grad(all, 0xFF6D28D9, 0xFFDB2777, diag: true), card: false);
  }
}
