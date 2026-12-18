# FINAL_REPORT — Đội 3 agent, app Android "Quản lý Page"

Thời gian: 17/12/2026, 15:31–18:31 (giờ VN). Gián đoạn ~80 phút (16:02–17:22) do chạm giới hạn sử dụng Claude.
Nhánh: `claude/project-thread-n7bckd`. Checkpoint rollback: tag `checkpoint-truoc-doi-3-agent-20261217` = commit `563f6cd` (main lúc bắt đầu).

## Cách đội vận hành (nói thật)
- 3 subagent Claude thật (Agent tool), chạy song song trên 3 git worktree/nhánh riêng (`agent1/dev`, `agent2/qa`, `agent3/fix`), mỗi agent một tập file riêng để không sửa trùng. Tech Lead (phiên chính) gộp, chạy test, build APK.
- Sau gián đoạn, vòng QA 2 và Debugger 2 bị ngắt giữa chừng; Tech Lead kiểm phần đã có, rồi tự đảm nhận vai Debugger (sửa QA-101..106, TL-001, QA-016) theo tuần tự.

## Kết quả
- **31 lỗi phát hiện, 28 đã sửa, 3 tồn** (không còn CRITICAL/HIGH). Chi tiết: BUG_TRACKER.md.
- **Tính năng mới:** Tổng quan các Page; Nhật ký hoạt động; Xoá bình luận; Đăng nhiều ảnh (tối đa 10) trong một bài, cả hẹn giờ.
- **Test:** 124 → 221, xanh hết. `flutter analyze`: 0 error, 0 warning.
- **APK:** build release thành công 3 bản (arm64-v8a 22,5 MB, armeabi-v7a 20,5 MB, x86_64 23,9 MB), package `com.vanxharu.quanlypage` không đổi, versionName 1.0.900. Đã kiểm bằng `aapt2` (package, version, SDK) và `apksigner` (ký hợp lệ — khoá DEBUG, xem release/README.md).

## KHÔNG kiểm được (không có thiết bị / máy ảo / tài khoản thật)
- Cài APK, mở app, logcat, crash runtime, khởi động sau khi bị đóng đột ngột.
- Giao diện thật của các màn mới (Tổng quan, Nhật ký, lưới nhiều ảnh, hàng 5 nút bình luận trên màn hẹp).
- Gọi Graph thật: request gộp của Tổng quan, đăng nhiều ảnh (`temporary=true` khi hẹn giờ), xoá bình luận, ảnh người bình luận.
- Thông báo chuyển khoản thật từ app ngân hàng sau khi đổi cách nhận diện.
Không được coi các mục trên là "đã hoạt động" cho tới khi thử trên máy.

## Đề nghị kiểm trên máy (sau khi gộp và CI build bản ký thật)
1. Mở Menu › Tổng quan các Page, kéo tải lại. 2. Đăng bài 3 ảnh ngay và hẹn giờ. 3. Xoá 1 bình luận thử. 4. Bật chế độ máy bay rồi gửi tin: thông báo lỗi phải là "Mất kết nối mạng, thử lại." và không có chuỗi `access_token`. 5. Nhận 1 chuyển khoản thử.

## Tồn đọng
QA-010 (bắt buộc keystore khi build release — cần chủ dự án quyết), QA-022 (SHA-256 khi tự cập nhật), QA-024 (phân trang hộp thư).

---

# Đợt 2 — 17/12/2026, 19:02–19:40 (giờ VN), dùng ~38/60 phút

Nhánh `claude/project-thread-mrgqib`. Rollback: mỗi chu kỳ một commit (`cdb782b`, `9b2440d`, `cdcb973`) trên nền `7bac4c2` (main lúc bắt đầu); revert từng commit là quay lại được.

## Cách đội vận hành (nói thật)
- Agent 2 (QA) là subagent Claude thật, chạy 3 lượt độc lập: chỉ được đọc `lib/` và thêm tệp test `qa3_*`, không sửa code app.
- Agent 1 (Dev) và Agent 3 (Debugger) do Tech Lead (phiên chính) làm tuần tự, không chạy song song. Chia file: QA chỉ ghi `test/qa3_*`, Tech Lead ghi `lib/` và `test/round3_test.dart`. Không đụng `posts.dart` (PR 150).

