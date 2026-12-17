# TEAM_STATUS (đợt 2, cập nhật cuối đợt)

| Agent | Trạng thái |
|---|---|
| Agent 1 – Dev | Đợt này không mở tính năng lớn: ưu tiên sửa lỗi theo quy tắc "có lỗi thì sửa trước". Thêm: so SHA-256 khi cập nhật app, trạng thái lỗi rõ ở màn Bình luận. |
| Agent 2 – QA | 3 lượt kiểm độc lập (subagent riêng, chỉ được thêm tệp test `qa3_*`, không sửa `lib/`): tìm 26 lỗi mới, xác nhận lại các bản sửa, viết 14 test. |
| Agent 3 – Debugger | Tech Lead (phiên chính) đảm nhận tuần tự: sửa 27 lỗi, viết `round3_test.dart`. |

- Thời gian: ~38/60 phút, 3 chu kỳ (bản trước ghi nhầm 60/60).
- Lỗi CRITICAL tồn: 0 · HIGH tồn: 1 phía PC/máy chủ (QA-601, ngoài phạm vi Android; app đã chặn phần của mình) · MEDIUM tồn: 1 (QA-010, giữ nguyên theo quyết định của Văn) · LOW tồn: 1 (QA-024).
- Build: 3 APK release (ký debug), 255/255 test xanh, `flutter analyze` 0 error / 0 warning.
