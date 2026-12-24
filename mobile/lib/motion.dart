import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import 'theme.dart';

/// Chuyển động và trạng thái tải dùng chung: chuyển màn, khung xương (skeleton) khi chờ dữ liệu,
/// hiện dần danh sách, số đếm lên. Máy bật "Giảm chuyển động" (Trợ năng) thì bỏ hiệu ứng.
abstract final class Motion {
  static const fast = Duration(milliseconds: 180);
  static const normal = Duration(milliseconds: 280);
  static const slow = Duration(milliseconds: 420);
  static const curve = Curves.easeOutCubic;

  static bool off(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// frameBuilder cho Image.network: ảnh tải xong thì hiện dần thay vì bật ra; ảnh đã có trong bộ nhớ hiện ngay.
  static Widget fadeInFrame(BuildContext context, Widget child, int? frame, bool sync) => sync || off(context)
      ? child
      : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: normal, curve: curve, child: child);
}

/// Chuyển màn: màn mới trượt nhẹ từ phải và hiện dần, màn cũ lùi sang trái một chút (mượt, không loá như mặc định).
class BsPageTransitionsBuilder extends PageTransitionsBuilder {
  const BsPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.normal;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final inCurve = CurvedAnimation(parent: animation, curve: Motion.curve, reverseCurve: Curves.easeInCubic);
    final outCurve = CurvedAnimation(parent: secondaryAnimation, curve: Motion.curve, reverseCurve: Curves.easeInCubic);
    return SlideTransition(
      position: Tween(begin: Offset.zero, end: const Offset(-.08, 0)).animate(outCurve),
      child: SlideTransition(
        position: Tween(begin: const Offset(.12, 0), end: Offset.zero).animate(inCurve),
        child: FadeTransition(
          opacity: Tween(begin: 0.0, end: 1.0).animate(
            CurvedAnimation(
              parent: animation,
              curve: const Interval(0, .7, curve: Curves.easeOut),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Thanh tải mảnh dưới thanh tiêu đề: luôn giữ chỗ 2px, hiện/ẩn mờ dần để nội dung không nhảy lên xuống.
PreferredSizeWidget loadingBar(bool on) => PreferredSize(
  preferredSize: const Size.fromHeight(2),
  child: AnimatedOpacity(opacity: on ? 1 : 0, duration: Motion.fast, child: on ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2)),
);

/// Vòng tải ở giữa màn (kèm chữ nếu có). Chỉ hiện sau 150ms để tải nhanh không bị nháy.
class BsLoading extends StatelessWidget {
  const BsLoading({super.key, this.label});
  final String? label;
  @override
  Widget build(BuildContext context) => Center(
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: const Interval(.33, 1, curve: Curves.easeOut),
      builder: (_, v, child) => Opacity(opacity: v, child: child),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3, strokeCap: StrokeCap.round)),
          if (label != null) ...[const SizedBox(height: 12), Text(label!, style: const TextStyle(fontSize: 13, color: Bs.text2))],
        ],
      ),
    ),
  );
}

/// Ánh sáng quét ngang qua các khối xám con (SkeletonBox) bên trong: dùng một bộ đếm cho cả khung.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Motion.off(context) ? c.stop() : c.repeat();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    child: widget.child,
    builder: (_, child) => ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback: (r) {
        final x = -1.5 + 3 * c.value; // dải sáng đi từ ngoài trái sang ngoài phải
        return LinearGradient(
          begin: Alignment(x - .6, -.3),
          end: Alignment(x + .6, .3),
          colors: const [_skel, Color(0xFFF7F8FA), _skel],
          stops: const [0, .5, 1],
        ).createShader(r);
      },
      child: child,
    ),
  );
}

const _skel = Color(0xFFE9EBEE);

/// Khối xám bo góc giữ chỗ cho chữ / ảnh khi đang tải.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height = 12, this.radius = 6, this.circle = false});
  final double? width;
  final double height;
  final double radius;
  final bool circle;
  @override
  Widget build(BuildContext context) => Container(
    width: circle ? height : width,
    height: height,
    decoration: BoxDecoration(color: _skel, shape: circle ? BoxShape.circle : BoxShape.rectangle, borderRadius: circle ? null : BorderRadius.circular(radius)),
  );
}

