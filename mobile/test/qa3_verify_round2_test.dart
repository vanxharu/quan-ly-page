import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bulkpost.dart';
import 'package:quanlypage/sha256.dart';
import 'package:quanlypage/update.dart';

String sysSha(List<int> b) {
  final f = File('${Directory.systemTemp.path}/qa3sha_${b.length}')..writeAsBytesSync(b);
  final r = Process.runSync('sha256sum', [f.path]);
  return (r.stdout as String).split(' ').first;
}

void main() {
  test('QA-022: Sha256 khớp sha256sum với mọi độ dài biên & chia khúc ngẫu nhiên', () {
    final rnd = Random(7);
    for (final n in [0, 1, 55, 56, 57, 63, 64, 65, 119, 120, 127, 128, 1000, 70000]) {
      final data = List<int>.generate(n, (_) => rnd.nextInt(256));
      final h = Sha256();
      var i = 0;
      while (i < n) {
        final k = min(n - i, 1 + rnd.nextInt(200));
        h.add(data.sublist(i, i + k));
        i += k;
      }
      expect(h.hex(), sysSha(data), reason: 'len $n');
      expect(h.hex(), sysSha(data), reason: 'hex() gọi 2 lần vẫn ổn định');
    }
    expect(Sha256().hex(), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    expect(utf8.encode('abc').let((b) => (Sha256()..add(b)).hex()), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });

  test('QA-022: digest thiếu / sai dạng → bỏ qua so', () {
    expect(assetSha256(null), '');
    expect(assetSha256('sha1:abc'), '');
    expect(assetSha256('sha256:${'A' * 64}'), 'a' * 64);
    final r = latestRelease([
      {'tag_name': 'android-1.0.5', 'assets': [{'browser_download_url': 'x-arm64-v8a.apk', 'digest': 'sha256:${'b' * 64}'}, {'browser_download_url': 'x.apk'}]},
    ], 'arm64-v8a');
    expect(r!.sha256, 'b' * 64);
  });

  test('QA-201: flows save/remove KHÔNG được gửi lại (máy chủ tạo kịch bản mới mỗi lần POST)', () {
    expect(serverRetryable('flows', {'userToken': 't'}), isTrue);
    // Lưu kịch bản mới (không có id) → server POST → gửi lại = 2 kịch bản trùng.
    expect(serverRetryable('flows', {'userToken': 't', 'save': [{'name': 'a', 'steps': [1]}]}), isFalse, reason: 'QA-201 còn hở');
  });

  test('QA-204: ghi nháp qua tmp, đọc lại đúng, .old dự phòng, rỗng thì xoá cả 3', () async {
    final base = await Directory.systemTemp.createTemp('qa3d');
    final dir = Directory('${base.path}/bulk-draft');
    await writeDraftDir(dir, [(page: 'p1', text: 'a', image: Uint8List.fromList([1, 2]), at: null, want: false, unsure: false, topic: '')]);
    await writeDraftDir(dir, [(page: 'p2', text: 'b', image: null, at: DateTime(2030), want: false, unsure: false, topic: '')]);
    expect(Directory('${dir.path}.old').existsSync(), isFalse);
    expect(Directory('${dir.path}.tmp').existsSync(), isFalse);
    var rows = await readDraftDir(dir);
    expect(rows.single.page, 'p2');
    // Giả lập tắt app giữa 2 lần đổi tên: chỉ còn .old
    dir.renameSync('${dir.path}.old');
    rows = await readDraftDir(dir);
    expect(rows.single.text, 'b');
    await writeDraftDir(dir, [(page: 'p3', text: 'c', image: null, at: null, want: false, unsure: false, topic: '')]);
    expect((await readDraftDir(dir)).single.page, 'p3');
    expect(Directory('${dir.path}.old').existsSync(), isFalse);
    await writeDraftDir(dir, []);
    for (final s in ['', '.tmp', '.old']) {
      expect(Directory('${dir.path}$s').existsSync(), isFalse);
    }
    await base.delete(recursive: true);
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
