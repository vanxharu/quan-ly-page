import 'package:flutter/material.dart';

import 'api.dart';
import 'cloud.dart';
import 'inbox.dart';
import 'main.dart';

/// Nhãn + ghi chú khách, dùng chung với PC (phần 'crm' trong kho = metaCrmV1 trên PC, mỗi khách một mục id = crmKey).
class Crm {
  final List<String> labels;
  final List<Map> notes; // [{text, at}] như PC
  final Map raw;
  Crm(this.labels, this.notes, [this.raw = const {}]);

  static Object? _src;
  static Map<String, Map> _by = {};
  static Map<String, Map> get _all {
    if (!identical(_src, Cloud.data)) {
      _src = Cloud.data;
      _by = {
        // bản 1.0.12 lưu riêng 'crmApp' (ghi chú là chuỗi) → vẫn đọc được
        for (final e in Cloud.part('crmApp').entries)
          if (e.value is Map)
            '${e.key}': {
              'labels': e.value['labels'],
              'notes': '${e.value['note'] ?? ''}'.isEmpty
                  ? []
                  : [
                      {'text': e.value['note'], 'at': e.value['at']},
                    ],
            },
        for (final x in Cloud.items('crm')) '${x['id']}': x,
      };
    }
    return _by;
  }

  static Crm of(Conversation c) {
    final v = _all[crmKey(c.page.id, c.customerName)] ?? const {};
    return Crm([for (final l in v['labels'] as List? ?? const []) '$l'], (v['notes'] as List? ?? const []).whereType<Map>().toList(), v);
  }

  /// Mọi nhãn đã dùng, để gợi ý.
  static List<String> all() => {
    for (final v in _all.values)
      for (final l in v['labels'] as List? ?? const []) '$l',
  }.toList()..sort();

  static Future<void> save(Conversation c, Crm x) {
    final old = Crm.of(c).labels;
    final manual = {...(x.raw['manualLabels'] as List? ?? const []).map((l) => '$l'), ...x.labels.where((l) => !old.contains(l))};
    // Như PC: nhãn bỏ đi thì ghi vào noAuto để PC không tự gắn lại; gắn lại tay thì bỏ khỏi noAuto.
    final noAuto = {...(x.raw['noAuto'] as List? ?? const []).map((l) => '$l'), ...old.where((l) => !x.labels.contains(l))}..removeAll(x.labels);
    return Cloud.saveList(
      'crm',
      upsert: [
        {
          ...x.raw,
          'id': crmKey(c.page.id, c.customerName),
          'pageId': c.page.id,
          'pageName': c.page.name,
          'name': c.customerName,
          'psid': c.customerId,
          'labels': x.labels,
          'manualLabels': manual.where(x.labels.contains).toList(),
          'noAuto': noAuto.toList(),
          'notes': x.notes,
          'readAt': now(),
        },
      ],
    );
  }
}

/// Bảng sửa nhãn + ghi chú. Trả về true khi đã lưu.
Future<bool> editCrm(BuildContext context, Conversation c) async {
  // Tải kho mới nhất trước: kho chưa tải được thì lưu sẽ ghi đè nhãn/ghi chú cũ của khách.
  final m = ScaffoldMessenger.of(context);
  final wait = m.showSnackBar(const SnackBar(content: Text('Đang tải nhãn & ghi chú…'), duration: Duration(minutes: 3)));
  try {
    await Cloud.load(session.token!);
  } finally {
    wait.close();
  }
  if (!context.mounted) return false;
  final cur = Crm.of(c);
  final labels = [...cur.labels];
  final note = TextEditingController();
  final notes = [...cur.notes];
  final add = TextEditingController();
  final suggestions = {...Crm.all(), 'Đã mua', 'Khách quen', 'Chờ chuyển khoản', 'Bom hàng'}.toList();
  // Lưu lỗi: mở lại bảng với chữ đang gõ (không mất ghi chú).
  while (true) {
    if (!context.mounted) return false;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: SingleChildScrollView(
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
                // Ghi chú đã có (PC hoặc app): chỉ xem, xoá được từng cái.
                for (final n in notes)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${n['text'] ?? ''}'),
                    subtitle: n['at'] is num ? Text(ago(DateTime.fromMillisecondsSinceEpoch((n['at'] as num).toInt()))) : null,
                    trailing: IconButton(tooltip: 'Xoá ghi chú', icon: const Icon(Icons.delete_outline), onPressed: () => set(() => notes.remove(n))),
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
      ),
    );
    if (ok != true) return false;
    // Nhãn gõ dở chưa bấm Enter vẫn được lưu.
    final t = add.text.trim();
    if (t.isNotEmpty && !labels.contains(t)) labels.add(t);
    if (t.isNotEmpty && !suggestions.contains(t)) suggestions.add(t);
    add.clear();
    final all = [
      ...notes,
      if (note.text.trim().isNotEmpty) {'text': note.text.trim(), 'at': now()},
    ];
    try {
      await Crm.save(c, Crm(labels, all, cur.raw));
      return true;
    } catch (e) {
      if (!context.mounted) return false;
      m.showSnackBar(SnackBar(content: Text('Chưa lưu được: $e')));
    }
  }
}