/// Khung xương danh sách: ảnh tròn + 2 dòng chữ, độ dài so le cho giống thật.
/// [card] = mỗi dòng là một thẻ trắng (bình luận, đơn hàng); không thì dòng liền kiểu hộp thư.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 8, this.card = false, this.sliver = false});
  final int count;
  final bool card;
  final bool sliver;

  Widget _row(int i) {
    final w = [.62, .45, .7, .5, .58, .4][i % 6];
    final row = Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: card ? 14 : 10),
      child: Row(
        children: [
          SkeletonBox(height: card ? 36 : 52, circle: true),
          const SizedBox(width: 12),
          Expanded(
            child: LayoutBuilder(
              builder: (_, c) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: c.maxWidth * w, height: 13),
                  const SizedBox(height: 8),
                  SkeletonBox(width: c.maxWidth * (w + .25).clamp(0, 1), height: 11),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (!card) return row;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: Bs.surface,
        borderRadius: Bs.radius,
        border: Border.all(color: Bs.divider),
      ),
      child: row,
    );
  }

  @override
  Widget build(BuildContext context) {
    final col = Shimmer(
      child: Column(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < count; i++) _row(i)]),
    );
    return sliver ? SliverToBoxAdapter(child: col) : col;
  }
}

/// Hiện dần + trượt nhẹ lên khi phần tử xuất hiện lần đầu. [id]: phần tử đã hiện một lần thì cuộn lại không chạy nữa.
/// [index]: lệch thời gian theo thứ tự (tối đa 8 bậc) cho danh sách hiện lần lượt.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.id, this.index = 0, this.offset = 12});
  final Widget child;
  final Object? id;
  final int index;
  final double offset;

  static final _seen = <Object>{};

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  AnimationController? c;

  @override
  void initState() {
    super.initState();
    final id = widget.id;
    if (id != null && !FadeSlideIn._seen.add(id)) return;
    if (FadeSlideIn._seen.length > 5000) FadeSlideIn._seen.clear();
    c = AnimationController(vsync: this, duration: Motion.normal);
    Future.delayed(Duration(milliseconds: 35 * widget.index.clamp(0, 8)), () {
      if (mounted) c?.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.off(context)) c?.value = 1;
  }

  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = c;
    if (a == null) return widget.child;
    return AnimatedBuilder(
      animation: a,
      child: widget.child,
      builder: (_, child) {
        final v = Motion.curve.transform(a.value);
        return Opacity(
          opacity: v,
          child: Transform.translate(offset: Offset(0, widget.offset * (1 - v)), child: child),
        );
      },
    );
  }
}

/// Ô trống (chưa có dữ liệu): biểu tượng nhấp nhô nhẹ, hiện dần.
class EmptyState extends StatefulWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.color = Bs.blue});
  final IconData icon;
  final String text;
  final Color color;
  @override
  State<EmptyState> createState() => _EmptyStateState();
}

class _EmptyStateState extends State<EmptyState> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Motion.off(context) ? c.stop() : c.repeat(reverse: true);
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeSlideIn(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: c,
            builder: (_, child) => Transform.translate(offset: Offset(0, -4 * Curves.easeInOut.transform(c.value)), child: child),
            child: BsIcon(widget.icon, color: widget.color, size: 56),
          ),
          const SizedBox(height: 12),
          Text(
            widget.text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Bs.text2),
          ),
        ],
      ),
    ),
  );
}

/// Nhấn thì thu nhỏ nhẹ rồi nảy lại (cảm giác bấm thật); không chặn thao tác bấm của con bên trong.
/// Chạm rất nhanh vẫn thu hết cỡ rồi mới nhả, để lần bấm nào cũng thấy hiệu ứng.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = .97});
  final Widget child;
  final double scale;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 90), reverseDuration: const Duration(milliseconds: 220))
    ..addStatusListener((s) => s.isCompleted && !held ? c.reverse() : null);
  late final curved = CurvedAnimation(parent: c, curve: Curves.easeOut, reverseCurve: Curves.easeInBack);
  bool held = false;
  Offset start = Offset.zero;

  void _down(PointerDownEvent e) {
    if (Motion.off(context)) return;
    held = true;
    start = e.position;
    c.forward();
  }

  void _up() {
    if (!held) return;
    held = false;
    if (c.isCompleted) c.reverse();
  }

  @override
  void dispose() {
    curved.dispose();
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: (e) => (e.position - start).distance > kTouchSlop ? _up() : null, // đang cuộn, không phải bấm
    onPointerUp: (_) => _up(),
    onPointerCancel: (_) => _up(),
    child: ScaleTransition(scale: Tween(begin: 1.0, end: widget.scale).animate(curved), child: widget.child),
  );
}

