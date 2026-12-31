// Đợt 2 (Debugger + QA): test cho các lỗi QA-022, QA-201, QA-204 sau khi sửa.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/bulkpost.dart';
import 'package:quanlypage/sha256.dart';
import 'package:quanlypage/update.dart';

String sha(List<int> b, {int chunk = 1 << 20}) {
  final h = Sha256();
  for (var i = 0; i < b.length; i += chunk) {
    h.add(b.sublist(i, min(i + chunk, b.length)));
  }
  return h.hex();
}

void main() {
  group('QA-022 SHA-256', () {
    test('vector chuẩn', () {
      expect(sha([]), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(sha(utf8.encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(
        sha(utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
      expect(sha(List.filled(1000000, 0x61), chunk: 777), 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');
    });
    test('độ dài sát biên 55/56/63/64 byte, chia khúc khác nhau cho cùng kết quả', () {
      for (final n in [55, 56, 63, 64, 65, 119, 120, 128]) {
        final b = List.generate(n, (i) => i * 7 & 0xff);
        expect(sha(b, chunk: 1), sha(b, chunk: 1000), reason: 'n=$n');
      }
    });
    test('khớp sha256sum với tệp 3 MB ngẫu nhiên', () {
      final f = File('/tmp/rand.bin'), want = File('/tmp/rand.sha');
      if (!f.existsSync() || !want.existsSync()) return;
      expect(sha(f.readAsBytesSync(), chunk: 65536), want.readAsStringSync().trim());
    });
    test('đọc digest tệp APK từ GitHub', () {
      final d = 'sha256:${'A' * 64}';
      expect(assetSha256(d), 'a' * 64);
      expect(assetSha256(null), '');
      expect(assetSha256('md5:abc'), '');
      final r = latestRelease([
        {
          'tag_name': 'android-1.0.9',
          'assets': [
            {'browser_download_url': 'https://x/QuanLyPage-1.0.9-x86_64.apk', 'digest': 'sha256:${'1' * 64}'},
            {'browser_download_url': 'https://x/QuanLyPage-1.0.9-arm64-v8a.apk', 'digest': 'sha256:${'2' * 64}'},
          ],
        },
      ], 'arm64-v8a')!;
      expect(r.apk, endsWith('arm64-v8a.apk'));
      expect(r.sha256, '2' * 64);
      // bản cũ không có digest: vẫn cập nhật được, bỏ bước so
      final old = latestRelease([
        {
          'tag_name': 'android-1.0.8',
          'assets': [
            {'browser_download_url': 'https://x/a.apk'},
          ],
        },
      ])!;
      expect(old.sha256, '');
    });
  });

  group('QA-201 thử lại khi rớt kết nối', () {
    test('chỉ thao tác chỉ đọc được gửi lại', () {
      expect(serverRetryable('inbox', {}), isTrue);
      expect(serverRetryable('vault_get', {}), isTrue);
      expect(serverRetryable('post_schedule', {'op': 'list'}), isTrue);
      expect(serverRetryable('post_schedule', {'op': 'add'}), isTrue); // upsert theo post_id
      expect(serverRetryable('post_schedule', {'op': 'cancel'}), isFalse);
      expect(serverRetryable('flows', {}), isTrue);
      expect(serverRetryable('flows', {'save': {'name': 'x'}}), isFalse);
      expect(serverRetryable('flows', {'remove': 'id'}), isFalse);
      expect(serverRetryable('run_flow', {}), isFalse);
      expect(serverRetryable('vault_set', {}), isFalse);
      expect(serverRetryable('bot', {}), isFalse);
      expect(serverRetryable('bot_settings', {'userToken': 't'}), isTrue);
      expect(serverRetryable('bot_settings', {'userToken': 't', 'paused': true}), isFalse);
    });
    test('inbox vẫn tự thử lại một lần như trước', () async {
      var n = 0;
      Future<http.Response> h(http.Request r) async {
        if (++n == 1) throw http.ClientException('Connection closed while receiving data');
        return http.Response('{"conversations":[]}', 200);
      }

      final old = client;
      client = MockClient(h);
      try {
        await http.runWithClient(() => server('inbox', {'userToken': 'x'}), () => MockClient(h));
      } finally {
        client = old;
      }
      expect(n, 2);
    });
  });

  group('QA-204 bản nháp Tạo nhiều bài', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('draft'));
    tearDown(() => root.deleteSync(recursive: true));

    DraftRow row(String page, String text, [List<int>? img]) =>
        (page: page, text: text, image: img == null ? null : Uint8List.fromList(img), at: DateTime.fromMillisecondsSinceEpoch(1700000000000), want: img == null, unsure: img == null, topic: '');

    test('ghi rồi đọc lại đủ chữ, ảnh, giờ; không để lại thư mục tạm', () async {
      final dir = Directory('${root.path}/bulk-draft');
      await writeDraftDir(dir, [row('p1', 'a', [1, 2, 3]), row('p2', 'b')]);
      final back = await readDraftDir(dir);
      expect(back.map((r) => r.page), ['p1', 'p2']);
      expect(back.first.image, [1, 2, 3]);
      expect(back.last.image, isNull);
      expect(back.map((r) => r.want), [false, true]);
      expect(back.map((r) => r.unsure), [false, true]);
      expect(back.first.at, DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(Directory('${dir.path}.tmp').existsSync(), isFalse);
      expect(Directory('${dir.path}.old').existsSync(), isFalse);
      // ghi đè lần 2
      await writeDraftDir(dir, [row('p3', 'c')]);
      expect((await readDraftDir(dir)).map((r) => r.text), ['c']);
    });
    test('app bị tắt giữa lúc đổi tên: còn bản .old thì vẫn đọc được', () async {
      final dir = Directory('${root.path}/bulk-draft');
      await writeDraftDir(dir, [row('p1', 'giữ tôi')]);
      dir.renameSync('${dir.path}.old'); // giả lập: bản cũ đã dời sang .old, bản mới chưa kịp đổi tên
      Directory('${dir.path}.tmp').createSync(); // bản tạm dở dang không có items.json
      expect((await readDraftDir(dir)).map((r) => r.text), ['giữ tôi']);
    });
    test('danh sách rỗng hoặc đã đăng xuất thì xoá nháp', () async {
      final dir = Directory('${root.path}/bulk-draft');
      await writeDraftDir(dir, [row('p1', 'a')]);
      await writeDraftDir(dir, [row('p1', 'a')], keep: false);
      expect(await readDraftDir(dir), isEmpty);
      await writeDraftDir(dir, [row('p1', 'a')]);
      await writeDraftDir(dir, []);
      expect(dir.existsSync(), isFalse);
    });
    test('tệp items.json hỏng không làm sập', () async {
      final dir = Directory('${root.path}/bulk-draft')..createSync();
      File('${dir.path}/items.json').writeAsStringSync('{"x":1}');
      expect(await readDraftDir(dir), isEmpty);
    });
  });
}
