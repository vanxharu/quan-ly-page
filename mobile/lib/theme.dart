import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'motion.dart';

export 'motion.dart';

/// Bảng màu và giao diện chung, theo phong cách công cụ quản lý doanh nghiệp (kiểu Business Suite):
/// nền xám nhạt, khối trắng bo 8px, chữ xám đậm, nút xanh dương phẳng, nút phụ xám, viền mảnh.
abstract final class Bs {
  static const blue = Color(0xFF0866FF); // màu chính: nút, liên kết, mục đang chọn
  static const blueDark = Color(0xFF0551CC);
  static const blueSoft = Color(0xFFEBF3FF); // nền mục đang chọn / nhãn xanh
  static const bg = Color(0xFFF0F2F5); // nền trang
  static const surface = Colors.white; // khối, thẻ, thanh trên/dưới
  static const field = Color(0xFFF5F6F7); // nền ô nhập
  static const grayBtn = Color(0xFFE4E6EB); // nút phụ
  static const text = Color(0xFF1C2B33); // chữ chính
  static const text2 = Color(0xFF65676B); // chữ phụ
  static const text3 = Color(0xFF8A8D91); // chữ mờ (giờ, gợi ý)
  static const border = Color(0xFFDADDE1);
  static const divider = Color(0xFFE4E6EB);
  static const green = Color(0xFF31A24C);
  static const greenSoft = Color(0xFFE6F4EA);
  static const greenDark = Color(0xFF1B7A43); // chữ xanh lá trên nền greenSoft
  static const red = Color(0xFFE41E3F);
  static const redSoft = Color(0xFFFDE8EB);
  static const amber = Color(0xFFC99A00); // cảnh báo, chờ trả: vàng (không dùng cam)
  static const amberSoft = Color(0xFFFFF6D6);
  static const amberDark = Color(0xFF8A6A00); // chữ vàng trên nền amberSoft (đủ tương phản)
  static const bubbleIn = Color(0xFFE4E6EB); // bong bóng tin khách
  static const teal = Color(0xFF00A3A3);
  static const cyan = Color(0xFF1FB6FF);

