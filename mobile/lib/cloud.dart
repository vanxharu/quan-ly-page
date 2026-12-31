// Dữ liệu dùng chung với bản PC qua kho theo tài khoản Facebook (fb-admin vault_get / vault_set):
// báo giá dịch vụ (quotes), đơn hàng (orders), cài đặt dịch vụ (svc: tài khoản ngân hàng…), nhãn/ghi chú khách (crmApp).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

int now() => DateTime.now().millisecondsSinceEpoch;
/// Số trong dữ liệu đồng bộ (bản PC / bản cũ có thể ghi dạng chuỗi "1700…" hoặc rác): không ép kiểu `as num`.
num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
num _stamp(Map x) => _num(x['updatedAt'] ?? x['at']);

/// Khách đã xoá khỏi danh sách (trên PC) mà sau đó được gắn nhãn / ghi chú tay lại thì sống lại (id khách có dấu |); đơn, báo giá đã xoá thì không.
bool _revived(Map x, num t) =>
    '${x['id']}'.contains('|') &&
    _stamp(x) > t &&
    ([x['manualLabels'], x['notes']].any((l) => l is List && l.isNotEmpty) || [x['stage'], x['orderStatus']].any((v) => '${v ?? ''}'.isNotEmpty));

/// Gộp hai bản danh sách như web (js/vault.js mergeList): theo id, bản sửa sau thắng; id trong "gone" (đã xoá) bị bỏ.
Map<String, dynamic> mergeList(Map? a, Map? b) {
  final gone = <String, num>{};
  for (final g in [a?['gone'], b?['gone']]) {
    if (g is Map) g.forEach((k, v) => gone['$k'] = max(gone['$k'] ?? 0, _num(v)));
  }
  final by = <String, Map>{};
  List items(Map? m) => m?['items'] is List ? m!['items'] as List : const [];
  for (final x in [...items(a), ...items(b)].whereType<Map>()) {
    final id = '${x['id'] ?? ''}';
    if (id.isEmpty || gone[id] != null && !_revived(x, gone[id]!)) continue;
    final c = by[id];
    if (c == null || _stamp(x) > _stamp(c)) by[id] = x;
  }
  return {'items': by.values.toList(), 'gone': gone};
}

/// Gộp tin mẫu của hai bên theo từng mẫu, như [mergeList]: bản sửa sau thắng, mẫu đã xoá không quay lại. [change] = { items, gone }.
/// Phần 'tpl' giữ dạng { templates, categories, tags } (máy chủ và PC đọc thẳng), thêm "gone" = mẫu đã xoá.
Map<String, dynamic> mergeTpl(Map tpl, Map change) {
  final m = mergeList({'items': tpl['templates'], 'gone': tpl['gone']}, change);
  return {...tpl, 'templates': m['items'], 'gone': m['gone']};
}

class Cloud {
  // Kho có cả ảnh tin mẫu (vài MB): mạng yếu cần lâu hơn 20 giây.
  static const vaultTimeout = Duration(seconds: 120);
  static Map data = {};
  static String? token;

  static Future<void>? _loading;

  /// Thế hệ phiên: tăng mỗi lần đăng xuất (clearCache). Lần tải / ghi bắt đầu ở thế hệ cũ mà xong sau đăng xuất
  /// thì bỏ kết quả, không ghi lại kho (dữ liệu khách) của tài khoản cũ vào bộ nhớ hay file.
  static int _gen = 0;
  static int get session => _gen;

  /// Tải kho: giữ bản sao trên máy, chỉ hỏi máy chủ phần nào đổi (kho có ảnh tin mẫu vài MB). Gọi trùng lúc thì dùng chung một lần tải.
  static Future<void> load(String userToken) {
    if (_loading != null) return _loading!;
    late final Future<void> f;
    f = _load(userToken, _gen).whenComplete(() {
      if (identical(_loading, f)) _loading = null;
    });
    return _loading = f;
  }

  /// Chỉ đọc bản lưu trên máy, không hỏi máy chủ bot (việc nền không tốn dung lượng Supabase, chạy được cả khi máy chủ khoá).
  static Future<void> loadLocal(String userToken) => _local(userToken, _gen);

