# Ghi chú "có gì mới" cho app Android

App hiện phần này trong hộp "Đã cập nhật bản…" (lấy từ ghi chú bản phát hành trên GitHub).

**Mỗi PR đổi app Android thêm một tệp `.txt` mới ở đây** (tên tuỳ ý, ví dụ `dang-nhieu-anh.txt`). Khi gộp vào main, workflow Android ghép mọi tệp `.txt` mới thêm từ bản trước thành ghi chú của bản mới. Commit nào không kèm tệp ghi chú thì tên commit được liệt kê thêm ở mục "THAY ĐỔI KHÁC" (để không sót thay đổi nào). Logic: `.github/scripts/android-notes.sh`.

Cách viết (chữ thường, không Markdown vì app hiện dạng chữ thuần):
- Chia nhóm `TÍNH NĂNG MỚI`, `CẢI TIẾN`, `SỬA LỖI`; mỗi ý một dòng bắt đầu bằng `• `.
- Tính năng: ở đâu trong app, làm được gì.
- Sửa lỗi: dòng đầu `• Chủ đề: tóm tắt`, rồi 2 dòng riêng `Trước: …` (người dùng thấy lỗi gì, khi nào) và `Sau: …` (nay thế nào). App tô đỏ cả câu Trước, xanh cả câu Sau. Lời của người dùng, không tên hàm, mã lỗi hay tên tệp.
- Chữ quan trọng bọc trong `**…**` (app tô đậm nền vàng); dùng ít, 1–2 cụm mỗi ý.

**Viết lại ghi chú một bản đã phát hành:** thêm hoặc sửa tệp `android-1.0.N.txt` (đúng tên tag). Ở lần build Android kế tiếp trên main, workflow thay phần "có gì mới" của bản `android-1.0.N` bằng nội dung tệp (giữ dòng hướng dẫn cài tay).
