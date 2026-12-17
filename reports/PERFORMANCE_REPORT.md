# PERFORMANCE_REPORT (Agent 3)

Đo trên máy thật: **chưa làm được** (không có thiết bị). Các tối ưu dưới đây dựa trên phân tích mã, kèm test logic khi có thể.

| Hạng mục | Trước | Sau |
|---|---|---|
| Ảnh khách trong hộp thư (`_fillPics`) | tới ~200 request Graph mỗi lần tải lại, không giới hạn song song | giới hạn song song, nhớ kết quả, ngừng khi Facebook báo giới hạn tần suất |
| Tổng quan nhiều Page | 3 request/Page | 1 request gộp/Page (tự quay về 3 nếu bị từ chối), tối đa 3 Page cùng lúc |
| Bình luận | 10 bài × 25 bình luận, không phân trang | theo paging.next có giới hạn trang, ngừng khi bị giới hạn tần suất |
| Lời gọi Baostar services/refill | có thể treo vô hạn | timeout 30s (lệnh tạo đơn giữ không timeout để tránh đơn trùng) |
| Rò bộ nhớ | Timer gptweb sau dispose; TextEditingController bulkpost | huỷ đúng lúc |
| Ghi nháp hàng loạt / nhật ký | ghi song song có thể đè nhau | xếp hàng nối tiếp |

Kích thước APK arm64 release: 22,4 MB (bản 1.0.200 trên Releases: 20,7 MB; tăng do thêm màn mới và build không có Firebase/không cắt giống CI — chưa so cùng điều kiện).
Tốc độ khởi động, CPU, RAM: chưa đo (cần thiết bị + `adb shell am start -W`, Android Studio Profiler).

## Đợt 2
- QA-303: mất mạng khi đọc bình luận không còn chờ ~20 giây × 10 bài mỗi Page; dừng đọc thêm ngay.
- SHA-256 tính dần trong lúc tải (không đọc lại tệp ~22 MB sau khi tải). Chưa đo thời gian thực trên máy.
