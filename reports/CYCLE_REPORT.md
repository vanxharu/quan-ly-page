# CYCLE_REPORT

Giờ theo Việt Nam (UTC+7). Từ 16:02 đến 17:22 đội bị dừng ~80 phút do chạm giới hạn sử dụng của Claude; hai subagent (QA vòng 2, Debugger vòng 2) bị ngắt giữa chừng, phần việc đã commit/ghi được Tech Lead kiểm và gộp.

| Chu kỳ | Thời gian | Lỗi phát hiện | Đã sửa | Tồn | Chức năng mới | Test | Build APK |
|---|---|---|---|---|---|---|---|
| 1 – Phân tích | 15:31–15:45 | 24 (QA vòng 1) | 0 | 24 | – | 124 xanh (cơ sở) | Lỗi: Maven 429 (môi trường) |
| 2 – Sửa nền tảng + Fanpage | 15:45–15:58 | 0 | 14 (4 HIGH) | 10 | Tổng quan, Nhật ký, Xoá bình luận | 163 xanh | Sửa môi trường (mirror), build arm64 **thành công** |
| 3 – Nâng cao | 15:58–16:05 (+ gián đoạn) | 0 | 8 (QA-012..019, 020) | 4 | Đăng nhiều ảnh; tổng Dashboard; nhật ký bài | 188 xanh | – |
| 4 – QA lại | 17:22–17:26 | 6 (QA-101..106) | 6 | 4 | – | 221 xanh | – |
| 5 – Rà soát hồi quy | 17:26–17:32 | 1 (TL-001 mất nháp khi phiên hết hạn) | 2 (TL-001, QA-016) | 3 | – | 221 xanh | 3 APK (arm64, armeabi-v7a, x86_64) **thành công** |
| 6 – Tổng kết | 17:32– | – | – | 3 (QA-010, 022, 024) | – | 221 xanh | Build cuối vào `release/` |

Việc cần tiếp tục: kiểm trên điện thoại thật (danh sách ở FINAL_REPORT.md), quyết QA-010 (bắt buộc keystore khi build release), QA-022, QA-024.

## Đợt 2 (dự kiến 60 phút; thực tế 19:02–19:40 giờ VN, ~38 phút, 3 chu kỳ)

| Chu kỳ | Lỗi phát hiện | Đã sửa | Tồn | Chức năng mới | Test | Build APK |
|---|---|---|---|---|---|---|
| 1 – QA tìm lỗi, Debugger sửa | 8 (QA-201..208) | 10 (201..208 + tồn QA-016, QA-022) | 2 (QA-010, 024) | So SHA-256 APK cập nhật; màn "không tải được bình luận" | 221 → 236 xanh | Lần 1 lỗi: Maven Central trả 429 (môi trường) |
| 2 – QA kiểm lại + lỗi mới, Debugger sửa | 11 (QA-301..308, 401..403) + 1 chỗ QA-201 chưa đạt | 12 | 2 (QA-010, 024) | – | 236 → 249 xanh | Đổi nguồn thư viện sang bản sao Maven Central của Google (chỉ ở máy build, không đổi repo) → build 3 APK thành công |
| 3 – QA rà phần còn lại | 7 (QA-501..503, 601..604) | 6 (QA-601 chỉ sửa phía app) | QA-601 phía PC/máy chủ, QA-024, QA-010 | – | 249 → 255 xanh | 3 APK 1.0.902 thành công |

Ghi chú thời gian: báo cáo bản đầu ghi nhầm "hết 60 phút" khi mới dùng ~25 phút; đã đính chính với Văn và chạy thêm chu kỳ 3.

Việc cần tiếp tục: kiểm trên điện thoại thật; QA-601 phía PC (`js/services.js`) và máy chủ (`server/fb-admin.ts`) — ngoài phạm vi Android; QA-024 (phân trang hộp thư); các ghi chú nhỏ ở cuối BUG_TRACKER.md.
