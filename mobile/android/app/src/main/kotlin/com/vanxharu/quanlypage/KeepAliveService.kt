package com.vanxharu.quanlypage

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/// Giữ app chạy khi người dùng thoát ra ngoài lúc ChatGPT đang tạo bài / ảnh: dịch vụ chạy nền kèm thông báo "Đang tạo bài…".
/// Android không tắt app đang có dịch vụ này; Dart bật khi bắt đầu, tắt khi xong (kèm thông báo "Đã xong" nếu app đang ở nền).
class KeepAliveService : Service() {
    companion object {
        const val CHANNEL = "gpt_work"
        const val ID = 7301
        const val DONE_ID = 7302

        fun channel(ctx: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Tạo bài bằng ChatGPT", NotificationManager.IMPORTANCE_LOW)
                )
            }
        }

        fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
            ctx, 0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        channel(this)
        val n = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Đang tạo bài bằng ChatGPT")
            .setContentText(intent?.getStringExtra("text") ?: "Đang tạo bài…")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp(this))
            .build()
        try {
            ServiceCompat.startForeground(
                this, ID, n,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
            )
        } catch (e: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }
}
