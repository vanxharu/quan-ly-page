import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/gptweb.dart';

void main() {
  test('between / cleanWebAnswer read the marked answer', () {
    expect(between('x ⟦GH1234⟧ a ⟦/GH1234⟧ q ⟦GH1234⟧\nBài viết\n⟦/GH1234⟧', '⟦GH1234⟧', '⟦/GH1234⟧'), 'Bài viết');
    expect(between('không có mã', 'A', 'B'), '');
    expect(cleanWebAnswer('⟦GH12⟧\n```\nXin chào\n```\n⟦/GH12⟧'), 'Xin chào');
  });

  test('ask: types the prompt, waits, returns the marked answer; every script is valid JS', () async {
    final scripts = <String>[];
    var sent = false, polls = 0;
    String marker = '';
    final web = GptWeb(
      runner: (e) async {
        scripts.add(e);
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if (e.contains("insertText")) {
          marker = RegExp(r'⟦GH\d+⟧').firstMatch(e)!.group(0)!;
          return true;
        }
        if (e.contains('b.click()')) {
          sent = true;
          return true;
        }
        if (e.contains("return 'sent'")) return sent ? 'sent' : (marker.isEmpty ? 'empty' : 'typed');
        if (e.contains('data-message-complete')) {
          polls++;
          final end = marker.replaceFirst('⟦', '⟦/');
          // Lần đầu ChatGPT chưa trả lời (chưa có tin mới), sau đó trả lời có mã đánh dấu.
          return polls < 2 ? {'t': '', 'busy': false, 'err': ''} : {'t': '$marker\nBài viết hay #shop\n$end', 'busy': polls < 3, 'err': ''};
        }
        if (e.endsWith('.length')) return 0;
        return null;
      },
    )..pace = 0;
    expect(await web.ask('Viết bài', (_) {}), 'Bài viết hay #shop');
    expect(scripts.any((s) => s.contains('Viết bài')), isTrue);
    // Kiểm tra cú pháp JS bằng node nếu có.
    final node = Process.runSync('which', ['node']).stdout.toString().trim();
    if (node.isEmpty) return;
    for (final s in {...scripts}) {
      final f = File('${Directory.systemTemp.path}/qlp_check.js')..writeAsStringSync('(async () => { return ($s); });');
      final r = Process.runSync(node, ['--check', f.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}\n$s');
    }
  });

  test('ask: logged-out page asks for login', () async {
    final web = GptWeb(runner: (e) async => e.contains('ed: !!') ? {'ed': false, 'out': true, 'auth': false} : null)..pace = 0;
    expect(web.ask('x', (_) {}), throwsA(isA<LoginNeeded>()));
  });

  test('image: scripts are valid JS and the JPEG is decoded', () async {
    final scripts = <String>[];
    var sent = false, n = 0;
    final jpeg = base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
    final web = GptWeb(
      runner: (e) async {
        scripts.add(e);
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if (e.contains('create image')) return true;
        if (e.contains('document.images].map')) return <String>[];
        if (e.contains("insertText")) return true;
        if (e.contains('b.click()')) return sent = true;
        if (e.contains("return 'sent'")) return sent ? 'sent' : 'typed';
        if (e.contains('naturalWidth')) return {'src': 'https://chatgpt.com/img/1', 'busy': ++n < 3, 'err': ''};
        if (e.contains('toDataURL')) return 'data:image/jpeg;base64,$jpeg';
        return null;
      },
    )..pace = 0;
    // Ảnh "đứng yên" > 6 giây mới tải: chờ thật ở đây nên tăng thời gian kiểm thử.
    final img = await web.image('Vẽ ảnh', (_) {});
    expect(img.sublist(0, 2), [0xFF, 0xD8]);
    final node = Process.runSync('which', ['node']).stdout.toString().trim();
    if (node.isEmpty) return;
    for (final s in {...scripts}) {
      final f = File('${Directory.systemTemp.path}/qlp_check.js')..writeAsStringSync('(async () => { return ($s); });');
      final r = Process.runSync(node, ['--check', f.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}\n$s');
    }
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('account: reads the signed-in email; script is valid JS', () async {
    String? script;
    final web = GptWeb(runner: (e) async => (script = e).contains('/api/auth/session') ? 'a@b.com' : null);
    expect(await web.account(), 'a@b.com');
    final node = Process.runSync('which', ['node']).stdout.toString().trim();
    if (node.isEmpty) return;
    final f = File('${Directory.systemTemp.path}/qlp_check.js')..writeAsStringSync('(async () => { return ($script); });');
    expect(Process.runSync(node, ['--check', f.path]).exitCode, 0);
  });

  test('answerFromPage skips the prompt and reads the answer, any bracket style', () {
    const prompt = 'Viết bài\n\nQUAN TRỌNG: dòng đầu tiên của câu trả lời phải đúng là ⟦GH8401⟧ và dòng cuối cùng phải đúng là ⟦/GH8401⟧.';
    expect(answerFromPage(prompt, 8401), '');
    expect(answerFromPage('$prompt\n⟦GH8401⟧\nBài đang viết', 8401), '');
    expect(answerFromPage('$prompt\n⟦GH8401⟧\nBài hay #shop\n⟦/GH8401⟧\nCopy Like', 8401), 'Bài hay #shop');
    expect(answerFromPage('$prompt\n[[GH8401]]\nBài hay\n[[/GH8401]]', 8401), 'Bài hay');
    expect(answerFromPage('$prompt\nBài không có mã đầu\n[[/GH8401]]', 8401), 'Bài không có mã đầu');
    expect(cleanWebAnswer('[[GH12]]\nXin chào\n[[/GH12]]'), 'Xin chào');
    // Lời nhắc hiện 2 lần trên trang (bong bóng + bản ẩn), ChatGPT chưa trả lời: chưa xong.
    expect(answerFromPage('$prompt\n$prompt', 8401), '');
    expect(answerFromPage('$prompt\n$prompt\n⟦GH8401⟧\nĐang viết…', 8401), '');
    // Lời nhắc bị thu gọn (không thấy trên trang): chỉ nhận khi có đủ mã đầu và mã cuối.
    expect(answerFromPage('Bài không mã đầu\n⟦/GH8401⟧', 8401), '');
    expect(answerFromPage('⟦GH8401⟧\nBài đủ\n⟦/GH8401⟧', 8401), 'Bài đủ');
  });

  test('ask: finishes from the page text when the reply bubble is not found', () async {
    var sent = false;
    String marker = '', prompt = '';
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if ((e.contains('insertText') && e.contains('const want'))) {
          prompt = RegExp(r'const want = ("(?:[^"\\]|\\.)*")').firstMatch(e)!.group(1)!;
          marker = RegExp(r'GH(\d+)').firstMatch(e)!.group(1)!;
          return true;
        }
        if (e.contains('b.click()')) return sent = true;
        if (e.contains("return 'sent'")) return sent ? 'sent' : (marker.isEmpty ? 'empty' : 'typed');
        if (e.contains('data-message-complete')) {
          return {'t': '', 'busy': true, 'err': '', 'page': '$prompt\n[[GH$marker]]\nBài xong\n[[/GH$marker]]'};
        }
        if (e.endsWith('.length')) return 0;
        return null;
      },
    )..pace = 0;
    expect(cleanWebAnswer(await web.ask('Viết bài', (_) {})), 'Bài xong');
  });

  test('looksLikePost rejects empty or prompt-like text', () {
    expect(looksLikePost('và dòng cuối cùng phải đúng là'), isFalse);
    expect(looksLikePost(''), isFalse);
    expect(looksLikePost('Tăng tương tác là một mục tiêu. Xây dựng cộng đồng thực sự quan tâm #shop'), isTrue);
  });

  test('submit: an old draft left in the composer is replaced, never sent', () async {
    final log = <String>[];
    var pasted = false, sent = false;
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if ((e.contains('insertText') && e.contains('const want'))) {
          log.add('paste');
          return pasted = true;
        }
        if (e.contains('b.click()')) {
          log.add(pasted ? 'send-ours' : 'send-draft');
          return sent = true;
        }
        if (e.contains("return 'sent'")) return sent ? 'sent' : (pasted ? 'typed' : 'other');
        if (e.contains('data-message-complete')) return {'t': '', 'busy': true, 'err': '', 'page': ''};
        if (e.endsWith('.length')) return 0;
        return null;
      },
    )..pace = 0;
    await web.ask('Viết bài', (_) {}, timeout: Duration.zero).catchError((_) => '');
    expect(log.take(2), ['paste', 'send-ours']);
  });

  test('submit: composer cleared after clicking Send counts as sent (no second send)', () async {
    var pastes = 0, clicks = 0, typed = false;
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if ((e.contains('insertText') && e.contains('const want'))) {
          pastes++;
          return typed = true;
        }
        if (e.contains('b.click()')) {
          clicks++;
          typed = false; // ChatGPT xoá ô soạn, nhưng giao diện không khớp bộ chọn tin người dùng
          return true;
        }
        if (e.contains("return 'sent'")) return typed ? 'typed' : 'empty';
        if (e.contains('data-message-complete')) return {'t': '', 'busy': true, 'err': '', 'page': ''};
        if (e.endsWith('.length')) return 0;
        return null;
      },
    )..pace = 0;
    final err = await web.ask('Viết bài', (_) {}, timeout: Duration.zero).then((_) => '', onError: (e) => '$e');
    expect(err, isNot(contains('Không gửi được')));
    expect([pastes, clicks], [1, 1]);
  });

  test('submit (ask): only the new prompt code counts as sent, not an old chat that ChatGPT reopened', () async {
    final states = <String>[];
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if (e.contains("return 'sent'")) {
          states.add(e);
          return 'sent';
        }
        if (e.contains('data-message-complete')) return {'t': '', 'busy': true, 'err': '', 'page': '', 'ans': ''};
        return null;
      },
    )..pace = 0;
    await web.ask('Viết bài', (_) {}, timeout: Duration.zero).catchError((_) => '');
    expect(states, isNotEmpty);
    // Dấu hiệu duy nhất: mã GHn của lần này; không dùng số tin / địa chỉ /c/ / nút Dừng (đoạn chat cũ mở lại làm chúng đổi).
    expect(states.first, matches(RegExp(r'fp = "GH\d{4}"')));
    expect(states.first, contains('if (false'));
    expect(states.first, isNot(contains('location.pathname')));
  });

  test('submit: never clicks Send while the composer holds an old draft', () async {
    var clicks = 0;
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if ((e.contains('insertText') && e.contains('const want'))) return true; // dán không ăn: ô soạn vẫn giữ bản nháp cũ
        if (e.contains('b.click()')) return ++clicks > 0;
        if (e.contains("return 'sent'")) return 'other';
        return null;
      },
    )..pace = 0;
    final err = await web.ask('Viết bài', (_) {}, timeout: Duration.zero).then((_) => '', onError: (e) => '$e');
    expect(err, contains('Không gửi được'));
    expect(clicks, 0);
  });

  test('ask: code line goes first; resends once when the code never shows on the page', () async {
    final sentPrompts = <String>[];
    var typed = false;
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if ((e.contains('insertText') && e.contains('const want'))) {
          sentPrompts.add(RegExp(r'const want = ("(?:[^"\\]|\\.)*")').firstMatch(e)!.group(1)!);
          return typed = true;
        }
        if (e.contains('b.click()')) {
          typed = false;
          return true;
        }
        if (e.contains("return 'sent'")) return typed ? 'typed' : 'empty';
        // Mã thật là số ngẫu nhiên từ 1000: GH0030 không bao giờ trùng.
        if (e.contains('data-message-complete')) return {'t': '', 'busy': false, 'err': '', 'page': 'đoạn chat cũ ⟦/GH0030⟧', 'ans': ''};
        return null;
      },
    )..pace = 0;
    final err = await web.ask('Viết bài', (_) {}).then((_) => '', onError: (e) => '$e');
    expect(err, contains('chưa nhận lời nhắc'));
    expect(sentPrompts.length, 2);
    expect(sentPrompts.first, startsWith('"QUAN TRỌNG: dòng đầu tiên'));
  });

  test('markers in any bracket style; answerFromBlock reads the reply block', () {
    expect(
      answerFromPage(
        'Viết bài\nQUAN TRỌNG: … ⟦GH9030⟧ và dòng cuối cùng phải đúng là ⟦/GH9030⟧.\n〚GH9030〛\nBài thật dài #shop\n〚/GH9030〛\nCó hữu ích không?',
        9030,
      ),
      'Bài thật dài #shop',
    );
    expect(answerFromBlock('ChatGPT đã nói:\n[[GH9030]]\nBài A #x\n[[/GH9030]]\nCho đến nay, cuộc hội thoại này có hữu ích', 9030), 'Bài A #x');
    expect(answerFromBlock('Bài không mã đầu\n⟦/GH9030⟧', 9030), 'Bài không mã đầu');
    expect(answerFromBlock('chưa xong', 9030), '');
    expect(answerFromBlock('[[GH90301]] x [[/GH90301]]', 9030), '');
    expect(cleanWebAnswer('ChatGPT đã nói:\n〚GH12〛\nXin chào\n〚/GH12〛'), 'Xin chào');
  });

  // ChatGPT đứng (Văn báo 24/12): trước đây app chờ tới 6 phút, hoặc chờ mãi khi trang treo.
  for (final (name, page, busy, msg) in <(String, String?, bool, String)>[
    ('nhận lệnh nhưng không trả lời', 'GHn', false, 'đứng im'),
    ('còn nút Dừng nhưng không ra chữ', 'GHn', true, 'đứng im'),
    ('trang treo, JS không trả lời', null, false, 'bị treo'),
  ]) {
    test('ask: ChatGPT $name thì báo để gửi lại', () async {
      var sent = false, reads = 0;
      final steps = <String>[];
      var code = '';
      final web = GptWeb(
        runner: (e) async {
          if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
          if (e.contains('b.click()')) return sent = true;
          if (e.contains("return 'sent'")) {
            code = RegExp(r'GH\d{4}').firstMatch(e)!.group(0)!;
            return sent ? 'sent' : 'typed';
          }
          if (e.contains('data-message-complete')) {
            reads++;
            return page == null ? null : {'t': '', 'busy': busy, 'err': '', 'page': code, 'ans': ''};
          }
          return null;
        },
      )..pace = 0;
      await expectLater(web.ask('Viết bài', steps.add), throwsA(isA<GptSendFailed>().having((e) => e.message, 'message', contains(msg))));
      expect(reads, page == null ? 3 : inInclusiveRange(busy ? gptBusyIdleReads : gptIdleReads, gptBusyIdleReads + 2));
      if (page != null) expect(steps.last, contains('đã chờ'));
    });
  }

  test('ready: trang treo ngay lúc mở thì báo treo, không đứng ở "Đang mở ChatGPT…"', () async {
    final web = GptWeb(runner: (_) async => throw TimeoutException('js'))..pace = 0;
    await expectLater(web.ask('Viết bài', (_) {}), throwsA(isA<GptSendFailed>()));
  });

  test('manual answer (copied by the user) ends the wait', () async {
    late GptWeb web;
    var sent = false;
    web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if ((e.contains('insertText') && e.contains('const want'))) return true;
        if (e.contains('b.click()')) return sent = true;
        if (e.contains("return 'sent'")) return sent ? 'sent' : 'typed';
        if (e.contains('data-message-complete')) {
          web.manual = 'Bài người dùng tự chép #shop';
          return {'t': '', 'busy': true, 'err': '', 'page': '', 'ans': ''};
        }
        return null;
      },
    )..pace = 0;
    expect(await web.ask('Viết bài', (_) {}), 'Bài người dùng tự chép #shop');
    expect(web.diag.any((l) => l.contains('mã GH')), isTrue);
  });

  test('answerFromPage: a hidden copy of the prompt after the answer does not hide the answer', () {
    const prompt = 'Viết bài\nQUAN TRỌNG: dòng đầu tiên của câu trả lời phải đúng là ⟦GH9030⟧ và dòng cuối cùng phải đúng là ⟦/GH9030⟧.';
    expect(answerFromPage('$prompt\n⟦GH9030⟧\nBài thật #shop\n⟦/GH9030⟧\n$prompt', 9030), 'Bài thật #shop');
    expect(answerFromPage('$prompt\n$prompt', 9030), '');
  });

  test('ask: ô soạn kẹt bản nháp lời nhắc bài trước (giống hệt, khác mã) thì gửi luôn với mã cũ', () async {
    var sent = false;
    const draft = 'QUAN TRỌNG: dòng đầu tiên của câu trả lời phải đúng là ⟦GH2669⟧ và $markerPhrase ⟦/GH2669⟧.\n\nViết bài\n\n\n';
    final web = GptWeb(
      runner: (e) async {
        if (e.contains("normalize('NFC') : ''")) return draft;
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if (e.contains('b.click()')) return sent = true;
        if (e.contains("return 'sent'")) return sent ? 'sent' : 'typed';
        if (e.contains('data-message-complete')) return {'t': '⟦GH2669⟧\nBài viết hay #shop\n⟦/GH2669⟧', 'busy': false, 'err': ''};
        if (e.endsWith('.length')) return 0;
        return null;
      },
    )..pace = 0;
    expect(await web.ask('Viết bài', (_) {}), 'Bài viết hay #shop');
    expect(web.diag.any((l) => l.contains('dùng mã cũ GH2669')), isTrue);
  });

  test('image: chờ ChatGPT viết xong mới gửi, không coi nút Dừng có sẵn là đã gửi', () async {
    var busyReads = 0, sent = false;
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if (e.contains('/*busy*/')) return ++busyReads < 4;
        if (e.contains('b.click()')) {
          expect(busyReads, greaterThanOrEqualTo(4));
          return sent = true;
        }
        if (e.contains("return 'sent'")) return sent ? 'sent' : 'typed';
        if (e.contains('naturalWidth')) return {'src': '', 'busy': false, 'err': 'dừng thử'};
        return null;
      },
    )..pace = 0;
    await expectLater(web.image('Vẽ ảnh', (_) {}), throwsA(predicate((e) => '$e'.contains('dừng thử'))));
    expect(sent, isTrue);
  });

  test('submit: nút Gửi mờ mãi thì nhập lại lời nhắc rồi báo GptSendFailed', () async {
    var redo = 0;
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('ed: !!')) return {'ed': true, 'out': false, 'auth': false};
        if (e.contains('const want') && e.contains('!true &&')) redo++;
        if (e.contains('b.click()')) return false;
        if (e.contains("return 'sent'")) return 'typed';
        return null;
      },
    )..pace = 0;
    await expectLater(web.ask('Viết bài', (_) {}), throwsA(isA<GptSendFailed>()));
    expect(redo, greaterThan(5));
  });

  test('qwenClean: bỏ Markdown, giữ hashtag', () {
    expect(qwenClean('## Mẹo hay\n**Đậm** và __gạch__\n#KinhDoanh #MẹoFanpage'), 'Mẹo hay\nĐậm và gạch\n#KinhDoanh #MẹoFanpage');
  });

  test('qwen: viết bài, vẽ ảnh, báo cần đăng nhập; mọi đoạn JS đúng cú pháp', () async {
    final scripts = <String>[];
    var login = false;
    final jpeg = base64Encode([0xFF, 0xD8, 1, 2, 3]);
    var kind = '', polls = 0;
    final web = GptWeb(
      runner: (e) async {
        scripts.add(e);
        if (e.contains('host: location.hostname')) return {'host': 'chat.qwen.ai', 'st': 'complete', 'bx': true};
        // Bắt đầu chạy ngầm trong trang, rồi app đọc dần nhật ký, xong mới lấy kết quả.
        if (e.contains('window.__qlpQ = { log: [] }')) {
          kind = e.contains('"t2i")') ? 't2i' : 't2t';
          polls = 0;
          return true;
        }
        if (e.contains('q.log.slice')) {
          polls++;
          if (polls < 2) return {'n': 1, 'log': ['0.1s bắt đầu $kind'], 'done': false, 'err': ''};
          return {'n': 2, 'log': ['3.0s xong luồng'], 'done': !login, 'err': login ? 'QWEN_LOGIN Please login' : ''};
        }
        if (e == 'window.__qlpQ.done') return kind == 't2i' ? {'image': 'data:image/jpeg;base64,$jpeg'} : {'text': '**Bài viết** hay #shop'};
        if (e.contains("localStorage.getItem('token')")) return '';
        return true;
      },
    )
      ..qwen = true
      ..pace = 0;
    expect(web.name, 'Qwen');
    expect(await web.ask('Viết bài', (_) {}), 'Bài viết hay #shop');
    expect(await web.image('Vẽ ảnh', (_) {}), [0xFF, 0xD8, 1, 2, 3]);
    expect(await web.account(), '');
    login = true;
    await expectLater(web.ask('Viết bài', (_) {}), throwsA(isA<LoginNeeded>()));
    expect(scripts.any((s) => s.contains('chatgpt.com') || s.contains('prompt-textarea')), isFalse); // không đụng trang ChatGPT
    expect(web.diag.any((l) => l.contains('Qwen 0.1s bắt đầu t2i')), isTrue); // nhật ký từng bước vào Chép chẩn đoán
    final node = Process.runSync('which', ['node']).stdout.toString().trim();
    if (node.isEmpty) return;
    for (final s in {...scripts}) {
      final f = File('${Directory.systemTemp.path}/qlp_check.js')..writeAsStringSync('(async () => { return ($s); });');
      final r = Process.runSync(node, ['--check', f.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}\n$s');
    }
  });

  test('qwen: Qwen đứng im thì báo lỗi kèm bước cuối, không chờ mãi', () async {
    final web = GptWeb(
      runner: (e) async {
        if (e.contains('host: location.hostname')) return {'host': 'chat.qwen.ai', 'st': 'complete', 'bx': true};
        if (e.contains('q.log.slice')) return {'n': 1, 'log': e.contains('slice(0)') ? ['5.0s gửi lời nhắc: HTTP 200'] : [], 'done': false, 'err': ''};
        return true;
      },
    )
      ..qwen = true
      ..pace = 0;
    await expectLater(web.image('Vẽ', (_) {}, timeout: const Duration(milliseconds: 300)), throwsA(predicate((e) => '$e'.contains('gửi lời nhắc: HTTP 200'))));
  });
}
