import 'package:flutter/material.dart';

import 'theme.dart';

/// Một việc chạy hàng loạt (hẹn bài, tạo đơn, gửi tin…) ghim trên đầu mọi màn hình tới khi bấm ✕, như App.task trên PC.
/// Đóng thanh chỉ ẩn thanh, việc vẫn chạy.
class AppTask {
  static final list = ValueNotifier<List<AppTask>>(const []);
  static AppTask? find(String key) => list.value.where((t) => t.key == key).firstOrNull;

  final String key, title;
  int total, ok = 0, fail = 0, skip = 0;
  String note = 'Đang chạy…';
  bool ended = false;
  VoidCallback? onOpen, onStop;

  /// [key] trùng: lần chạy mới thay thanh cũ.
  AppTask(this.key, this.title, this.total, {this.onOpen, this.onStop}) {
    list.value = [...list.value.where((t) => t.key != key), this];
  }

  int get done => ok + fail + skip;

  void _paint() => list.value = [...list.value];

  void update({int? ok, int? fail, int? skip, int? total, String? note}) {
    this.ok = ok ?? this.ok;
    this.fail = fail ?? this.fail;
    this.skip = skip ?? this.skip;
    this.total = total ?? this.total;
    this.note = note ?? this.note;
    _paint();
  }

  void end([String? text]) {
    ended = true;
    onStop = null;
    note = text ?? (done < total ? 'Đã dừng giữa chừng' : 'Đã xong');
    _paint();
  }

  void stop() {
    onStop?.call();
    onStop = null;
    _paint();
  }

  void close() => list.value = [...list.value.where((t) => t != this)];
}

/// Bọc cả app (MaterialApp.builder): có việc đang chạy thì chừa chỗ cho thanh ở trên, không che màn hình bên dưới.
class TaskDock extends StatelessWidget {
  final Widget child;
  const TaskDock({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: AppTask.list,
    child: child,
    builder: (context, tasks, child) => Column(
      children: [
        if (tasks.isNotEmpty)
          Material(
            key: const ValueKey('dock'),
            color: Bs.surface,
            child: SafeArea(
              bottom: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .3),
                child: SingleChildScrollView(child: Column(children: [for (final t in tasks) _row(t)])),
              ),
            ),
          ),
        Expanded(
          key: const ValueKey('app'), // giữ nguyên các màn đang mở khi thanh hiện / ẩn
          child: MediaQuery.removePadding(context: context, removeTop: tasks.isNotEmpty, child: child!),
        ),
      ],
    ),
  );

  // Thanh nằm ngoài Navigator (không có Overlay) nên không dùng tooltip.
  Widget _row(AppTask t) {
    final bad = t.ended && (t.fail > 0 || t.done < t.total);
    final color = !t.ended
        ? Bs.blue
        : bad
        ? Bs.red
        : Bs.green;
    return Column(
      key: ObjectKey(t),
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: t.onOpen,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                  child: Row(
                    children: [
                      Icon(
                        !t.ended
                            ? Icons.hourglass_top_rounded
                            : bad
                            ? Icons.error_rounded
                            : Icons.check_circle_rounded,
                        color: color,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${t.title} · ${t.done}/${t.total}${t.fail > 0 ? ' · ${t.fail} lỗi' : ''}${t.skip > 0 ? ' · bỏ qua ${t.skip}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              t.note,
                              maxLines: t.ended ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: bad ? Bs.red : Bs.text2),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (t.onStop != null) TextButton(onPressed: t.stop, child: const Text('Dừng')),
            IconButton(onPressed: t.close, icon: const Icon(Icons.close, size: 20, semanticLabel: 'Đóng thanh tiến trình')),
          ],
        ),
        LinearProgressIndicator(value: t.total == 0 ? 0 : (t.done / t.total).clamp(0, 1).toDouble(), minHeight: 3, color: color, backgroundColor: Bs.divider),
      ],
    );
  }
}