  /// Màu riêng cho mỗi tên (ảnh đại diện chữ cái, nhãn khách): cùng tên luôn cùng màu.
  static const palette = [blue, cyan, teal, green, Color(0xFF1565C0), Color(0xFF00838F), Color(0xFF2E7D32), Color(0xFF0277BD)];
  static Color tint(String name) => palette[name.codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff) % palette.length];

  /// Nền chuyển màu cho thẻ số liệu nổi bật.
  static const gradBlue = [Color(0xFF0866FF), Color(0xFF1FB6FF)];
  static const gradTeal = [Color(0xFF00897B), Color(0xFF26C6DA)];
  static const gradGreen = [Color(0xFF2E9E4F), Color(0xFF7ACB5A)];
  static const gradMoney = [Color(0xFF1B7A43), Color(0xFF2E9E4F)]; // tiền, doanh thu (đậm hơn gradGreen)

  static final radius = BorderRadius.circular(8);
  static final shape = RoundedRectangleBorder(borderRadius: radius);
  static final btnShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));

  // Phông hệ thống Android; ghi rõ để mọi chữ trong theme dùng cùng một họ phông.
  static const _font = 'Roboto';

  static ThemeData theme() {
    final cs = ColorScheme.fromSeed(seedColor: blue).copyWith(
      primary: blue,
      onPrimary: Colors.white,
      primaryContainer: blueSoft,
      onPrimaryContainer: blueDark,
      secondaryContainer: blueSoft,
      onSecondaryContainer: blueDark,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: text2,
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: surface,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surface,
      surfaceContainerHighest: field,
      outline: border,
      outlineVariant: divider,
      error: red,
    );
    const label = TextStyle(fontFamily: _font, fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 0);
    final base = ThemeData(useMaterial3: true, colorScheme: cs);
    final tt = base.textTheme
        .apply(bodyColor: text, displayColor: text)
        .copyWith(
          headlineMedium: const TextStyle(fontFamily: _font, fontSize: 24, fontWeight: FontWeight.w700, color: text),
          headlineSmall: const TextStyle(fontFamily: _font, fontSize: 22, fontWeight: FontWeight.w700, color: text),
          titleLarge: const TextStyle(fontFamily: _font, fontSize: 20, fontWeight: FontWeight.w700, color: text),
          titleMedium: const TextStyle(fontFamily: _font, fontSize: 16, fontWeight: FontWeight.w600, color: text),
          titleSmall: const TextStyle(fontFamily: _font, fontSize: 14, fontWeight: FontWeight.w600, color: text),
          bodyLarge: const TextStyle(fontFamily: _font, fontSize: 15, color: text),
          bodyMedium: const TextStyle(fontFamily: _font, fontSize: 14, color: text),
          bodySmall: const TextStyle(fontFamily: _font, fontSize: 12, color: text2),
          labelLarge: label,
        );
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      textTheme: tt,
      dividerColor: divider,
      splashFactory: InkSparkle.splashFactory,
      // Chuyển màn mượt: trượt nhẹ + hiện dần (motion.dart).
      pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: BsPageTransitionsBuilder()}),
      dividerTheme: const DividerThemeData(color: divider, thickness: 1, space: 1),
      appBarTheme: const AppBarTheme(
        backgroundColor: surface,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontFamily: _font, fontSize: 20, fontWeight: FontWeight.w700, color: text),
        iconTheme: IconThemeData(color: text),
        actionsIconTheme: IconThemeData(color: text),
        shape: Border(bottom: BorderSide(color: divider)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        indicatorColor: blueSoft,
        indicatorShape: const StadiumBorder(),
        height: 62,
        elevation: 0,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontFamily: _font,
            fontSize: 11.5,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w400,
            color: s.contains(WidgetState.selected) ? blue : text3,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(size: 22, color: s.contains(WidgetState.selected) ? blue : text3)),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.all(4),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: divider),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: text2,
        textColor: text,
        titleTextStyle: TextStyle(fontFamily: _font, fontSize: 15, fontWeight: FontWeight.w500, color: text),
        subtitleTextStyle: TextStyle(fontFamily: _font, fontSize: 13, color: text2),
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: blue,
          foregroundColor: Colors.white,
          disabledBackgroundColor: grayBtn,
          disabledForegroundColor: text3,
          minimumSize: const Size(64, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle: label,
          elevation: 0,
        ).copyWith(shape: PressBorder.button(btnShape), backgroundBuilder: pressContent),
      ),
      // Nút phụ kiểu Business Suite: nền xám, chữ đậm, không viền.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: grayBtn,
          foregroundColor: text,
          disabledForegroundColor: text3,
          side: BorderSide.none,
          minimumSize: const Size(64, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle: label,
        ).copyWith(shape: PressBorder.button(btnShape), backgroundBuilder: pressContent),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: grayBtn,
          foregroundColor: text,
          elevation: 0,
          minimumSize: const Size(64, 44),
          textStyle: label,
        ).copyWith(shape: PressBorder.button(btnShape), backgroundBuilder: pressContent),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: blue, textStyle: label.copyWith(fontSize: 14)).copyWith(shape: PressBorder.button(btnShape), backgroundBuilder: pressContent),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: text2).copyWith(backgroundBuilder: pressContent)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: blue,
        foregroundColor: Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        labelStyle: const TextStyle(fontFamily: _font, color: text2),
        hintStyle: const TextStyle(fontFamily: _font, color: text3),
        helperStyle: const TextStyle(fontFamily: _font, color: text2),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: border),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: blue, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: red),
        ),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: const WidgetStatePropertyAll(bg),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        constraints: const BoxConstraints(minHeight: 40, maxHeight: 40),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
        hintStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: _font, color: text3, fontSize: 15)),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: _font, color: text, fontSize: 15)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: grayBtn,
        selectedColor: blueSoft,
        disabledColor: field,
        side: BorderSide.none,
        shape: WidgetStateOutlinedBorder.resolveWith((s) => PressBorder(const StadiumBorder(), s.contains(WidgetState.pressed) ? 2 : 0)),
        labelStyle: const TextStyle(fontFamily: _font, fontSize: 13, fontWeight: FontWeight.w600, color: text),
        secondaryLabelStyle: const TextStyle(fontFamily: _font, fontSize: 13, fontWeight: FontWeight.w600, color: blue),
        checkmarkColor: blue,
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? blue : const Color(0xFFBCC0C4)),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: const BorderSide(color: text3, width: 1.5),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: blue,
        linearTrackColor: blueSoft,
        circularTrackColor: Colors.transparent,
        refreshBackgroundColor: surface,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        titleTextStyle: const TextStyle(fontFamily: _font, fontSize: 18, fontWeight: FontWeight.w700, color: text),
        contentTextStyle: const TextStyle(fontFamily: _font, fontSize: 15, color: text2),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
        dragHandleColor: Color(0xFFBCC0C4),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontFamily: _font, fontSize: 15, color: text),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: text,
        contentTextStyle: const TextStyle(fontFamily: _font, color: Colors.white, fontSize: 14),
        actionTextColor: const Color(0xFF7EB2FF),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      badgeTheme: const BadgeThemeData(backgroundColor: red, textColor: Colors.white),
      tabBarTheme: const TabBarThemeData(
        labelColor: blue,
        unselectedLabelColor: text2,
        indicatorColor: blue,
        dividerColor: divider,
        labelStyle: TextStyle(fontFamily: _font, fontSize: 14, fontWeight: FontWeight.w600),
      ),
      expansionTileTheme: const ExpansionTileThemeData(shape: Border(), collapsedShape: Border(), iconColor: text2, collapsedIconColor: text2, textColor: text),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: blueSoft,
          selectedForegroundColor: blue,
          side: const BorderSide(color: border),
          shape: btnShape,
        ),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        textStyle: TextStyle(fontFamily: _font, fontSize: 15, color: text),
      ),
    );
  }
}