  static Future<void> _local(String userToken, int gen) async {
    if (token != userToken) data = {};
    token = userToken;
    if (data.isEmpty) {
      final cached = await _readCache(userToken);
      if (gen != _gen) return;
      data = cached;
    }
    final id = await _uidOf(userToken).catchError((_) => '');
    if (gen != _gen) return;
    uid = id;
    final p = await SharedPreferences.getInstance();
    if (gen != _gen) return;
    bank = id.isEmpty ? {} : jsonDecode(p.getString('$_bankKey:$id') ?? '{}') as Map;
    _copyBank();
    ownerUnknown = id.isEmpty && p.getKeys().any((k) => k.startsWith('$waitKey:') || (k.startsWith('orderUnsaved:') && '${p.get(k)}'.contains('"_uid":')));
    // Đọc lại mỗi lần tải: luồng nhận chuyển khoản chạy ở isolate khác, phải thấy đơn màn chính vừa giữ trên máy.
    final wait = await _readWait().catchError((_) => _wait);
    if (gen != _gen) return;
    _wait = wait;
    uidWait = jsonDecode(p.getString('$_uidWaitKey:$id') ?? '{}') as Map;
    data = _withWait(data);
  }

  static Future<void> _load(String userToken, int gen) async {
    await _local(userToken, gen);
    if (gen != _gen) return;
    final r = await server('vault_get', {'userToken': userToken, 'have': _have()}, timeout: vaultTimeout);
    _merge(r['data'] as Map? ?? {}, userToken, gen);
    if (gen == _gen) _copyBank();
    if (_wait.isNotEmpty) _serial(_sendWait).ignore(); // máy chủ đã mở lại
    if (gen == _gen && uidWait.isNotEmpty) _sendUidWait().ignore();
  }

  /// Máy chủ Baostar cần / không cần UID (svc.uidServers) vừa đánh dấu mà chưa lưu chung được { mã máy chủ: true/false }: dùng ngay trên máy
  /// này (kể cả khi máy chủ khoá), lần tải sau gửi lên.
  static Map uidWait = {};
  static const _uidWaitKey = 'uidServersWait';
  static bool _uidSending = false;

  static Future<void> _putUidWait(Map m) async {
    final id = uid, p = await SharedPreferences.getInstance();
    if (!await (m.isEmpty ? p.remove('$_uidWaitKey:$id') : p.setString('$_uidWaitKey:$id', jsonEncode(m)))) throw ApiError('Không ghi được vào bộ nhớ máy');
    if (id == uid) uidWait = m;
  }

  static Future<void> saveUidServers(Map<String, bool> m) async {
    if (uid.isEmpty && token != null) await load(token!).catchError((_) {});
    await _putUidWait({...uidWait, ...m});
    await _sendUidWait().catchError((_) {}); // khoá / rớt mạng: đã giữ trên máy
  }

  static Future<void> _sendUidWait() async {
    if (_uidSending || uidWait.isEmpty) return;
    _uidSending = true; // updatePart tải kho, tải xong lại gọi hàm này
    final sent = uidWait, gen = _gen;
    try {
      await updatePart('svc', (cur) => {
        ...cur,
        'uidServers': {...?(cur['uidServers'] as Map?), ...sent},
      });
      if (gen == _gen) await _putUidWait({for (final e in uidWait.entries) if (sent[e.key] != e.value) e.key: e.value});
    } finally {
      _uidSending = false;
    }
  }

  // ── Máy chủ bị khoá (402): thay đổi của danh sách (báo giá, đơn, nhãn khách) và tin mẫu giữ trên máy, mở lại thì gửi ──

  /// Mã người dùng Facebook của phiên này, '' = chưa hỏi được. Phần giữ trên máy ghi kèm mã này: đăng nhập tài khoản khác thì nằm yên chờ
  /// đúng chủ, không gửi vào kho của người mới.
  static String uid = '';
  static const _uidKey = 'vaultUid'; // 'mã băm token|uid': mỗi token chỉ hỏi Facebook một lần

  static Future<String> _uidOf(String userToken) async {
    final p = await SharedPreferences.getInstance(), tag = '${userToken.hashCode.toRadixString(16)}|', had = p.getString(_uidKey) ?? '';
    if (had.startsWith(tag)) return had.substring(tag.length);
    final id = '${(await fbGet('/me', userToken, {'fields': 'id'}))['id'] ?? ''}';
    if (id.isNotEmpty) await p.setString(_uidKey, '$tag$id');
    return id;
  }

  /// Tài khoản nhận tiền nhập trên điện thoại { bin, acc, holder }: dùng khi kho chưa có (máy chủ khoá, đăng nhập lại). Giữ theo uid, đăng xuất
  /// không mất; người khác đăng nhập máy này không dùng nhầm. Kho có tài khoản của máy tính thì bản đó được dùng (xem [invoice]).
  static Map bank = {};

