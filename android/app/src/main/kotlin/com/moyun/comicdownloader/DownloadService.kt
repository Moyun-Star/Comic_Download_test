package com.moyun.comicdownloader

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager

/**
 * 下载期间的前台保活服务。
 *
 * 为什么需要：HyperOS 3 / Android 16 的 Powerkeeper 会 kill"长时间置于后台"的应用进程，
 * 且锁屏后 CPU 可能休眠导致下载中断（表现为协程被取消 -> "ScopeCoroutine is cancelling"）。
 * 把下载提升为前台进程 + 持有 PARTIAL_WAKE_LOCK，系统便不会按后台 App 处理它，
 * 锁屏/切后台时下载也能继续。
 *
 * 注意：本服务只负责"保活 + 通知"，实际下载逻辑仍在 MainActivity 的 DownloadTask 中运行；
 * 下载协程挂在进程的 mainScope 上，只要进程存活就会继续执行。
 */
class DownloadService : Service() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var notifManager: NotificationManager? = null
    private var currentTitle: String = "漫画下载中"
    private var currentText: String = "正在准备下载..."
    private var currentProgress: Int = -1
    private var currentMax: Int = 0
    private var currentIndeterminate: Boolean = true

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notifManager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        createChannel()
        // 结束态下被重新拉起时不持有 WakeLock：合法的 FINISH 仍会正常展示结束通知，
        // 滞后的 UPDATE 会在 onStartCommand 中被丢弃并立即 stopSelf，从而杜绝泄漏。
        if (!finishing) {
            acquireWakeLock()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 结束态之后到达的滞后 update 一律忽略并收尾，防止服务被重新拉起后常驻泄漏
        if (finishing && intent?.action == ACTION_UPDATE) {
            stopSelf()
            return START_NOT_STICKY
        }
        when (intent?.action) {
            ACTION_UPDATE -> {
                currentTitle = intent.getStringExtra(EXTRA_TITLE) ?: currentTitle
                currentText = intent.getStringExtra(EXTRA_TEXT) ?: currentText
                currentProgress = intent.getIntExtra(EXTRA_PROGRESS, -1)
                currentMax = intent.getIntExtra(EXTRA_MAX, 0)
                currentIndeterminate = intent.getBooleanExtra(EXTRA_INDETERMINATE, true)
                notifyCurrent()
                return START_STICKY
            }
            ACTION_FINISH -> {
                val text = intent.getStringExtra(EXTRA_TEXT) ?: "下载已结束"
                showFinish(text)
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                stopSafely()
                return START_NOT_STICKY
            }
            else -> {
                // 默认 action = 启动下载（可能是在 finish 的 2 秒延迟停止窗口内再次开始）
                mainHandler.removeCallbacksAndMessages(null) // 取消挂起的 finish 延迟停止，避免新下载被误停
                currentTitle = intent?.getStringExtra(EXTRA_TITLE) ?: "漫画下载中"
                currentText = intent?.getStringExtra(EXTRA_TEXT) ?: "正在准备下载..."
                startForeground(NOTIF_ID, buildNotification(currentTitle, currentText, -1, 0, true))
                return START_STICKY
            }
        }
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    // ---------- 通知 ----------

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID, "下载服务", NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "下载漫画时的常驻通知，用于保持后台下载不被系统中断"
                setShowBadge(false)
                enableVibration(false)
                enableLights(false)
            }
            notifManager?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(
        title: String,
        text: String,
        progress: Int,
        max: Int,
        indeterminate: Boolean
    ): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        else
            PendingIntent.FLAG_UPDATE_CURRENT
        val pendingIntent = PendingIntent.getActivity(this, 0, openIntent, pendingFlags)

        val smallIcon = if (indeterminate) android.R.drawable.stat_sys_download
        else android.R.drawable.stat_sys_download_done

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            Notification.Builder(this, CHANNEL_ID)
        else
            @Suppress("DEPRECATION") Notification.Builder(this)

        builder.setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(smallIcon)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(Notification.PRIORITY_LOW)
        if (progress >= 0 && max > 0) {
            builder.setProgress(max, progress.coerceIn(0, max), false)
        } else if (indeterminate) {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    private fun notifyCurrent() {
        notifManager?.notify(
            NOTIF_ID,
            buildNotification(currentTitle, currentText, currentProgress, currentMax, currentIndeterminate)
        )
    }

    private fun showFinish(text: String) {
        // 结束时展示一条非常驻通知，2 秒后移除并停服务
        val finishNotification = buildNotification("漫画下载", text, -1, 0, false)
            .let {
                // 结束态不再 ongoing
                val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                    Notification.Builder(this, CHANNEL_ID)
                else
                    @Suppress("DEPRECATION") Notification.Builder(this)
                builder.setContentTitle("漫画下载")
                    .setContentText(text)
                    .setSmallIcon(android.R.drawable.stat_sys_download_done)
                    .setContentIntent(
                        PendingIntent.getActivity(
                            this, 0,
                            Intent(this, MainActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                            },
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                            else PendingIntent.FLAG_UPDATE_CURRENT
                        )
                    )
                    .setAutoCancel(true)
                    .setOnlyAlertOnce(true)
                    .setPriority(Notification.PRIORITY_LOW)
                builder.build()
            }
        try {
            stopForeground(STOP_FOREGROUND_DETACH)
        } catch (_: Throwable) { }
        notifManager?.notify(NOTIF_ID, finishNotification)
        mainHandler.removeCallbacksAndMessages(null)
        mainHandler.postDelayed({
            try { notifManager?.cancel(NOTIF_ID) } catch (_: Throwable) { }
            stopSafely()
        }, 2000)
    }

    // ---------- WakeLock ----------

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "ComicDownloader::Download"
            ).apply {
                setReferenceCounted(false)
                acquire(10 * 60 * 60 * 1000L) // 10h 上限兜底，正常会主动释放
            }
        } catch (_: Throwable) { }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Throwable) { }
        wakeLock = null
    }

    private fun stopSafely() {
        mainHandler.removeCallbacksAndMessages(null)
        try { stopForeground(STOP_FOREGROUND_REMOVE) } catch (_: Throwable) { }
        try { notifManager?.cancel(NOTIF_ID) } catch (_: Throwable) { }
        releaseWakeLock()
        stopSelf()
    }

    companion object {
        private const val CHANNEL_ID = "comic_download_channel"
        private const val NOTIF_ID = 1001

        /** 结束闸门：finish() 后置 true，之后所有滞后的 update() 一律忽略，防止服务被重新拉起泄漏 WakeLock。 */
        @Volatile
        private var finishing = false

        private const val ACTION_UPDATE = "com.moyun.comicdownloader.action.UPDATE"
        private const val ACTION_FINISH = "com.moyun.comicdownloader.action.FINISH"
        private const val ACTION_STOP = "com.moyun.comicdownloader.action.STOP"

        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TEXT = "text"
        private const val EXTRA_PROGRESS = "progress"
        private const val EXTRA_MAX = "max"
        private const val EXTRA_INDETERMINATE = "indeterminate"

        /** 启动前台下载服务（保活 + 常驻通知）。需在前台 Activity 中调用。 */
        fun start(context: Context, comicId: String) {
            finishing = false // 新一轮下载，重置结束闸门
            val intent = Intent(context, DownloadService::class.java).apply {
                putExtra(EXTRA_TITLE, "正在下载 $comicId")
                putExtra(EXTRA_TEXT, "正在准备下载...")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /** 更新下载通知的阶段文案与进度。max<=0 或 progress<0 时显示不确定进度条。 */
        fun update(
            context: Context,
            title: String,
            text: String,
            progress: Int = -1,
            max: Int = 0,
            indeterminate: Boolean = true
        ) {
            if (finishing) return // 已结束，忽略滞后的进度更新，避免重建服务
            val intent = Intent(context, DownloadService::class.java).apply {
                action = ACTION_UPDATE
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
                putExtra(EXTRA_PROGRESS, progress)
                putExtra(EXTRA_MAX, max)
                putExtra(EXTRA_INDETERMINATE, indeterminate)
            }
            context.startService(intent)
        }

        /** 下载结束：展示一条完成/失败/取消提示后自动停服务。 */
        fun finish(context: Context, text: String) {
            finishing = true // 置结束闸门，之后的 update() 不再拉起服务
            val intent = Intent(context, DownloadService::class.java).apply {
                action = ACTION_FINISH
                putExtra(EXTRA_TEXT, text)
            }
            context.startService(intent)
        }

        /** 立即停止服务（移除通知 + 释放 WakeLock）。 */
        fun stop(context: Context) {
            val intent = Intent(context, DownloadService::class.java).apply {
                action = ACTION_STOP
            }
            context.startService(intent)
        }
    }
}