/// Tiêu đề nhóm nhỏ phía trên một khối (chữ xám đậm, như "Công cụ", "Tài khoản").
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Bs.text),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Khối trắng bo góc chứa một nhóm dòng; các dòng ngăn bằng đường mảnh thụt lề.
class BsGroup extends StatelessWidget {
  const BsGroup({super.key, required this.children, this.padding, this.margin = const EdgeInsets.symmetric(horizontal: 12)});
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry margin;
  @override
  Widget build(BuildContext context) => Container(
    margin: margin,
    padding: padding,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Bs.surface,
      borderRadius: Bs.radius,
      border: Border.all(color: Bs.divider),
    ),
    child: Material(
      type: MaterialType.transparency,
      // Khối đổi cao (đang tải → danh sách) thì giãn mượt thay vì nhảy cả trang.
      child: AnimatedSize(
        duration: Motion.off(context) ? Duration.zero : Motion.normal,
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0 && padding == null) const Divider(indent: 16, endIndent: 0), children[i]],
          ],
        ),
      ),
    ),
  );
}

/// Biểu tượng trong ô vuông bo góc có nền nhạt (danh sách công cụ, cài đặt).
class BsIcon extends StatelessWidget {
  const BsIcon(this.icon, {super.key, this.color = Bs.blue, this.size = 36});
  final IconData icon;
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
    child: Icon(icon, size: size * .56, color: color),
  );
}

/// Nhãn nhỏ dạng viên thuốc: trạng thái (xanh lá/đỏ/cam) hoặc nhãn khách (xanh dương).
class BsTag extends StatelessWidget {
  const BsTag(this.text, {super.key, this.color = Bs.blue, this.bg});
  final String text;
  final Color color;
  final Color? bg;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: bg ?? color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
    ),
  );
}

/// Dòng cảnh báo có nền nhạt (lỗi tải, thiếu quyền…).
Widget errorBanner(String text, {Color color = Bs.amber, EdgeInsetsGeometry margin = const EdgeInsets.fromLTRB(12, 8, 12, 0)}) => Container(
  margin: margin,
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  decoration: BoxDecoration(color: color == Bs.red ? Bs.redSoft : Bs.amberSoft, borderRadius: Bs.radius),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(color == Bs.red ? Icons.error_outline : Icons.warning_amber_rounded, size: 18, color: color),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text, style: const TextStyle(fontSize: 13, color: Bs.text)),
      ),
    ],
  ),
);

