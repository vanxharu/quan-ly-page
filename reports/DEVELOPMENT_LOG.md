# DEVELOPMENT_LOG (Agent 1 – Dev, Tech Lead gộp)

| Giờ (VN) | Việc | File |
|---|---|---|
| 15:40–15:58 | **Tổng quan các Page**: thẻ mỗi Page (người theo dõi, bài lên lịch + bài kế tiếp, bài gần nhất, bình luận 24h), tải tối đa 3 Page song song, lỗi riêng từng Page, cảnh báo token lỗi / không có lịch 24h / 3 ngày chưa đăng. Mục đầu ở Menu. | `lib/dashboard.dart`, `lib/pageapi.dart`, `lib/more.dart` |
| 15:40–15:58 | **Nhật ký hoạt động**: lưu trên máy (500 dòng), lọc theo loại/Page, xoá. Ghi khi trả lời/thích/ẩn/nhắn riêng/xoá bình luận. | `lib/activity.dart`, `lib/comments.dart` |
| 15:40–15:58 | **Xoá bình luận** (DELETE /{comment-id}, hỏi xác nhận); ảnh người bình luận không còn token trong URL. | `lib/comments.dart`, `lib/pageapi.dart` |
| 15:58 | Tech Lead hợp nhất `cleanErr` → `friendlyError`, áp dụng cho 47 chỗ hiện lỗi ở 11 file. | nhiều file |
| 16:00–16:05 | **Đăng nhiều ảnh (tối đa 10) trong một bài** qua Graph: tải ảnh `published=false` rồi `/feed` với `attached_media`; hỗ trợ hẹn giờ; nháp cũ 1 ảnh vẫn đọc được. 1 ảnh giữ đường cũ. | `lib/post.dart`, `lib/pageapi.dart` |
| 16:00–16:05 | Ghi nhật ký khi đăng/hẹn/sửa/xoá/đổi giờ/đăng ngay bài. | `lib/post.dart`, `lib/posts.dart` |
| 16:00–16:05 | Tổng quan: dòng tổng đầu màn; 1 request gộp mỗi Page (tự quay về 3 request nếu Facebook từ chối). | `lib/dashboard.dart`, `lib/pageapi.dart` |

Giữ nguyên: đăng qua web fb.com, tạo bài bằng ChatGPT web, Business Suite (Business Suite chỉ nhận ảnh đầu khi chọn nhiều ảnh, có ghi chú trên màn).
Không xin quyền Facebook mới. Không thêm/nâng thư viện. Không đổi package/applicationId.
