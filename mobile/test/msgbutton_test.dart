import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/msgbutton.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final page = FbPage('1', 'Shop', 'pt', '');
  final at = DateTime.utc(2026, 12, 18, 12, 30);

  test('messengerCreative has a real MESSAGE_PAGE button', () {
    final c = messengerCreative('1', 'Xin chào', imageHash: 'h1', now: DateTime.utc(2026));
    final link = (c['object_story_spec'] as Map)['link_data'] as Map;
    expect(link['image_hash'], 'h1');
    expect(link['message'], 'Xin chào');
    expect((link['call_to_action'] as Map)['type'], 'MESSAGE_PAGE');
    expect(((messengerCreative('1', 'A')['object_story_spec'] as Map)['link_data'] as Map).containsKey('image_hash'), isFalse);
  });

  test('scheduled post with button: ad image → creative → story → server keeps the schedule', () async {
    SharedPreferences.setMockInitialValues({});
    final calls = <String>[];
    Map? scheduled;
    client = MockClient((r) async {
      final u = r.url.toString();
      calls.add('${r.method} ${r.url.path}');
      http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
      if (u.contains('/me/permissions')) {
        return j({
          'data': [
            {'permission': 'ads_management', 'status': 'granted'},
          ],
        });
      }
      if (u.contains('/me/adaccounts')) {
        return j({
          'data': [
            {'id': 'act_9', 'account_status': 1},
          ],
        });
      }
      if (u.contains('/act_9/adimages')) {
        return j({
          'images': {
            'a.jpg': {'hash': 'H'},
          },
        });
      }
      if (u.contains('/act_9/adcreatives')) {
        final b = jsonDecode(r.body) as Map;
        expect(((b['object_story_spec'] as Map)['link_data'] as Map)['image_hash'], 'H');
        return j({'id': 'cr1'});
      }
      if (u.contains('/cr1')) return j({'effective_object_story_id': '1_55'});
      if (u.contains('functions/v1/fb-admin')) {
        scheduled = jsonDecode(r.body) as Map;
        return j({'ok': true});
      }
      return http.Response('{}', 404);
    });
    final id = await publishWithButton(page, 'ut', 'Bài', image: [1, 2, 3], at: at, poll: Duration.zero);
    expect(id, '1_55');
    expect(scheduled?['action'], 'post_schedule');
    expect(scheduled?['op'], 'add');
    expect(scheduled?['postId'], '1_55');
    expect(scheduled?['at'], '2026-12-18T12:30:00.000Z');
    expect(calls.any((c) => c.contains('1_55')), isFalse, reason: 'không tự đăng bài hẹn giờ');
  });

  test('missing ads_management: nothing is created, caller falls back', () async {
    SharedPreferences.setMockInitialValues({});
    final calls = <String>[];
    client = MockClient((r) async {
      calls.add(r.url.path);
      return http.Response(jsonEncode({'data': []}), 200);
    });
    await expectLater(publishWithButton(page, 'ut2', 'Bài', at: at, poll: Duration.zero), throwsA(isA<ButtonUnavailable>()));
    expect(calls.where((c) => c.contains('adcreatives')), isEmpty);
  });
}
