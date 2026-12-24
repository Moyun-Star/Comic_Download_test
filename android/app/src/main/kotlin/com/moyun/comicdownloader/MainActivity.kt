package com.moyun.comicdownloader

import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.content.pm.ActivityInfo
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.Settings
import android.graphics.pdf.PdfDocument
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "com.moyun.comicdownloader/native"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newFixedThreadPool(4)
    private var downloadDirectoryResult: MethodChannel.Result? = null
    private var allFilesAccessResult: MethodChannel.Result? = null
    private var nativeChannel: MethodChannel? = null

    companion object {
        private const val REQUEST_PICK_DOWNLOAD_DIRECTORY = 4102
        private const val REQUEST_FILE_MANAGEMENT_PERMISSION = 4103
        private const val REQUEST_ALL_FILES_ACCESS = 4104
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        nativeChannel = channel
        channel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDefaultDownloadDir" -> {
                        val base = getExternalFilesDir(null) ?: filesDir
                        val dir = File(base, "Comic_Download")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    "pickDownloadDirectory" -> openDownloadDirectoryPicker(result)
                    "hasAllFilesAccess" -> result.success(hasFileManagementPermission())
                    "requestAllFilesAccess" -> requestAllFilesAccess(result)
                    "getImageCacheDir" -> {
                        val dir = File(cacheDir, "image_cache")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    "readLegacyData" -> result.success(readLegacyData())
                    "decodeAndSaveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val outputPath = call.argument<String>("outputPath")
                        val num = call.argument<Int>("num") ?: 0
                        if (bytes == null || outputPath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "图片字节或保存路径为空", null)
                        } else {
                            executor.execute {
                                try {
                                    decodeAndSaveImage(bytes, outputPath, num)
                                    mainHandler.post { result.success(outputPath) }
                                } catch (e: Throwable) {
                                    mainHandler.post {
                                        result.error("IMAGE_DECODE", e.message ?: "图片处理失败", null)
                                    }
                                }
                            }
                        }
                    }
                    "getCacheSize" -> executeAsync(result) {
                        directorySize(cacheDir) + directorySize(File(filesDir, "covers"))
                    }
                    "maintainCache" -> {
                        // Dart 侧 int 在 32 位范围内会被编码成 Integer，必须按 Number 读取。
                        val maxAgeMs = call.argument<Number>("maxAgeMs")?.toLong()
                            ?: (7L * 24 * 60 * 60 * 1000)
                        val imageMaxBytes = call.argument<Number>("imageMaxBytes")?.toLong()
                            ?: (150L * 1024 * 1024)
                        val coversMaxBytes = call.argument<Number>("coversMaxBytes")?.toLong()
                            ?: (50L * 1024 * 1024)
                        executeAsync(result) {
                            trimDirectory(cacheDir, maxAgeMs, imageMaxBytes) +
                                trimDirectory(File(filesDir, "covers"), maxAgeMs, coversMaxBytes)
                        }
                    }
                    "clearCache" -> executeAsync(result) {
                        clearContents(cacheDir)
                        clearContents(File(filesDir, "covers"))
                        true
                    }
                    "exportPdf" -> {
                        val imagePaths = call.argument<List<String>>("imagePaths") ?: emptyList()
                        val outputPath = call.argument<String>("outputPath") ?: ""
                        if (imagePaths.isEmpty() || outputPath.isBlank()) {
                            result.error("INVALID_ARGS", "图片列表或输出路径为空", null)
                        } else {
                            executor.execute {
                                try {
                                    exportPdf(imagePaths, outputPath) { done, total ->
                                        mainHandler.post {
                                            nativeChannel?.invokeMethod(
                                                "pdfExportProgress",
                                                mapOf("done" to done, "total" to total)
                                            )
                                        }
                                    }
                                    mainHandler.post { result.success(outputPath) }
                                } catch (e: Throwable) {
                                    mainHandler.post {
                                        result.error("PDF_EXPORT", e.message ?: "PDF 导出失败", null)
                                    }
                                }
                            }
                        }
                    }
                    "startDownloadService" -> {
                        requestNotificationPermission()
                        DownloadService.start(this, call.argument<String>("comicId") ?: "")
                        result.success(true)
                    }
                    "updateDownloadService" -> {
                        DownloadService.update(
                            this,
                            call.argument<String>("title") ?: "漫画下载中",
                            call.argument<String>("text") ?: "正在下载...",
                            call.argument<Int>("progress") ?: -1,
                            call.argument<Int>("max") ?: 0,
                            call.argument<Boolean>("indeterminate") ?: true
                        )
                        result.success(true)
                    }
                    "finishDownloadService" -> {
                        DownloadService.finish(this, call.argument<String>("text") ?: "下载已结束")
                        result.success(true)
                    }
                    "stopDownloadService" -> {
                        DownloadService.stop(this)
                        result.success(true)
                    }
                    "setForcePortrait" -> {
                        requestedOrientation = if (call.argument<Boolean>("enabled") == true) {
                            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                        } else {
                            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 打开系统目录选择器，结果仅回填路径，仍由 Flutter 设置页的“保存”按钮生效。 */
    private fun openDownloadDirectoryPicker(result: MethodChannel.Result) {
        if (downloadDirectoryResult != null) {
            result.error("PICKER_ACTIVE", "目录选择器已打开", null)
            return
        }
        downloadDirectoryResult = result
        if (hasFileManagementPermission()) {
            launchDownloadDirectoryPicker()
        } else {
            showFileManagementPermissionDialog()
        }
    }

    private fun launchDownloadDirectoryPicker() {
        val pending = downloadDirectoryResult ?: return
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addCategory(Intent.CATEGORY_DEFAULT)
        try {
            startActivityForResult(intent, REQUEST_PICK_DOWNLOAD_DIRECTORY)
        } catch (e: Exception) {
            downloadDirectoryResult = null
            pending.error("PICKER_UNAVAILABLE", "无法打开系统文件夹选择器", e.message)
        }
    }

    private fun hasFileManagementPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }
    }

    private fun showFileManagementPermissionDialog() {
        AlertDialog.Builder(this)
            .setTitle("需要文件访问权限")
            .setMessage("选择公共下载目录需要“所有文件访问”权限。授权后会自动继续打开系统文件夹选择器；默认下载目录无需此权限。")
            .setPositiveButton("去授权") { _, _ -> requestFileManagementPermission() }
            .setNegativeButton("取消") { _, _ -> cancelDownloadDirectoryPicker() }
            .setOnCancelListener { cancelDownloadDirectoryPicker() }
            .show()
    }

    private fun requestFileManagementPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                startActivityForResult(
                    Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:$packageName")
                    ),
                    REQUEST_FILE_MANAGEMENT_PERMISSION
                )
            } catch (_: Exception) {
                try {
                    startActivityForResult(
                        Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                        REQUEST_FILE_MANAGEMENT_PERMISSION
                    )
                } catch (e: Exception) {
                    val pending = downloadDirectoryResult
                    downloadDirectoryResult = null
                    pending?.error("PERMISSION_SETTINGS_UNAVAILABLE", "无法打开文件权限设置", e.message)
                }
            }
        } else {
            requestPermissions(
                arrayOf(
                    android.Manifest.permission.READ_EXTERNAL_STORAGE,
                    android.Manifest.permission.WRITE_EXTERNAL_STORAGE
                ),
                REQUEST_FILE_MANAGEMENT_PERMISSION
            )
        }
    }

    private fun cancelDownloadDirectoryPicker() {
        val pending = downloadDirectoryResult ?: return
        downloadDirectoryResult = null
        pending.success(null)
    }

    /**
     * 申请「所有文件访问」权限：旧版下载目录（公共 Download/Comic_Download）
     * 在 Android 11+ 必须拿到该权限才能读取与迁移。返回是否已获得授权。
     */
    private fun requestAllFilesAccess(result: MethodChannel.Result) {
        if (hasFileManagementPermission()) {
            result.success(true)
            return
        }
        if (allFilesAccessResult != null) {
            result.error("PERMISSION_REQUEST_ACTIVE", "权限申请已在进行中", null)
            return
        }
        allFilesAccessResult = result
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                startActivityForResult(
                    Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:$packageName")
                    ),
                    REQUEST_ALL_FILES_ACCESS
                )
            } catch (_: Exception) {
                try {
                    startActivityForResult(
                        Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                        REQUEST_ALL_FILES_ACCESS
                    )
                } catch (e: Exception) {
                    allFilesAccessResult = null
                    result.error(
                        "PERMISSION_SETTINGS_UNAVAILABLE",
                        "无法打开文件权限设置",
                        e.message
                    )
                }
            }
        } else {
            requestPermissions(
                arrayOf(
                    android.Manifest.permission.READ_EXTERNAL_STORAGE,
                    android.Manifest.permission.WRITE_EXTERNAL_STORAGE
                ),
                REQUEST_ALL_FILES_ACCESS
            )
        }
    }

    private fun finishAllFilesAccessRequest() {
        val pending = allFilesAccessResult ?: return
        allFilesAccessResult = null
        pending.success(hasFileManagementPermission())
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_ALL_FILES_ACCESS) {
            finishAllFilesAccessRequest()
            return
        }
        if (requestCode == REQUEST_FILE_MANAGEMENT_PERMISSION) {
            if (hasFileManagementPermission()) {
                launchDownloadDirectoryPicker()
            } else {
                val pending = downloadDirectoryResult
                downloadDirectoryResult = null
                pending?.error("FILE_PERMISSION_DENIED", "未授予文件访问权限，仍可使用默认下载目录", null)
            }
            return
        }
        if (requestCode != REQUEST_PICK_DOWNLOAD_DIRECTORY) return
        val pending = downloadDirectoryResult ?: return
        downloadDirectoryResult = null
        if (resultCode != RESULT_OK) {
            pending.success(null)
            return
        }
        val uri = data?.data
        if (uri == null) {
            pending.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
        } catch (_: Exception) {
            // 实际下载使用解析后的文件路径；部分系统不提供持久化授权。
        }
        val path = resolveTreeUriToPath(uri)
        if (path == null) {
            pending.error("UNSUPPORTED_DIRECTORY", "无法识别所选文件夹，请选择存储设备中的实际目录", null)
        } else {
            verifyDirectoryWritable(pending, path)
        }
    }

    private fun verifyDirectoryWritable(pending: MethodChannel.Result, path: String) {
        executor.execute {
            val probe = File(path, ".comic_write_test_${System.nanoTime()}")
            try {
                val directory = File(path)
                if (!directory.exists() && !directory.mkdirs()) {
                    throw IllegalStateException("无法创建目录")
                }
                if (!directory.isDirectory) throw IllegalStateException("所选路径不是文件夹")
                FileOutputStream(probe).use { it.write(1) }
                mainHandler.post { pending.success(path) }
            } catch (e: Exception) {
                mainHandler.post {
                    pending.error(
                        "DIRECTORY_NOT_WRITABLE",
                        "所选目录不可写，请授予文件访问权限或改用默认目录",
                        e.message
                    )
                }
            } finally {
                if (probe.exists()) probe.delete()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_ALL_FILES_ACCESS) {
            finishAllFilesAccessRequest()
            return
        }
        if (requestCode != REQUEST_FILE_MANAGEMENT_PERMISSION) return
        if (hasFileManagementPermission()) {
            launchDownloadDirectoryPicker()
        } else {
            val pending = downloadDirectoryResult
            downloadDirectoryResult = null
            pending?.error("FILE_PERMISSION_DENIED", "未授予文件访问权限，仍可使用默认下载目录", null)
        }
    }

    private fun resolveTreeUriToPath(uri: Uri): String? {
        return try {
            val documentId = DocumentsContract.getTreeDocumentId(uri)
            val separator = documentId.indexOf(':')
            if (separator <= 0) return null
            val volume = documentId.substring(0, separator)
            val relative = documentId.substring(separator + 1).trim('/')
            if (relative.isEmpty()) return null
            val base = if (volume.equals("primary", ignoreCase = true)) {
                Environment.getExternalStorageDirectory()
            } else {
                File("/storage/$volume")
            }
            if (!base.exists()) null else File(base, relative).absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun executeAsync(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("NATIVE_TASK", e.message, null) }
            }
        }
    }

    private fun readLegacyData(): Map<String, Any?> {
        val config = getSharedPreferences("comic_downloader_config", MODE_PRIVATE)
        val history = getSharedPreferences("comic_reading_history", MODE_PRIVATE)
        val theme = getSharedPreferences("theme_prefs", MODE_PRIVATE)
        return mapOf(
            "config" to mapOf(
                "username" to config.getString("username", ""),
                "password" to config.getString("password", ""),
                "downloadDir" to config.getString("download_dir", ""),
                "retryTimes" to config.getInt("retry_times", 5),
                "showHistoryButton" to config.getBoolean("show_history_button", true),
                "readingMode" to config.getInt("reading_mode", 0),
                "rightToLeft" to config.getBoolean("right_to_left", false),
                "buttonChapterSwitch" to config.getBoolean("button_chapter_switch", false),
                "showScrollBar" to config.getBoolean("show_scroll_bar", true),
                "imageQuality" to config.getInt("image_quality", 2),
                "forcePortrait" to config.getBoolean("force_portrait", false),
                "autoUpdateCheck" to config.getBoolean("auto_update_check", true),
                "maxConcurrent" to config.getInt("max_concurrent", 32)
            ),
            "historyJson" to history.getString("history_list", ""),
            "themeMode" to theme.getString("display_mode", "SYSTEM"),
            "themePreset" to theme.getString("theme_preset", "DEFAULT"),
            "customBarLight" to theme.getString("custom_bar_light", ""),
            "customBgLight" to theme.getString("custom_bg_light", ""),
            "customBarDark" to theme.getString("custom_bar_dark", ""),
            "customBgDark" to theme.getString("custom_bg_dark", "")
        )
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1001)
        }
    }

    private fun decodeAndSaveImage(bytes: ByteArray, outputPath: String, num: Int) {
        val source = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            ?: throw IllegalArgumentException("图片解码失败")
        val output = if (num > 0) descramble(source, num) else source
        val file = File(outputPath)
        file.parentFile?.mkdirs()
        FileOutputStream(file).use { stream ->
            val ok = if (file.extension.equals("jpg", true) || file.extension.equals("jpeg", true)) {
                output.compress(Bitmap.CompressFormat.JPEG, 95, stream)
            } else if (Build.VERSION.SDK_INT >= 30) {
                output.compress(Bitmap.CompressFormat.WEBP_LOSSY, 90, stream)
            } else {
                @Suppress("DEPRECATION")
                output.compress(Bitmap.CompressFormat.WEBP, 90, stream)
            }
            stream.flush()
            if (!ok) throw IllegalStateException("图片编码失败")
        }
        if (output !== source) output.recycle()
        source.recycle()
    }

    /**
     * 把图片按给定顺序合成单个 PDF：每页大小等于图片像素尺寸（超大图等比缩到 2000px 内），
     * 每处理一页通过 [onProgress] 回到 Dart 侧显示进度。
     */
    private fun exportPdf(
        imagePaths: List<String>,
        outputPath: String,
        onProgress: (Int, Int) -> Unit
    ) {
        val document = PdfDocument()
        try {
            imagePaths.forEachIndexed { index, path ->
                val bitmap = try {
                    BitmapFactory.decodeFile(path)
                } catch (_: Throwable) {
                    null
                }
                if (bitmap != null) {
                    var drawBitmap = bitmap
                    val maxDim = 2000f
                    val longest = maxOf(bitmap.width, bitmap.height).toFloat()
                    if (longest > maxDim) {
                        val scale = maxDim / longest
                        val width = (bitmap.width * scale).toInt().coerceAtLeast(1)
                        val height = (bitmap.height * scale).toInt().coerceAtLeast(1)
                        drawBitmap = Bitmap.createScaledBitmap(bitmap, width, height, true)
                    }
                    val pageInfo = PdfDocument.PageInfo
                        .Builder(drawBitmap.width, drawBitmap.height, index + 1)
                        .create()
                    val page = document.startPage(pageInfo)
                    page.canvas.drawBitmap(drawBitmap, 0f, 0f, null)
                    document.finishPage(page)
                    if (drawBitmap !== bitmap) drawBitmap.recycle()
                    bitmap.recycle()
                }
                onProgress(index + 1, imagePaths.size)
            }
            val output = File(outputPath)
            output.parentFile?.mkdirs()
            FileOutputStream(output).use { stream ->
                document.writeTo(stream)
                stream.flush()
            }
        } finally {
            document.close()
        }
    }

    private fun descramble(source: Bitmap, num: Int): Bitmap {
        val width = source.width
        val height = source.height
        val output = Bitmap.createBitmap(width, height, source.config ?: Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val paint = Paint().apply { isFilterBitmap = false }
        val over = height % num
        for (i in 0 until num) {
            var move = height / num
            val ySrc = height - move * (i + 1) - over
            var yDst = move * i
            if (i == 0) move += over else yDst += over
            canvas.drawBitmap(
                source,
                Rect(0, ySrc, width, ySrc + move),
                Rect(0, yDst, width, yDst + move),
                paint
            )
        }
        return output
    }

    private fun directorySize(dir: File): Long {
        if (!dir.exists()) return 0
        var size = 0L
        dir.listFiles()?.forEach { file ->
            size += if (file.isDirectory) directorySize(file) else file.length()
        }
        return size
    }

    private fun clearContents(dir: File) {
        if (!dir.exists()) return
        dir.listFiles()?.forEach { it.deleteRecursively() }
    }

    /**
     * 自动清理缓存：先删除超过 [maxAgeMs] 的旧文件，若剩余体积仍超过 [maxBytes]
     * 则按最后修改时间从旧到新继续删除，直到降到上限的 60%。返回释放的字节数。
     */
    private fun trimDirectory(dir: File, maxAgeMs: Long, maxBytes: Long): Long {
        if (!dir.exists()) return 0L
        val now = System.currentTimeMillis()
        val files = mutableListOf<File>()
        collectFiles(dir, files)
        var freed = 0L
        val survivors = mutableListOf<File>()
        for (file in files) {
            if (now - file.lastModified() > maxAgeMs) {
                val length = file.length()
                if (file.delete()) freed += length
            } else {
                survivors.add(file)
            }
        }
        var total = survivors.sumOf { it.length() }
        if (total > maxBytes) {
            val target = maxBytes * 3 / 5
            survivors.sortBy { it.lastModified() }
            for (file in survivors) {
                if (total <= target) break
                val length = file.length()
                if (file.delete()) {
                    total -= length
                    freed += length
                }
            }
        }
        deleteEmptySubdirs(dir)
        return freed
    }

    private fun collectFiles(dir: File, out: MutableList<File>) {
        dir.listFiles()?.forEach { file ->
            if (file.isDirectory) collectFiles(file, out) else out.add(file)
        }
    }

    private fun deleteEmptySubdirs(dir: File) {
        dir.listFiles()?.forEach { file ->
            if (file.isDirectory) {
                deleteEmptySubdirs(file)
                if (file.listFiles()?.isEmpty() == true) file.delete()
            }
        }
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