## Kết quả
- **26 lỗi mới phát hiện, 24 sửa hẳn**, QA-601 sửa phần của app, QA-603 tồn; thêm 2 lỗi tồn đợt 1 đã sửa (QA-016, QA-022). Trong app Android không còn CRITICAL/HIGH. Tồn: QA-601 phía PC/máy chủ (PC bấm "Thử lại" vẫn có thể tạo đơn Baostar trùng sau khi rớt mạng — cần sửa `js/services.js`, `server/fb-admin.ts`), QA-603, QA-010 (giữ nguyên theo quyết định của Văn), QA-024 (hộp thư lấy tối đa 300 hội thoại do máy chủ giới hạn).
- Nặng nhất đã sửa: rớt mạng khiến app tự gửi lại thao tác đã chạy (kịch bản gửi khách 2 lần, lưu kịch bản 2 bản), đơn Baostar trùng (trừ tiền 2 lần) khi rớt mạng lúc tạo đơn, hẹn bài có nút ra 2 bài, nháp Tạo nhiều bài có thể mất khi app bị tắt.
- **Tính năng:** đợt này ưu tiên sửa lỗi, không thêm tính năng lớn. Cải tiến: so SHA-256 khi cập nhật app; màn Bình luận báo rõ khi không tải được.
- **Test:** 221 → 255, xanh hết. `flutter analyze`: 0 error, 0 warning.
- **APK:** 3 bản release 1.0.902 (bản cuối; 1.0.901 là bản giữa đợt) build thành công, kiểm bằng `aapt2` + `apksigner` (ký khoá DEBUG). Xem `release/README.md`.

## KHÔNG kiểm được (không có điện thoại / máy ảo / tài khoản thật)
- Cài APK, mở app, logcat, crash runtime.
- Gọi thật máy chủ bot và Graph: chạy kịch bản khi rớt mạng, hẹn bài có nút, gắn nhãn, đăng ký thông báo.
- Tải bản cập nhật thật và so SHA-256 trên máy (chỉ test bằng vector chuẩn và tệp 3 MB).
- QA-403 chỉ kiểm bằng đọc code (màn chat cần WebView/máy thật).

---

# Đợt ổn định 3 — 17/12/2026, 23:06–02:06 (giờ VN)

Nhánh `claude/project-thread-e2jvm4`, PR 161. Một phiên Claude làm tuần tự (không dùng subagent). Rollback: revert PR 161 (mỗi lỗi một commit nhỏ).

## Kết quả
- **15 lỗi phát hiện, 15 đã sửa** (2 HIGH, 7 MEDIUM, 6 LOW), chi tiết R4-01..R4-15 trong BUG_TRACKER.md. Ưu tiên đúng như yêu cầu: tính năng có sẵn chạy ổn định, không thêm tính năng lớn.
- Nặng nhất: (1) hai lần lưu dữ liệu chung cùng lúc làm mất đơn vừa tạo khỏi danh sách Đơn hàng (R4-11); (2) tính năng chọn Page gộp tối nay làm đơn của Page bị bỏ chọn không nhắn được khách (R4-01) và có thể ẩn nhầm Page (R4-05); (3) rớt mạng đúng lúc gửi làm đăng bài, hẹn giờ, bài có nút, tin chat, trả lời bình luận, gửi hàng loạt bị ra 2 lần (R4-02/03/04/08/09/14).
- **Test:** 261 → 282 (thêm 21 test của đợt này), sau khi gộp main có PR 158–160 là 289, xanh hết. `flutter analyze`: 0 error, 0 warning (main trước đó có 1 warning).
- Ghi chú cho người dùng: `mobile/whatsnew/on-dinh-dot-3.txt` (Trước/Sau).
- CI main của #157 đỏ ở bước tạo GitHub Release do GitHub trả HTTP 500 (test và build đều qua); bản 1.0.321 không được phát hành, lần gộp kế tiếp tạo bản mới gồm cả thay đổi đó.

## KHÔNG kiểm được (không có điện thoại / máy ảo / tài khoản thật)
- Cài APK, mở app, giao diện thật của Cài đặt › Page đang quản lý.
- Graph thật: `/{page}/scheduled_posts` trả `scheduled_publish_time` (đã xử lý dạng số và chuỗi giờ), `/{comment}/comments` có `from` của Page, bật lại `is_published` lần 2 cho cùng bài.
- Tình huống rớt mạng thật lúc đăng / gửi / lưu: chỉ giả lập bằng MockClient.
- R4-07, R4-08, R4-13, R4-15 chỉ kiểm bằng đọc code.

## Đề nghị thử trên máy
1. Cài đặt › Page đang quản lý: bỏ chọn 1 Page có đơn đang chờ, rồi mở Đơn hàng › chi tiết đơn › Nhắn khách. 2. Bật chế độ máy bay ngay sau khi bấm Đăng (bài chữ) rồi tắt: app phải báo "đã đăng" hoặc "có thể vẫn đã lên", không mời thử lại. 3. Mở Cài đặt ngay khi vừa mở app: các ô Page phải được tick. 4. Tạo đơn từ báo giá rồi kéo xuống cập nhật trạng thái ngay: đơn vừa tạo phải còn trong danh sách.

---

# Đợt ổn định 4 — 18/12/2026, từ 06:30 (giờ VN)