/// Viền nút co vào [inset] px: theme dùng khi nút đang bị nhấn, Material tự chuyển mượt giữa hai cỡ.
class PressBorder extends OutlinedBorder {
  PressBorder(this.base, [this.inset = 0]) : super(side: base.side);
  final OutlinedBorder base;
  final double inset;

  static WidgetStateProperty<OutlinedBorder> button(OutlinedBorder base) =>
      WidgetStateProperty.resolveWith((s) => PressBorder(base, s.contains(WidgetState.pressed) ? 2 : 0));

  Rect _in(Rect r) => r.deflate(inset);

  @override
  PressBorder copyWith({BorderSide? side}) => PressBorder(base.copyWith(side: side), inset);
  @override
  PressBorder scale(double t) => PressBorder(base.scale(t) as OutlinedBorder, inset * t);
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is PressBorder
      ? PressBorder(ShapeBorder.lerp(a.base, base, t)! as OutlinedBorder, a.inset + (inset - a.inset) * t)
      : super.lerpFrom(a, t);
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => base.getOuterPath(_in(rect), textDirection: textDirection);
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => base.getInnerPath(_in(rect), textDirection: textDirection);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) => base.paint(canvas, _in(rect), textDirection: textDirection);
  @override
  bool operator ==(Object other) => other is PressBorder && other.base == base && other.inset == inset;
  @override
  int get hashCode => Object.hash(base, inset);
}

/// backgroundBuilder của mọi nút trong theme: cả vùng nút nhận chạm, chữ và biểu tượng thu nhỏ rồi nảy lại.
Widget pressContent(BuildContext _, Set<WidgetState> states, Widget? child) =>
    states.contains(WidgetState.disabled) ? child! : Pressable(scale: .93, child: child!);

/// Hộp thoại phóng nhẹ từ giữa ra khi mở (showDialog mặc định chỉ hiện mờ dần).
Future<T?> bsDialog<T>({required BuildContext context, required WidgetBuilder builder, bool barrierDismissible = true, Color? barrierColor}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierColor: barrierColor,
  animationStyle: const AnimationStyle(duration: Motion.normal, reverseDuration: Motion.fast),
  builder: (_) => Builder(
    builder: (c) => Motion.off(c)
        ? builder(c)
        : ScaleTransition(
            scale: ModalRoute.of(c)!.animation!.drive(Tween(begin: .88, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack))),
            child: builder(c),
          ),
  ),
);

/// Số đếm chạy lên khi đổi giá trị (doanh thu, số dư…). [format] đổi số thành chữ hiển thị.
class CountUp extends StatelessWidget {
  const CountUp(this.value, {super.key, required this.format, this.style});
  final num value;
  final String Function(num) format;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: value.toDouble()),
    duration: Motion.off(context) ? Duration.zero : const Duration(milliseconds: 700),
    curve: Motion.curve,
    builder: (_, v, _) => Text(format(value is int ? v.round() : v), style: style),
  );
}

