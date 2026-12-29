package com.vanxharu.quanlypage

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/// Màn hình trống: mở app khác rồi tự đóng ngay. Android chặn app ở nền mở màn hình mới, trừ khi app vừa đóng một màn hình
/// của mình trong 10 giây (Android làm vậy nhưng tài liệu không ghi, máy nào chặn thì người dùng quay lại bấm Điền bài lần nữa):
/// nhờ vậy đổi Page trong Business Suite xong, app mở tiếp được khung soạn bài.
class BounceActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        @Suppress("DEPRECATION")
        val view = intent.getParcelableExtra<Intent>("view")
        try {
            if (view != null) startActivity(view)
        } catch (e: Exception) {
        }
        finish()
    }
}