/// Nút lọc có màu riêng: chưa chọn = chấm màu trên nền trắng, đang chọn = nền đặc màu đó, chữ trắng.
Widget colorChip(String label, Color color, bool selected, VoidCallback onTap) => Pressable(
  scale: .94,
  child: AnimatedContainer(
  duration: Motion.fast,
  curve: Motion.curve,
  decoration: ShapeDecoration(
    color: selected ? color : Bs.surface,
    shape: StadiumBorder(side: BorderSide(color: selected ? color : Bs.divider)),
    shadows: selected ? [BoxShadow(color: color.withValues(alpha: .28), blurRadius: 8, offset: const Offset(0, 2))] : const [],
  ),
  child: Material(
    type: MaterialType.transparency,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: selected ? Colors.white : color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: selected ? Colors.white : Bs.text),
            ),
          ],
        ),
      ),
    ),
  ),
  ),
);

/// Danh sách cuộn dựng từng hàng khi sắp cuộn tới (ListView.builder), thay cho ListView(children: …) dựng hết một lượt.
/// Mỗi hàng là một hàm dựng: danh sách dài (bài, bình luận, đơn) mở nhanh, đỡ tốn bộ nhớ, ảnh chỉ tải khi hiện ra.
class LazyListView extends StatelessWidget {
  const LazyListView(this.rows, {super.key, this.padding, this.physics});
  final List<Widget Function()> rows;
  final EdgeInsetsGeometry? padding;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) =>
      ListView.builder(padding: padding, physics: physics, itemCount: rows.length, itemBuilder: (_, i) => rows[i]());
}

/// Ô tìm trong danh sách đang hiện, có nút xoá chữ.
Widget searchBox(TextEditingController box, String hint, VoidCallback onChanged) => Padding(
  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
  child: TextField(
    controller: box,
    onChanged: (_) => onChanged(),
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      isDense: true,
      prefixIcon: const Icon(Icons.search, size: 20),
      hintText: hint,
      suffixIcon: box.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Xoá chữ tìm',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () {
                box.clear();
                onChanged();
              },
            ),
    ),
  ),
);

/// Nút Chép và Dán cuối ô nhập link / UID (đặt vào suffixIcon). Dán thay cả ô; [many] = ô nhiều link: thêm xuống dòng mới.
/// Kết quả hiện ngay trên nút, vì SnackBar bị bảng trượt che mất.
class CopyPaste extends StatefulWidget {
  const CopyPaste(this.box, {super.key, required this.onChanged, this.many = false});
  final TextEditingController box;
  final ValueChanged<String> onChanged;
  final bool many;
  @override
  State<CopyPaste> createState() => _CopyPasteState();
}

class _CopyPasteState extends State<CopyPaste> {
  var copied = false, nothing = false; // vừa chép xong / bộ nhớ tạm không có chữ

  Future<void> _flash({bool copy = false}) async {
    if (!mounted) return;
    setState(() {
      copied = copy;
      nothing = !copy;
    });
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted) setState(() => copied = nothing = false);
  }

  Future<void> _copy() async {
    final t = widget.box.text.trim();
    if (t.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: t));
    await _flash(copy: true);
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted) return;
    if (t.isEmpty) return _flash();
    final old = widget.box.text.trimRight(), v = widget.many && old.isNotEmpty ? '$old\n$t' : t;
    widget.box.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Chép',
        visualDensity: VisualDensity.compact,
        icon: Icon(copied ? Icons.check : Icons.copy, size: 20, color: copied ? Bs.green : Bs.blue),
        onPressed: _copy,
      ),
      IconButton(
        tooltip: nothing ? 'Chưa chép gì để dán' : 'Dán',
        visualDensity: VisualDensity.compact,
        icon: Icon(nothing ? Icons.content_paste_off : Icons.content_paste, size: 20, color: nothing ? Bs.red : Bs.blue),
        onPressed: _paste,
      ),
    ],
  );
}
