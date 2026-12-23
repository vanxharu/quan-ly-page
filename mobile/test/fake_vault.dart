// Kho giả ghi như máy chủ thật (fb-admin vault_set): danh sách { items, gone } thì gộp theo id, phần khác thì thay cả phần.
import 'dart:convert';

import 'package:quanlypage/cloud.dart';

void applyParts(Map store, Object? parts) {
  bool isList(Object? v) => v is Map && v['items'] is List && v['gone'] is Map;
  (jsonDecode(jsonEncode(parts)) as Map).forEach((k, p) {
    final cur = store[k];
    store['$k'] = isList(p['value']) && cur is Map && isList(cur['value'])
        ? {
            'at': [p['at'] as num, (cur['at'] as num) + 1].reduce((a, b) => a > b ? a : b),
            'value': mergeList(p['value'] as Map, cur['value'] as Map),
          }
        : p;
  });
}