Nhánh `claude/project-thread-mshtz4`. Một phiên Claude làm tuần tự (không dùng subagent). Rollback: revert PR (mỗi lỗi một commit nhỏ).

## Kết quả
- **8 lỗi phát hiện, 8 đã sửa** (1 HIGH, 1 MEDIUM, 6 LOW), chi tiết R5-01..R5-08 trong BUG_TRACKER.md. Tập trung vào lỗi ghi nhận chưa sửa của đợt 3 và hai tính năng mới gộp tối qua chưa được rà (#158 chọn nhiều bài để xoá, #160 Tổng quan & số liệu).
- Nặng nhất: số điện thoại "+84…" trong thông báo ví bị đọc thành số tiền khi tự nhận chuyển khoản (R5-01), và Bảng giá bán đè mất gói PC vừa thêm (R5-02).
- **Test:** 289 → 293, xanh hết. `flutter analyze`: 0 error, 0 warning.
- Ghi chú cho người dùng: `mobile/whatsnew/on-dinh-dot-4.txt` (Trước/Sau).
- Không build APK trong đợt (máy không có Android SDK); CI build khi gộp.

## KHÔNG kiểm được
- Thông báo ví thật có số +84 (chỉ thử bằng chuỗi mẫu).
- R5-02, R5-03, R5-04, R5-06, R5-08 chỉ kiểm bằng đọc code (cần máy thật / PC sửa cùng lúc).

## Đề nghị thử trên máy
1. Đăng bài › giữ lâu 1 bài để chọn, bấm nút Quay lại: phải thôi chọn, không thoát. 2. Khung chat › Đánh dấu là khách hàng, quay ra danh sách, bấm Hoàn tác: nhãn phải mất. 3. Mở Bảng giá bán trên điện thoại, thêm gói trên PC, rồi sửa 1 gói khác trên điện thoại: gói PC vừa thêm phải còn.

## Đợt 4 – thêm 15 phút (18/12/2026, từ 07:06 giờ VN)
- 1 lỗi phát hiện, 1 đã sửa: R5-09 (MEDIUM) bài có nút đã lên lịch bị xoá trên Facebook thì không huỷ được, nằm mãi trong "Đã lên lịch".
- Test 293 → 295, xanh hết. `flutter analyze`: 0 error, 0 warning. Ghi chú: `mobile/whatsnew/huy-bai-co-nut.txt`.

## Đợt 4 – thêm 15 phút lần 2 (18/12/2026, từ 08:08 giờ VN)
- 1 lỗi phát hiện, 1 đã sửa: R5-10 (MEDIUM) nhãn / ghi chú khách sửa trên điện thoại đè mất phần PC vừa thêm.
- Test 295 → 297, xanh hết. `flutter analyze`: 0 error, 0 warning. Ghi chú: `mobile/whatsnew/nhan-ghi-chu-khong-de.txt`.

## Đợt 4 – thêm 30 phút (18/12/2026, từ 09:58 giờ VN)
- Rà phần mới gộp PR 164, 166, 167: không thấy lỗi.
- 1 lỗi phát hiện, 1 đã sửa: R5-11 (MEDIUM) hai lần lưu sát nhau vào cùng phần cài đặt (svc, tpl) làm mất thay đổi lần trước.
- Test 306, xanh hết. `flutter analyze`: 0 error, 0 warning. Ghi chú: `mobile/whatsnew/luu-kho-cung-luc.txt`.

## Đợt 4 – thêm 60 phút (18/12/2026, 10:20–11:20 giờ VN)
- Rà phần mới gộp PR 169 (điền đơn tự động) và các màn Đơn hàng, Hộp thư, Thông báo, Gửi hàng loạt, Kịch bản bot, Bình luận, Bài viết.
- 13 lỗi phát hiện, 13 đã sửa (R5-12 → R5-24). Nặng nhất: R5-12 (HIGH) số lượng hàng triệu điền sai, R5-14 (HIGH) so trùng link sai (lỡ cảnh báo trùng đơn, bỏ sót link YouTube khi tạo hàng loạt).
- Cải tiến (Văn yêu cầu thêm): Bình luận có nút lọc "Chưa trả lời"; Đơn hàng tìm được theo link (dán nguyên link m./www. vẫn khớp).
- Test 306 → 317, xanh hết. `flutter analyze`: 0 error, 0 warning. Ghi chú: `mobile/whatsnew/on-dinh-60-phut.txt`.
- Ghi nhận chưa sửa: bảng kịch bản trên máy chủ chưa tách theo tài khoản; máy đã cài APK dựng tay 1.0.90x cần cài lại bản mới một lần để nhận cập nhật tự động.
- Đề nghị thử trên máy: khách nhắn "2.500.000 view" rồi Tạo đơn; gửi link m.facebook.com và www.facebook.com cùng bài; báo giá đã thu có hẹn giờ › Tạo đơn.
