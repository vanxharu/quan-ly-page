// Mở từng màn hình với dữ liệu trống: không được lỗi khi vẽ (bản phát hành hiện ô xám). Lỗi "Lên đơn" ở Tài sản của tôi (cust! khi lên đơn tài sản).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/activity.dart';
import 'package:quanlypage/api.dart';
import 'package:quanlypage/assets.dart';
import 'package:quanlypage/automation.dart';
import 'package:quanlypage/bank.dart';
import 'package:quanlypage/baostar.dart';
import 'package:quanlypage/botsettings.dart';
import 'package:quanlypage/bulkpost.dart';
import 'package:quanlypage/comments.dart';
import 'package:quanlypage/dashboard.dart';
import 'package:quanlypage/flows.dart';
import 'package:quanlypage/goldtime.dart';
import 'package:quanlypage/insights.dart';
import 'package:quanlypage/main.dart';
import 'package:quanlypage/more.dart';
import 'package:quanlypage/orderdetail.dart';
import 'package:quanlypage/pagestats.dart';
import 'package:quanlypage/post.dart';
import 'package:quanlypage/posts.dart';
import 'package:quanlypage/pricelist.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final p = FbPage('P', 'Shop', 't', '');
  final screens = <String, Widget Function()>{
    'own order': () => NewOrderScreen(
      ownPage: p,
      own: true,
      link: 'https://facebook.com/P\nhttps://facebook.com/P/posts/1',
    ),
    'own order many pages': () =>
        const NewOrderScreen(own: true, link: 'https://facebook.com/P'),
    'order': () => const NewOrderScreen(),
    'pick': () => const NewOrderScreen(pickOnly: true, platform: 'Facebook'),
    'assets': () => const AssetsScreen(),
    'bulk': () => const BulkScreen(),
    'quick': () => const QuickRepliesScreen(),
    'activity': () => const ActivityScreen(),
    'botsettings': () => const BotSettingsScreen(),
    'flows': () => const FlowsScreen(),
    'settings': () => const SettingsScreen(),
    'post': () => const PostScreen(),
    'bulkpost': () => const BulkPostScreen(),
    'posts': () => const PostsScreen(),
    'scheduled': () => const PostsScreen(scheduled: true),
    'pricelist': () => const PriceListScreen(),
    'golden': () => const GoldenHoursScreen(),
    'followup': () => const FollowupScreen(),
    'donenotify': () => const DoneNotifyScreen(),
    'banklog': () => const BankLogScreen(),
    'diag': () => const DiagScreen(),
    'dashboard': () => const DashboardScreen(),
    'insights': () => const InsightsScreen(),
    'insights page': () => InsightsScreen(page: p),
    'comments': () => const CommentsScreen(),
    'automation': () => const AutomationScreen(),
    'orders': () => const OrdersScreen(),
    'more': () => const MoreScreen(),
    'order detail': () => const OrderDetailScreen({'providerOrderId': 5, 'svcStatus': 'In progress', 'refillable': true}, ''),
    'page detail': () => PageDetailScreen(page: p, unread: 2),
    'page detail nums': () => PageDetailScreen(
      page: p,
      nums: PageNums()
        ..followers = 1200
        ..fans = 900
        ..followDay = 3
        ..fanDay = -1
        ..stars = 4.8
        ..ratings = 25,
    ),
  };
  for (final e in screens.entries) {
    testWidgets('mở màn hình không lỗi: ${e.key}', (t) async {
      SharedPreferences.setMockInitialValues({});
      session.token = 'x';
      session.allPages = [p];
      session.vault = Vault([], {}, '', '');
      final errs = <String>[];
      final old = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.library == 'widgets library' || d.library == 'rendering library')
          errs.add(
            '${d.exception}\n${d.stack.toString().split('\n').take(3).join('\n')}',
          );
      };
      await t.pumpWidget(MaterialApp(home: e.value()));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      FlutterError.onError = old;
      if (errs.isNotEmpty) fail('${e.key}: ${errs.first}');
    });
  }
}