  /// Chép tài khoản cài trên máy tính sang [bank]: đăng nhập lại đúng lúc máy chủ khoá thì kho trên máy đã xoá, báo giá vẫn có mã QR.
  static void _copyBank() {
    final v = part('svc')['invoice'];
    if (uid.isEmpty || v is! Map || '${v['bin'] ?? ''}'.isEmpty || '${v['acc'] ?? ''}'.isEmpty) return;
    final b = {for (final k in const ['bin', 'acc', 'holder']) k: '${v[k] ?? ''}'};
    if (jsonEncode(b) != jsonEncode(bank)) saveBank(b).ignore();
  }

  static const _bankKey = 'bankInfo';
  static Future<void> saveBank(Map b) async {
    if (uid.isEmpty && token != null) await load(token!).catchError((_) {});
    final id = uid;
    if (id.isEmpty) throw ApiError('Chưa hỏi được Facebook đây là tài khoản nào nên chưa lưu được. Có mạng rồi bấm lại');
    if (!await (await SharedPreferences.getInstance()).setString('$_bankKey:$id', jsonEncode(b))) throw ApiError('Không ghi được vào bộ nhớ máy');
    if (id == uid) bank = b;
  }

  /// Chưa hỏi được uid mà máy còn giữ đơn đã ghi chủ: không biết có phải của tài khoản này, danh sách đơn có thể đang thiếu.
  static bool ownerUnknown = false;
  static const ownerMsg = 'Máy này còn giữ đơn chưa đồng bộ nhưng chưa hỏi được Facebook đó là đơn của tài khoản nào, nên danh sách có thể đang thiếu đơn. Chưa tạo đơn được: có mạng rồi kéo xuống để tải lại';

  /// Gọi trước khi tạo đơn: hỏi lại chủ một lần, vẫn chưa rõ thì chặn (không tạo trùng đơn đang giữ mà màn hình không thấy).
  static Future<void> needOwner() async {
    if (ownerUnknown) await load(token!).catchError((_) {});
    if (ownerUnknown) throw ApiError(ownerMsg);
  }

  /// Chưa rõ chủ (bản app cũ, hoặc chưa hỏi được uid). Đã rõ chủ thì khoá là 'vaultWait:<uid>'.
  static const waitKey = 'vaultWait';
  static String get _myWaitKey => uid.isEmpty ? waitKey : '$waitKey:$uid';

  /// Phần chưa gửi: { tên danh sách: { items, gone, mine } }; mine = id lập lúc máy chủ khoá (máy khác chưa từng thấy).
  static Map _wait = {};
  static bool get hasWaiting => _wait.isNotEmpty;
  /// Số mục (thêm / sửa / xoá) của danh sách [k] còn giữ trên máy.
  static int waiting(String k) => {for (final x in _wait[k]?['items'] as List? ?? const []) '${x['id']}', ...?(_wait[k]?['gone'] as Map?)?.keys}.length;
  static bool isMine(String k, Object? id) => (_wait[k]?['mine'] as List? ?? const []).contains('$id');