/// Đổi qua lại giữa các khung (đang tải → nội dung → trống) bằng hiện mờ dần.
class FadeSwitch extends StatelessWidget {
  const FadeSwitch({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.normal,
    switchInCurve: Motion.curve,
    switchOutCurve: Curves.easeIn,
    layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
    child: child,
  );
}

/// Khung xương khung chat: bong bóng trái/phải so le trong lúc tải tin nhắn.
class SkeletonChat extends StatelessWidget {
  const SkeletonChat({super.key});
  static const _rows = [(false, .55), (false, .35), (true, .5), (false, .65), (true, .3), (true, .6), (false, .45), (true, .4)];
  @override
  Widget build(BuildContext context) => Shimmer(
    child: LayoutBuilder(
      builder: (_, c) => ListView(
        reverse: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          for (final (mine, w) in _rows)
            Align(
              alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SkeletonBox(width: c.maxWidth * w, height: 36, radius: 18),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Thanh tiến trình chạy mượt tới giá trị mới (không nhảy cục). [value] null = chạy vô hạn.
class SmoothProgress extends StatelessWidget {
  const SmoothProgress({super.key, this.value, this.color, this.minHeight = 6});
  final double? value;
  final Color? color;
  final double minHeight;
  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(minHeight / 2);
    if (value == null) return LinearProgressIndicator(minHeight: minHeight, color: color, borderRadius: r);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value!.clamp(0, 1).toDouble()),
      duration: Motion.off(context) ? Duration.zero : Motion.slow,
      curve: Motion.curve,
      builder: (_, v, _) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color ?? Bs.blue),
        duration: Motion.normal,
        builder: (_, c, _) => LinearProgressIndicator(value: v, minHeight: minHeight, color: c, borderRadius: r),
      ),
    );
  }
}

/// Vòng tiến trình lớn có số "đã xong/tổng" ở giữa; xong hết thì vòng xanh lá + dấu ✓ nảy ra, lỗi thì đỏ + dấu !.
class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.done, required this.total, this.finished = false, this.failed = false, this.size = 64});
  final int done, total;
  final bool finished, failed;
  final double size;
  @override
  Widget build(BuildContext context) {
    final color = failed ? Bs.red : (finished ? Bs.green : Bs.blue);
    final v = total == 0 ? 0.0 : done / total;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: finished && !failed ? 1 : v),
            duration: Motion.off(context) ? Duration.zero : Motion.slow,
            curve: Motion.curve,
            builder: (_, x, _) => CircularProgressIndicator(
              value: !finished && total > 0 && done == 0 ? null : x,
              strokeWidth: 5,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: color.withValues(alpha: .14),
            ),
          ),
          Center(
            child: AnimatedSwitcher(
              duration: Motion.normal,
              transitionBuilder: (w, a) => ScaleTransition(
                scale: CurvedAnimation(parent: a, curve: Curves.elasticOut),
                child: w,
              ),
              child: finished
                  ? Icon(failed ? Icons.priority_high_rounded : Icons.check_rounded, key: ValueKey(failed), size: size * .5, color: color)
                  : Text(
                      '$done/$total',
                      key: ValueKey(done),
                      style: TextStyle(fontSize: size * .24, fontWeight: FontWeight.w700, color: Bs.text),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Biểu tượng trạng thái nhỏ đổi bằng hiệu ứng nảy (chờ → đang chạy → ✓ / ✗).
class StatusSwap extends StatelessWidget {
  const StatusSwap({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.normal,
    transitionBuilder: (w, a) => ScaleTransition(
      scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
      child: FadeTransition(opacity: a, child: w),
    ),
    child: child,
  );
}

/// Tin nhắn mới hiện lên: bật nhẹ từ góc dưới của bong bóng (phải: tin shop, trái: tin khách) + trượt lên + hiện dần.
class BubbleIn extends StatefulWidget {
  const BubbleIn({super.key, required this.child, required this.mine});
  final Widget child;
  final bool mine;
  @override
  State<BubbleIn> createState() => _BubbleInState();
}

class _BubbleInState extends State<BubbleIn> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 320))..forward();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.off(context)) c.value = 1;
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = CurvedAnimation(parent: c, curve: Curves.easeOutBack);
    final move = CurvedAnimation(parent: c, curve: Motion.curve);
    final fade = CurvedAnimation(
      parent: c,
      curve: const Interval(0, .6, curve: Curves.easeOut),
    );
    return AnimatedBuilder(
      animation: c,
      child: widget.child,
      builder: (_, child) => Opacity(
        opacity: fade.value,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - move.value)),
          child: Transform.scale(scale: .85 + .15 * scale.value, alignment: widget.mine ? Alignment.bottomRight : Alignment.bottomLeft, child: child),
        ),
      ),
    );
  }
}
