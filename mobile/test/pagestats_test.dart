import 'package:flutter_test/flutter_test.dart';
import 'package:quanlypage/pagestats.dart';

void main() {
  test('tình trạng Page: token hỏng trước, rồi bài hẹn đăng lỗi, rồi lỗi tải', () {
    expect(pageState(null).$1, 'Đang tải…');
    expect(pageState(PageNums()).$1, 'Hoạt động tốt');
    expect(pageState(PageNums()..schedErr = 2).$1, '2 bài hẹn đăng lỗi');
    expect(pageState(PageNums()..schedErr = 2..tokenBad = true).$1, 'Token hết hạn');
    expect(pageState(PageNums()..error = 'x').$1, 'Lỗi tải số liệu');
  });
  test('lần đầu: chưa có hôm qua, chưa có mốc tháng', () {
    final h = <String, dynamic>{};
    final d = snapshotDeltas(h, DateTime(2026, 12, 21, 9), 100, 50);
    expect((d.followDay, d.fanDay, d.followMonth), (null, null, null));
    expect(h['2026-12-21'], [100, 50]);
  });
  test(
    'so với ngày gần nhất trước hôm nay; tăng tháng so với cuối tháng trước',
    () {
      final h = <String, dynamic>{
        '2026-11-30': [80, 40],
        '2026-12-05': [90, 45],
        '2026-12-19': [98, 52],
      };
      final d = snapshotDeltas(h, DateTime(2026, 12, 21), 100, 50);
      expect((d.followDay, d.fanDay, d.followMonth), (2, -2, 20));
    },
  );
  test(
    'mở nhiều lần trong ngày: vẫn so với hôm trước, không so với chính hôm nay',
    () {
      final h = <String, dynamic>{
        '2026-12-20': [95, 50],
        '2026-12-21': [97, 50],
      };
      expect(
        snapshotDeltas(h, DateTime(2026, 12, 21, 20), 99, 51).followDay,
        4,
      );
    },
  );
  test('chưa có ngày tháng trước: lấy ngày sớm nhất trong tháng; giữ tối đa 40 ngày', () {
    final h = <String, dynamic>{
      for (var i = 1; i <= 45; i++)
        '2026-0${i <= 30 ? 7 : 8}-${(i <= 30 ? i : i - 30).toString().padLeft(2, '0')}':
            [i, i],
    };
    snapshotDeltas(h, DateTime(2026, 8, 16), 50, 50);
    expect(h.length, 40);
    final g = <String, dynamic>{
      '2026-12-03': [90, 1],
    };
    expect(snapshotDeltas(g, DateTime(2026, 12, 21), 100, 1).followMonth, 10);
  });
}