  static Future<Map> _readWait() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final key = _myWaitKey, mine = jsonDecode(p.getString(key) ?? '{}') as Map, raw = p.getString(waitKey);
    if (key == waitKey || raw == null) return mine;
    // Phần cũ chưa ghi chủ: nhận về tài khoản đang đăng nhập.
    final old = jsonDecode(raw) as Map;
    final all = {
      ...mine,
      for (final e in old.entries)
        e.key: {
          ...mergeList(mine[e.key] as Map?, e.value as Map),
          'mine': {...?(mine[e.key] as Map?)?['mine'] as List?, ...?(e.value as Map)['mine'] as List?}.toList(),
        },
    };
    if (await p.setString(key, jsonEncode(all))) await p.remove(waitKey);
    return all;
  }

  static Future<void> _writeWait(Map w) async {
    final key = _myWaitKey, s = jsonEncode(w); // lấy khoá trước khi chờ: đăng xuất giữa chừng vẫn ghi đúng chủ
    final p = await SharedPreferences.getInstance();
    if (!await (w.isEmpty ? p.remove(key) : p.setString(key, s))) throw ApiError('Không ghi được vào bộ nhớ máy');
    if (key == _myWaitKey) _wait = jsonDecode(s) as Map; // bản riêng: nơi gọi còn sửa tiếp báo giá đang giữ
  }

  /// Kho [d] kèm phần chưa gửi. Giữ nguyên mốc "at" của máy chủ để lần tải sau vẫn nhận đúng phần đổi.
  static Map _withWait(Map d) {
    if (_seed.isNotEmpty && _noTpl(d)) {
      d = {...d, 'tpl': {'at': null, 'value': {for (final k in const ['templates', 'categories', 'tags']) k: _seed[k] ?? const []}}};
    }
    return _wait.isEmpty
      ? d
      : {
          ...d,
          for (final e in _wait.entries)
            e.key: {
              'at': (d[e.key] as Map?)?['at'],
              if (e.key == 'tpl') 'value': mergeTpl((d['tpl'] as Map?)?['value'] as Map? ?? {}, e.value as Map) else
              // Máy chủ chưa có danh sách dạng gộp được: bỏ "gone" để lần lưu sau vẫn gửi đủ cả danh sách.
              'value': mergeList((d[e.key] as Map?)?['value'] as Map?, e.value as Map)..removeWhere((k, _) => k == 'gone' && !_isList((d[e.key] as Map?)?['value'] as Map? ?? {})),
            },
        };
  }

  /// Mẫu dùng tạm khi máy chủ khoá mà máy này chưa từng nhận được mẫu: bộ có sẵn của bản web.
  /// Chỉ để xem / gửi, không đưa vào phần chờ gửi: máy chủ mở lại thì bộ trên máy tính thay vào, không nhân đôi, không sống lại mẫu đã xoá.
  static Map _seed = {};

  /// Kho [d] chưa có mẫu nào từ máy chủ (mẫu tạm có "at" null).
  static bool _noTpl(Map d) {
    final t = d['tpl'] as Map?, v = t?['value'] as Map?;
    return t?['at'] == null || ((v?['templates'] as List?) ?? const []).isEmpty && ((v?['gone'] as Map?) ?? const {}).isEmpty;
  }

  static Future<void> seedTemplates() async {
    if (_seed.isNotEmpty || !_noTpl(data)) return;
    final gen = _gen, f = File('${(await getApplicationSupportDirectory()).path}/vault_mau.json'); // tên vault_: đăng xuất là xoá
    var raw = await f.exists() ? await f.readAsString() : '';
    final had = raw.isNotEmpty;
    if (!had) {
      final r = await client.get(Uri.parse('https://vanxharu.github.io/quan-ly-page/data/default-templates.json')).timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) throw ApiError('Chưa tải được bộ mẫu có sẵn (HTTP ${r.statusCode})');
      raw = utf8.decode(r.bodyBytes);
    }
    final got = await decodeJson(raw) as Map;
    if (gen != _gen) return; // vừa đăng xuất
    if (!had) await (await File('${f.path}.tmp').writeAsString(raw, flush: true)).rename(f.path); // tắt app giữa chừng không để lại tệp hỏng
    _seed = got;
    data = _withWait(data);
  }

  /// Thử gửi phần còn giữ trên máy. true = không còn gì chưa gửi.
  static Future<bool> flushWaiting() async {
    if (hasWaiting && token != null) {
      await load(token!).catchError((_) {});
      await _serial(() async {}).catchError((_) {}); // chờ lượt gửi bù vừa xếp hàng
    }
    return !hasWaiting;
  }

  static Future<void> _keep(String k, List<Map> upsert, List<String> remove, int gen) async {
    if (k == 'quotes' && upsert.any((q) => _num(q['scheduleAt']) > now())) {
      throw ApiError('Máy chủ đang bị khoá nên không tự lên đơn theo giờ hẹn được. Bỏ giờ hẹn, tới giờ bấm Tạo đơn');
    }
    final w = await _readWait(), known = {for (final x in items(k)) '${x['id']}'};
    if (gen != _gen) throw _left;
    _stampNew(k, upsert);
    final t = now();
    await _writeWait({
      ...w,
      k: {
        ...mergeList(w[k] as Map?, {
          'items': upsert,
          'gone': {for (final id in remove) id: t},
        }),
        'mine': [
          ...?(w[k] as Map?)?['mine'] as List?,
          for (final x in upsert)
            if (!known.contains('${x['id']}')) '${x['id']}',
        ],
      },
    });
    data = _withWait(data);
  }

  /// Gửi phần giữ trên máy, giữ nguyên mốc sửa: máy khác sửa sau thì bản kia thắng, id đã xoá thì máy kia cũng xoá.
  static Future<void> _sendWait() async {
    final gen = _gen;
    for (final k in [..._wait.keys]) {
      final sent = _wait[k];
      if (sent == null) continue;
      final mine = {'items': sent['items'], 'gone': sent['gone']};
      await _set('$k', k == 'tpl' ? mergeTpl(part('tpl'), mine) : _isList(part('$k')) ? mine : mergeList(part('$k'), mine), gen);
      if (gen != _gen) return;
      // Đọc lại: luồng nhận chuyển khoản (isolate khác) có thể vừa giữ thêm đơn trong lúc gửi, phần đó để lần sau gửi, không xoá.
      final left = await _readWait();
      if (gen != _gen) return;
      if (jsonEncode(left[k]) == jsonEncode(sent)) left.remove(k);
      await _writeWait(left);
    }
  }

  static Map<String, dynamic> _have() => {
    for (final e in data.entries)
      if (e.value is Map) '${e.key}': (e.value as Map)['at'],
  };

  static void _merge(Map changed, String userToken, int gen) {
    if (changed.isEmpty || gen != _gen) return;
    // Lần tải bắt đầu trước một lần lưu mà về sau: không đè bản mới vừa lưu bằng bản cũ hơn (so mốc "at" của từng phần).
    num at(Object? v) => v is Map ? _num(v['at']) : 0;
    data = {
      ...data,
      for (final e in changed.entries)
        if (at(e.value) >= at(data[e.key])) e.key: e.value,
    };
    data = _withWait(data);
    _writeCache(userToken, gen);
  }

  static Future<File> _cacheFile(String userToken) async =>
      File('${(await getApplicationSupportDirectory()).path}/vault_${userToken.hashCode.toRadixString(16)}.json');

  static Future<Map> _readCache(String userToken) async {
    try {
      final raw = await (await _cacheFile(userToken)).readAsString();
      // Kho có ảnh tin mẫu vài MB: giải mã ở luồng phụ để màn hình không khựng lúc mở app.
      return await decodeJson(raw) as Map;
    } catch (_) {
      return {};
    }
  }

  // Ghi lần lượt: mã hoá ở luồng phụ có thể xong lệch thứ tự, bản cũ không được đè bản mới.
  static Future<void> _writing = Future.value();
  static Future<void> _writeCache(String userToken, int gen) {
    final d = data;
    return _writing = _writing.then((_) async {
      if (gen != _gen) return; // đã đăng xuất trong lúc chờ lượt ghi
      try {
        // Ghi file tạm rồi đổi tên: app bị tắt giữa chừng không để lại kho hỏng (đọc lỗi → mất bản sao trên máy).
        final f = await _cacheFile(userToken), tmp = File('${f.path}.tmp');
        await tmp.writeAsString(await encodeJsonOff(d), flush: true);
        await tmp.rename(f.path);
      } catch (_) {}
    });
  }

  /// Đăng xuất: xoá bản sao kho trên máy.
  static Future<void> clearCache() async {
    // Đồng bộ, trước mọi await: lần tải / ghi đang chạy của phiên cũ thấy ngay thế hệ đã đổi.
    _gen++;
    _loading = null;
    data = {};
    _wait = {};
    uid = '';
    bank = {};
    uidWait = {};
    _seed = {};
    ownerUnknown = false;
    token = null;
    _saving = Future.value(); // phiên sau không phải chờ lần lưu đang kẹt mạng (tới 2 phút) của phiên cũ
    await _writing; // lần ghi đang chờ không được tạo lại file sau khi đã xoá (dữ liệu khách còn trên máy sau đăng xuất)
    try {
      final dir = await getApplicationSupportDirectory();
      for (final f in dir.listSync().whereType<File>().where((f) => f.path.contains('/vault_'))) {
        f.deleteSync();
      }
    } catch (_) {}
  }

  static Map part(String k) => data[k] is Map && data[k]['value'] is Map ? data[k]['value'] as Map : {};
  static List<Map> items(String k) => (part(k)['items'] as List? ?? []).whereType<Map>().toList();

  // Các lần ghi kho chạy lần lượt: máy chủ thay cả phần (quotes, orders…) bằng bản gửi lên, nên hai lần ghi cùng lúc
  // (vd tạo đơn đang lưu 'orders' trong khi cập nhật trạng thái đơn cũng lưu 'orders') đều gộp từ cùng một bản cũ
  // và lần về sau xoá mất thay đổi của lần trước (đơn vừa tạo biến khỏi danh sách, PC / máy chủ không theo dõi được).
  static Future<void> _saving = Future.value();
  static Future<T> _serial<T>(Future<T> Function() f) {
    final gen = _gen; // chụp lúc xếp hàng: tới lượt mà đã đăng xuất thì không ghi vào kho người mới
    final r = _saving.then((_) => gen == _gen ? f() : throw _left);
    _saving = r.then((_) {}, onError: (_) {});
    return r;
  }

  /// Báo lỗi chứ không im lặng: đơn đã tạo vẫn nằm ở bản giữ trên máy (orderUnsaved, ghi kèm uid), đúng chủ đăng nhập lại thì gửi.
  static ApiError get _left => ApiError('Đã đăng xuất, phần này chưa lưu lên máy chủ');

  /// Ghi danh sách: đọc bản mới nhất trên máy chủ, gộp với thay đổi của app rồi lưu (máy khác sửa cùng lúc không mất).
  static Future<void> saveList(String k, {List<Map> upsert = const [], List<String> remove = const []}) =>
      _serial(() async {
        final gen = _gen;
        try {
          await _saveList(k, upsert, remove, gen);
        } on ApiError catch (e) {
          if (!e.locked) rethrow;
          return _keep(k, upsert, remove, gen);
        }
        if (_wait.isNotEmpty) await _sendWait().catchError((_) {}); // lỗi thì còn trên máy, lần tải sau gửi lại
      });

  static Future<void> _saveList(String k, List<Map> upsert, List<String> remove, int gen) async {
    // Máy chủ tự gộp danh sách theo id (mergeLists trong fb-admin): chỉ gửi mục vừa đổi, khỏi tải kho trước mỗi lần lưu.
    if (!_isList(part(k))) await load(token!);
    final delta = _isList(part(k));
    await _sendList(k, upsert, remove, delta, gen);
    // Máy khác ghi bản có mốc lớn hơn (đồng hồ chạy nhanh): máy chủ giữ bản kia. Nay đã biết mốc đó, ghi lại một lần để bản vừa sửa thắng.
    final got = {for (final x in items(k)) '${x['id']}': _stamp(x)};
    if (delta && upsert.any((x) => (got['${x['id']}'] ?? 0) > _stamp(x))) await _sendList(k, upsert, remove, delta, gen);
  }

  static bool _isList(Map v) => v['items'] is List && v['gone'] is Map;

  static Future<void> _sendList(String k, List<Map> upsert, List<String> remove, bool delta, int gen) async {
    if (gen != _gen) throw _left;
    _stampNew(k, upsert);
    final mine = {
      'items': upsert,
      'gone': {for (final id in remove) id: now()},
    };
    // Máy chủ chưa có danh sách này (hoặc dạng cũ thiếu "gone") thì không gộp: gửi đủ cả danh sách.
    await _set(k, delta ? mine : mergeList(part(k), mine), gen);
  }

  static void _stampNew(String k, List<Map> upsert) {
    final t = now(), had = part(k)[k == 'tpl' ? 'templates' : 'items'];
    // Bản sửa phải có mốc lớn hơn bản đang lưu: hai lần ghi cùng một mili giây (vd khoá tạo đơn rồi mở khoá ngay) thì bản sau vẫn thắng.
    final old = {for (final x in (had as List? ?? const []).whereType<Map>()) '${x['id']}': _stamp(x)};
    for (final x in upsert) {
      x['updatedAt'] = max(t, (old['${x['id']}'] ?? 0) + 1);
    }
  }

  /// Ghi phần dạng bảng khoá → giá trị (nhãn khách): gộp từng khoá theo mốc "at".
  static Future<void> saveMap(String k, Map<String, Map> changes) => _serial(() async {
    final gen = _gen;
    await load(token!);
    final cur = Map<String, dynamic>.from(part(k));
    changes.forEach((key, v) => cur[key] = {...v, 'at': now()});
    await _set(k, cur, gen);
  });

  /// Thêm / sửa / xoá tin mẫu trên bản mới nhất. Máy chủ bị khoá (402) thì giữ trên máy, dùng được ngay, mở lại thì gộp với mẫu trên máy tính.
  // shortcut: mẫu chờ gửi (có ảnh) nằm chung SharedPreferences với đơn chờ; giữ vài chục MB ảnh thì tách ra tệp riêng.
  static Future<void> saveTemplates({List<Map> upsert = const [], List<String> remove = const []}) => _serial(() async {
    final gen = _gen;
    try {
      await load(token!);
      if (gen != _gen) throw _left;
      _stampNew('tpl', upsert);
      final t = now();
      await _set('tpl', mergeTpl(part('tpl'), {'items': upsert, 'gone': {for (final id in remove) id: t}}), gen);
    } on ApiError catch (e) {
      if (!e.locked) rethrow;
      await _keep('tpl', upsert, remove, gen);
    }
  });

  /// Ghi đè cả một phần (bản có mốc mới hơn thắng).
  static Future<void> savePart(String k, Map value) => _serial(() => _set(k, value, _gen));

  /// Sửa một phần trên bản mới nhất: tải kho rồi [change] ngay trong hàng chờ ghi, nên hai lần sửa cùng phần
  /// (vd bảng giá và API key cùng nằm trong 'svc') không lần nào đè mất thay đổi của lần kia.
  /// [change] trả null = không cần ghi.
  static Future<void> updatePart(String k, Map? Function(Map cur) change) => _serial(() async {
    final gen = _gen;
    await load(token!);
    final next = change(Map.of(part(k)));
    if (next != null) await _set(k, next, gen);
  });

  static Future<void> _set(String k, Map value, int gen) async {
    if (gen != _gen) throw _left; // đăng xuất giữa chừng: token giờ là của người khác
    // Lớn hơn mốc đang có: đồng hồ máy này chậm hơn máy kia thì máy chủ vẫn nhận bản vừa sửa.
    final at = max(now(), _num((data[k] as Map?)?['at']) + 1);
    final r = await server('vault_set', {
      'userToken': token,
      'parts': {
        k: {'at': at, 'value': value},
      },
      'have': _have(),
    }, timeout: vaultTimeout);
    if (gen != _gen) return; // đăng xuất trong lúc lưu: không gộp vào phiên mới
    final got = r['data'] as Map? ?? {};
    // Máy chủ nhận y nguyên thì không gửi trả phần vừa ghi: tự ghi vào bản trên máy. Danh sách thì giữ mốc cũ để lần tải sau vẫn lấy mục máy khác vừa thêm.
    final cur = part(k), list = _isList(cur) && _isList(value);
    _merge({
      if (!got.containsKey(k)) k: list ? {'at': data[k]['at'], 'value': mergeList(value, cur)} : {'at': at, 'value': value},
      ...got,
    }, token!, gen);
  }
}

