import 'package:flutter/material.dart';

import 'api.dart';
import 'cloud.dart';

/// Nhãn + ghi chú khách (phần 'crmApp' trong kho đồng bộ, khoá = crmKey).
class Crm {
  final List<String> labels;
  final String note;
  Crm(this.labels, this.note);

  static Crm of(Conversation c) {
    final v = Cloud.part('crmApp')[crmKey(c.page.id, c.customerName)];
    if (v is! Map) return Crm(const [], '');
    return Crm([for (final l in v['labels'] as List? ?? const []) '$l'], '${v['note'] ?? ''}');
  }

  /// Mọi nhãn đã dùng, để gợi ý.
  static List<String> all() => {
    for (final v in Cloud.part('crmApp').values)
      if (v is Map)
        for (final l in v['labels'] as List? ?? const []) '$l',
  }.toList()..sort();

  static Future<void> save(Conversation c, Crm x) => Cloud.saveMap('crmApp', {
    crmKey(c.page.id, c.customerName): {'labels': x.labels, 'note': x.note},
  });
}

/// Bảng sửa nhãn + ghi chú. Trả về true khi đã lưu.
Future<bool> editCrm(BuildContext context, Conversation c) async {
  final cur = Crm.of(c);
  final labels = [...cur.labels];
  final note = TextEditingController(text: cur.note);
  final add = TextEditingController();
  final suggestions = {...Crm.all(), 'Đã mua', 'Khách quen', 'Chờ chuyển khoản', 'Bom hàng'}.toList();
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nhãn & ghi chú · ${c.customerName}', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final l in suggestions)
                  FilterChip(label: Text(l), selected: labels.contains(l), onSelected: (v) => set(() => v ? labels.add(l) : labels.remove(l))),
              ],
            ),
            TextField(
              controller: add,
              decoration: const InputDecoration(hintText: 'Thêm nhãn mới…'),
              onSubmitted: (v) => set(() {
                final t = v.trim();
                if (t.isNotEmpty && !labels.contains(t)) {
                  labels.add(t);
                  suggestions.add(t);
                }
                add.clear();
              }),
            ),
            TextField(
              controller: note,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'Ghi chú'),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lưu')),
            ),
          ],
        ),
      ),
    ),
  );
  if (ok != true) return false;
  await Crm.save(c, Crm(labels, note.text.trim()));
  return true;
}
