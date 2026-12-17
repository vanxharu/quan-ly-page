# QA_REPORT (Agent 2 – QA)

## Phương pháp và giới hạn
- Kiểm thử độc lập bằng đọc mã + test đơn vị/widget (`flutter test`) + `flutter analyze` + build APK thật.
- **Không có thiết bị/máy ảo Android** → KHÔNG kiểm được: giao diện thật từng màn, nút bấm trên máy, đăng nhập Facebook thật, logcat/crash runtime, mất mạng thật, khôi phục sau khi bị đóng đột ngột, hiệu năng trên máy. Những mục này ghi "chưa kiểm", không ghi "đạt".

## Vòng 1 (15:35–15:40)
Rà toàn bộ `lib/`, manifest, Kotlin: 24 lỗi (0 CRITICAL, 4 HIGH, 10 MEDIUM, 10 LOW). Đã kiểm và không thấy lỗi: token lưu bằng secure storage, không print token, Graph timeout 20s, mã 190 xử lý, giới hạn hẹn giờ 10 phút–75 ngày, manifest không cleartext, receiver không exported.

## Vòng 2 (16:00–16:05, kiểm lại sau sửa)
- Viết `test/qa_round2_test.dart` (33 test) kiểm lại QA-001/002/003/008/021 và code mới (dashboard, activity, comments).
- Phát hiện 6 lỗi mới QA-101..106 (2 MEDIUM, 4 LOW) → Agent 3 (Tech Lead đảm nhiệm) đã sửa, bỏ skip, test xanh.
- Ghi chú: phiên QA vòng 2 bị ngắt do giới hạn sử dụng trước khi gửi báo cáo chữ; bằng chứng là tệp test và các ca skip nó để lại.

## Kết quả test
| Thời điểm | Số test | Kết quả |
|---|---|---|
| Đường cơ sở (main 563f6cd) | 124 | xanh |
| Sau chu kỳ 2 | 163 | xanh |
| Sau chu kỳ 3 | 188 | xanh |
| Sau QA vòng 2 + sửa | 221 | xanh |
`flutter analyze`: 0 error, 0 warning (49 info, đều có từ trước hoặc cùng loại deprecated).

## Đợt 2
- 3 lượt QA độc lập bằng subagent riêng (chỉ đọc `lib/`, thêm test `qa3_*.dart`): `qa3_api_test.dart` (2 test, thất bại trên mã cũ → xanh sau sửa), `qa3_verify_round2_test.dart` (4), `qa3_verify_cycle2_test.dart` (9). Debugger thêm `round3_test.dart` (13).
- Lượt kiểm lại 1: 9/10 bản sửa đạt, QA-201 thiếu `flows` save/remove → sửa lại, lượt 2 xác nhận.
- Lượt kiểm lại 2: 9/10 đạt, QA-304 gây lại lỗi cũ (QA-403) → sửa; QA-401, QA-402 mới → sửa, có test.
- Toàn bộ: 255/255 test xanh (chu kỳ 3 thêm `qa5_test.dart`, `qa5_verify_test.dart`). Chưa kiểm trên thiết bị thật (xem FINAL_REPORT.md).