// ── Báo giá dịch vụ (cùng dạng với PC: js/services.js) ──
final _rand = Random.secure();
String newPayCode() => 'DV${List.generate(6, (_) => 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'[_rand.nextInt(31)]).join()}';
String uid(String p) => '${p}_${now().toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36)}';
String crmKey(String pageId, String name) => '$pageId|${name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()}';

num quoteDue(Map q) => max(0, ((q['sell'] ?? 0) as num) - ((q['paidAmount'] ?? 0) as num)).round();
bool quoteExpired(Map q) => q['state'] == 'quote' && now() > ((q['expiresAt'] ?? 1e15) as num);

/// Ảnh QR VietQR (số tiền + nội dung chuyển khoản = mã báo giá), như bản PC.
String qrUrl(Map inv, Map q) => '${inv['bin'] ?? ''}'.isEmpty || '${inv['acc'] ?? ''}'.isEmpty
    ? ''
    : 'https://img.vietqr.io/image/${inv['bin']}-${Uri.encodeComponent('${inv['acc']}')}-qr_only.png'
          '?amount=${quoteDue(q)}&addInfo=${Uri.encodeComponent('${q['payCode']}')}&accountName=${Uri.encodeComponent('${inv['holder'] ?? ''}')}';

/// Một dòng báo giá (= 1 đơn Baostar khi khách trả tiền), cùng dạng với PC.
Map<String, dynamic> newLine({
  required SmmService svc,
  required String link,
  required int qty,
  required int sell,
  String comments = '',
  String? displayName,
  String packageId = '',
}) => {
  'id': uid('ln'),
  'serviceId': svc.id,
  'serviceName': svc.name,
  'displayName': displayName ?? svc.name,
  'packageId': packageId,
  'qty': qty,
  'sell': sell,
  'cost': svc.cost(qty).round(),
  'link': link,
  'comments': comments,
};

