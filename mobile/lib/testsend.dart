// "Gửi thử": gửi qua Page về Messenger của chính bạn (hội thoại của bạn với Page) để xem đúng như khách thấy.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'main.dart';
import 'theme.dart';

Future<void> sendMessageTo(Conversation c, Map message) => fbPost('/${c.page.id}/messages', c.page.token, {
  'recipient': {'id': c.customerId},
  'messaging_type': 'RESPONSE',
  'message': {...message, 'metadata': 'mabot'}, // tin thử: máy chủ bỏ qua, bot không im lặng với bạn
});

/// Giống máy chủ (fb-admin profile): reply = bot gửi đúng chữ này, text = như khách gõ (từ khoá).
String menuPayload(Map m) => switch (m['type']) {
  'flow' => 'FLOW:${m['value']}',
  'reply' => 'REPLY:${'${m['value']}'.characters.take(990)}',
  _ => 'TEXT:${m['value']}',
};

/// Nút bấm của menu cố định → tin nút (tối đa 3 nút một tin) để thử bấm như khách.
List<Map> menuMessages(List<Map> all) {
  // Như máy chủ: link sai bị Facebook từ chối cả tin → bỏ riêng mục đó.
  final items = all.where((m) => m['type'] != 'url' || RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch('${m['value']}'.trim())).toList();
  return [
    for (var i = 0; i < items.length; i += 3)
      {
        'attachment': {
          'type': 'template',
          'payload': {
            'template_type': 'button',
            'text': i == 0 ? '[Thử] Menu cố định' : '[Thử] Menu (tiếp)',
            'buttons': [
              // Nút của tin nút chỉ nhận tên tối đa 20 ký tự (menu cố định cho 30).
              for (final m in items.skip(i).take(3))
                m['type'] == 'url'
                    ? {'type': 'web_url', 'title': '${m['title']}'.characters.take(20).toString(), 'url': '${m['value']}'.trim()}
                    : {'type': 'postback', 'title': '${m['title']}'.characters.take(20).toString(), 'payload': menuPayload(m)},
            ],
          },
        },
      },
  ];
}

/// Câu hỏi gợi ý → nút trả lời nhanh (Messenger cắt tiêu đề 20 ký tự).
Map iceMessage(List<Map> qs) => {
  'text': '[Thử] Câu hỏi gợi ý',
  'quick_replies': [
    for (final q in qs.take(13))
      {
        'content_type': 'text',
        'title': '${q['question']}'.characters.take(20).toString(),
        'payload': '${q['flow_id'] ?? ''}'.isNotEmpty
            ? 'FLOW:${q['flow_id']}'
            : '${q['text'] ?? ''}'.isNotEmpty
            ? 'REPLY:${'${q['text']}'.characters.take(990)}'
            : 'TEXT:${q['question']}',
      },
  ],
};

class TestSend {
  static String _key(FbPage p) => 'testTo_${p.id}';
  static String? _myName;
  static void forget() => _myName = null;

  /// Hội thoại của bạn với Page: nhớ lần trước; chưa có thì tìm theo tên Facebook, không thấy thì cho chọn.
  static Future<Conversation?> target(BuildContext context, FbPage page, {bool pick = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key(page));
    if (saved != null && !pick) {
      final j = jsonDecode(saved) as Map;
      return Conversation(page, '', '', '${j['psid']}', '${j['name']}', DateTime.now(), 0);
    }
    final list = await loadConversations(page, limit: 100);
    _myName ??= '${(await fbGet('/me', session.token!, {'fields': 'name'}))['name'] ?? ''}';
    final mine = list.where((c) => c.customerName.trim().toLowerCase() == _myName!.trim().toLowerCase()).toList();
    Conversation? me = !pick && mine.length == 1 ? mine.first : null;
    if (me == null && context.mounted) {
      me = await showModalBottomSheet<Conversation>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => SizedBox(
          height: MediaQuery.of(ctx).size.height * .7,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Chọn hội thoại của bạn với Page (nhắn Page 1 tin từ tài khoản cá nhân nếu chưa thấy)'),
              ),
              Expanded(
                child: ListView(
                  children: [
                    for (final c in [...mine, ...list.where((c) => !mine.contains(c))])
                      ListTile(leading: avatar(c.pic, c.customerName), title: Text(c.customerName), onTap: () => Navigator.pop(ctx, c)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (me != null) await prefs.setString(_key(page), jsonEncode({'psid': me.customerId, 'name': me.customerName}));
    return me;
  }

  /// Gửi thử; lỗi ngoài 24 giờ thì nhắc nhắn Page một tin trước.
  static Future<void> run(BuildContext context, FbPage page, Future<void> Function(Conversation me) send, {bool pick = false}) async {
    final m = ScaffoldMessenger.of(context);
    // Gọi từ bảng trượt (sửa từ khoá): snack nằm dưới bảng, không thấy → báo bằng hộp thoại.
    final inSheet = ModalRoute.of(context) is! PageRoute;
    void again() {
      if (context.mounted) run(context, page, send, pick: true);
    }

    void show(String text, {bool retry = false}) {
      if (inSheet && context.mounted) {
        bsDialog(
          context: context,
          builder: (c) => AlertDialog(
            content: Text(text),
            actions: [
              if (retry)
                TextButton(
                  onPressed: () {
                    Navigator.pop(c);
                    again();
                  },
                  child: const Text('Đổi người nhận'),
                ),
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK')),
            ],
          ),
        );
        return;
      }
      m.showSnackBar(
        SnackBar(
          duration: Duration(seconds: retry ? 8 : 4),
          content: Text(text),
          action: retry ? SnackBarAction(label: 'Đổi người nhận', onPressed: again) : null,
        ),
      );
    }

    Conversation? me;
    try {
      me = await target(context, page, pick: pick);
      if (me == null) return;
      await send(me);
      show('Đã gửi thử tới ${me.customerName}. Mở Messenger để xem.');
    } catch (e) {
      final outside = e is ApiError && (e.code == 10 || e.code == 551 || e.message.contains('outside'));
      show(
        outside
            ? 'Không gửi được tới ${me?.customerName ?? 'bạn'}: Facebook chỉ cho Page nhắn trong 24 giờ kể từ tin cuối người đó nhắn. Nhắn Page 1 tin rồi thử lại, hoặc đổi người nhận.'
            : 'Gửi thử lỗi: ${friendlyError(e)}',
        retry: true,
      );
    }
  }
}

/// Nút "Gửi thử" dùng chung. Giữ lâu để đổi người nhận.
class TestButton extends StatelessWidget {
  final FbPage? page;
  final Future<void> Function(Conversation me) send;
  const TestButton({super.key, required this.page, required this.send});
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.send_to_mobile_outlined, size: 18),
    label: const Text('Gửi thử'),
    onPressed: page == null ? null : () => TestSend.run(context, page!, send),
    onLongPress: page == null ? null : () => TestSend.run(context, page!, send, pick: true),
  );
}
