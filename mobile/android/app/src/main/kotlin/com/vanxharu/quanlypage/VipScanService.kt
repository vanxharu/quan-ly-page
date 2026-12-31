package com.vanxharu.quanlypage

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/// Tự quét like từng bài VIP lúc 22:00: chạy vipNightMain (lib/vipposts.dart) ở luồng Flutter riêng, app đã tắt vẫn chạy.
/// Dùng JobScheduler của Android: chờ có mạng, giữ lịch qua lần khởi động lại, không cần thông báo thường trực.
class VipScanService : JobService() {
    private var engine: FlutterEngine? = null

    override fun onStartJob(params: JobParameters): Boolean {
        running = true
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        engine = FlutterEngine(applicationContext).also {
            MethodChannel(it.dartExecutor.binaryMessenger, "quanlypage/vip").setMethodCallHandler { call, result ->
                result.success(true)
                val delay = (call.arguments as Number).toLong()
                running = false
                jobFinished(params, false)
                // Hẹn sau khi hệ thống ghi nhận lượt này xong: hẹn cùng mã lúc còn chạy là lượt này bị tính dừng giữa chừng.
                if (delay >= 0) Handler(Looper.getMainLooper()).post { schedule(applicationContext, delay) }
            }
            it.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:quanlypage/vipposts.dart", "vipNightMain")
            )
        }
        return true
    }

    // Hết 10 phút Android cho phép, hoặc mất mạng: true = Android tự chạy lại, phần đã quét được giữ.
    override fun onStopJob(params: JobParameters): Boolean = true

    override fun onDestroy() {
        running = false
        engine?.destroy()
        engine = null
        super.onDestroy()
    }

    companion object {
        var running = false

        fun schedule(c: Context, delay: Long) {
            c.getSystemService(JobScheduler::class.java).schedule(
                JobInfo.Builder(7304, ComponentName(c, VipScanService::class.java))
                    .setMinimumLatency(delay)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)
                    .build()
            )
        }
    }
}