/// Báo giá 1 hoặc nhiều dòng, như makeQuote của PC (js/services.js): tổng SL/tiền/gốc, tên "N dịch vụ: …" khi nhiều dòng.
Map<String, dynamic> newQuote(List<Map> lines, Conversation c) {
  final t = now(), first = lines.first;
  num sum(String k) => lines.fold<num>(0, (s, l) => s + ((l[k] ?? 0) as num));
  final names = '${lines.length} dịch vụ: ${lines.map((l) => '${l['displayName']}').toSet().join(', ')}';
  return {
    'id': uid('quo'),
    'payCode': newPayCode(),
    'at': t,
    'expiresAt': t + 24 * 3600000,
    'state': 'quote',
    'paidAmount': 0,
    'lines': lines,
    'link': first['link'],
    'qty': sum('qty'),
    'sell': sum('sell'),
    'cost': sum('cost'),
    'comments': first['comments'],
    'displayName': lines.length == 1 ? first['displayName'] : names.substring(0, min(120, names.length)),
    'packageId': first['packageId'],
    'serviceId': first['serviceId'],
    'serviceName': first['serviceName'],
    'customerKey': crmKey(c.page.id, c.customerName),
    'pageKey': c.page.id,
    'pageName': c.page.name,
    'pageAvatar': c.page.picture,
    'customer': {'name': c.customerName},
    'psid': c.customerId,
  };
}

/// Đơn dịch vụ đã tạo trên Baostar, cùng dạng với PC (để tab Bán hàng / Dịch vụ trên PC thấy).
Map<String, dynamic> orderRecord({required String providerOrderId, required String provider, required Map line, required Map quote}) {
  final qty = (line['qty'] as num).toInt(), sell = (line['sell'] ?? 0) as num, cost = (line['cost'] ?? 0) as num;
  // Như PC: báo giá nhiều dòng → mỗi đơn ghi phần tiền đã thu theo tỉ lệ giá bán của dòng đó.
  final lines = (quote['lines'] as List? ?? const []).length, total = (quote['sell'] ?? 0) as num, paid = quote['paidAmount'] as num?;
  final share = total > 0 ? sell / total : 1 / max(lines, 1);
  return {
    'id': uid('ord'),
    'at': now(),
    'source': 'service',
    'provider': provider,
    'providerOrderId': providerOrderId,
    'payCode': quote['payCode'] ?? '',
    'quoteLineId': line['id'] ?? '',
    'groupSize': max(lines, 1),
    'paidAmount': paid == null ? sell : (paid * share).round(),
    'paidAt': quote['paidAt'] ?? now(),
    'serviceId': line['serviceId'],
    'serviceName': line['serviceName'],
    'displayName': line['displayName'] ?? line['serviceName'],
    'link': line['link'],
    'comments': line['comments'] ?? '',
    'customerKey': quote['customerKey'] ?? '',
    'psid': quote['psid'] ?? '',
    'pageKey': quote['pageKey'] ?? '',
    'pageName': quote['pageName'] ?? '',
    'pageAvatar': quote['pageAvatar'] ?? '',
    'customer': {'name': quote['customer']?['name'] ?? '', 'phone': '', 'address': ''},
    'items': [
      {'name': line['displayName'] ?? line['serviceName'], 'qty': qty, 'price': qty > 0 ? sell / qty : 0, 'cost': qty > 0 ? cost / qty : 0},
    ],
    'discount': 0,
    'shipFee': 0,
    'shipCost': 0,
    'status': 'new',
    'svcStatus': 'Pending',
    'note': line['warrantyFor'] != null
        ? 'Đơn bù bảo hành cho #${line['warrantyCode']} (khách không trả tiền; tiền gốc là chi phí bảo hành)'
        : 'Đơn dịch vụ #$providerOrderId · ${quote['payCode'] ?? 'tạo từ app Android'}',
    if (line['warrantyFor'] != null) 'warrantyFor': line['warrantyFor'], // như PC: không báo khách / nhắc như đơn mua
    if (line['vipPost'] != null) 'vipPost': line['vipPost'], // đơn lẻ bù cho một bài của gói VIP (mã bài Facebook)
    if (quote['own'] == true) 'own': true, // tài sản của mình: không tính doanh thu / lãi
  };
}

/// Doanh thu / lãi của một đơn (đơn dịch vụ và đơn bán hàng của PC đều có items[]).
num orderSell(Map o) =>
    (o['sell'] as num?) ??
    (o['items'] as List? ?? []).fold<num>(0, (s, i) => s + ((i['price'] ?? 0) as num) * ((i['qty'] ?? 0) as num)) - ((o['discount'] ?? 0) as num);
num orderCost(Map o) => (o['items'] as List? ?? []).fold<num>(0, (s, i) => s + ((i['cost'] ?? 0) as num) * ((i['qty'] ?? 0) as num));

/// Báo giá + đơn của một khách (theo PSID, hoặc crmKey cho đơn tạo ở PC), mới nhất trước.
List<Map> customerHistory(String psid, String key, {required List<Map> quotes, required List<Map> orders}) {
  bool mine(Map x) => (psid.isNotEmpty && '${x['psid'] ?? ''}' == psid) || (key.isNotEmpty && '${x['customerKey'] ?? ''}' == key);
  return [...quotes.where(mine), ...orders.where(mine)]..sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
}
