package ink.pengfei.lvguo_mobile

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodecList
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Base64
import android.util.Rational
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.max

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "lvguo_mobile/native"
        private const val UPDATE_EVENT_CHANNEL = "lvguo_mobile/update_events"
        private const val HONGGUO_PKG = "com.phoenix.read"
        private const val REQ_PICK_IMAGE = 10901
        private const val PENDING_PREFS = "lvguo_update_pending"
        private const val PENDING_PATH_KEY = "pending_apk_path"
        private const val PENDING_SHA_KEY = "pending_apk_sha"
        private const val PENDING_AT_KEY = "pending_apk_at"
        private const val PENDING_TTL_MS = 600000L // 10 分钟
    }

    private var methodChannel: MethodChannel? = null
    private var updateEventChannel: MethodChannel? = null
    private var pendingImageResult: MethodChannel.Result? = null
    private var mediaSession: MediaSession? = null
    private var currentToast: Toast? = null

    /** 当前 Activity 是否处于前台：Android 10+ 后台 startActivity 会被 BAL 静默拦截 */
    private var isActivityResumed: Boolean = false
    private var pendingInstallPath: String? = null
    private var pendingInstallSha: String? = null
    /** 是否因为应用在后台而把安装推迟了（回前台必须自动续装） */
    private var pendingInstallDeferred: Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        updateEventChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_EVENT_CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listHevcDecoders" -> {
                    result.success(listHevcDecoders())
                }
                "isHongguoInstalled" -> {
                    result.success(isPackageInstalled(HONGGUO_PKG))
                }
                "openHongguoAuth" -> {
                    val url = call.argument<String>("url") ?: ""
                    result.success(openHongguoAuth(url))
                }
                "openSmsComposer" -> {
                    val number = call.argument<String>("number") ?: ""
                    val body = call.argument<String>("body") ?: ""
                    result.success(openSmsComposer(number, body))
                }
                "pickImage" -> {
                    pendingImageResult?.success(mapOf("ok" to false, "cancelled" to true))
                    pendingImageResult = result
                    try {
                        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                            type = "image/*"
                            addCategory(Intent.CATEGORY_OPENABLE)
                        }
                        startActivityForResult(Intent.createChooser(intent, "选择图片"), REQ_PICK_IMAGE)
                    } catch (e: Exception) {
                        pendingImageResult = null
                        result.success(mapOf("ok" to false, "error" to (e.message ?: "无法打开相册")))
                    }
                }
                "enterPip" -> {
                    val w = (call.argument<Number>("width")?.toInt() ?: 16).coerceAtLeast(1)
                    val h = (call.argument<Number>("height")?.toInt() ?: 9).coerceAtLeast(1)
                    result.success(enterPipMode(w, h))
                }
                "updateMediaSession" -> {
                    val title = call.argument<String>("title") ?: "绿果短剧"
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    val durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L
                    updateMediaSession(title, subtitle, isPlaying, positionMs, durationMs)
                    result.success(true)
                }
                "clearMediaSession" -> {
                    clearMediaSession()
                    result.success(true)
                }
                "saveImage" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val name = call.argument<String>("name") ?: "lvguo_${System.currentTimeMillis()}.png"
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(mapOf("ok" to false, "error" to "图片数据为空"))
                    } else {
                        result.success(saveImageToGallery(bytes, name))
                    }
                }
                "getAppVersion" -> {
                    result.success(getAppVersionInfo())
                }
                "installApk" -> {
                    val path = call.argument<String>("path") ?: ""
                    val sha256 = call.argument<String>("sha256")
                    installApkFileAsync(path, sha256) { res -> result.success(res) }
                }
                "savePendingApk" -> {
                    val path = call.argument<String>("path") ?: ""
                    val sha256 = call.argument<String>("sha256")
                    result.success(savePendingApk(path, sha256))
                }
                "peekPendingApk" -> {
                    result.success(mapOf("path" to (peekPendingApk() ?: "")))
                }
                "clearPendingApk" -> {
                    clearPendingApk()
                    result.success(true)
                }
                "resumePendingInstall" -> {
                    result.success(resumePendingInstall())
                }
                // 系统原生 Toast：跟随当前 ROM 样式，独立于应用布局，弹窗/全屏时也不会被挡住
                "showToast" -> {
                    val message = call.argument<String>("message") ?: ""
                    val isLong = call.argument<Boolean>("isLong") ?: false
                    if (message.isNotEmpty()) {
                        runOnUiThread {
                            currentToast?.cancel()
                            currentToast = Toast.makeText(
                                applicationContext,
                                message,
                                if (isLong) Toast.LENGTH_LONG else Toast.LENGTH_SHORT
                            )
                            currentToast?.show()
                        }
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun getAppVersionInfo(): Map<String, Any> {
        return try {
            val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, 0)
            }
            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pi.longVersionCode.toInt()
            } else {
                @Suppress("DEPRECATION")
                pi.versionCode
            }
            mapOf("versionName" to (pi.versionName ?: "1.0.0"), "versionCode" to code)
        } catch (_: Exception) {
            mapOf("versionName" to "1.0.0", "versionCode" to 1)
        }
    }

    // ---------------- 安装器调起（后台延迟 / 未知来源授权 / SHA-256 校验） ----------------

    private fun verifyFileSha256(file: File, expectedHex: String): Boolean {
        return try {
            val md = java.security.MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    md.update(buf, 0, n)
                }
            }
            val actual = md.digest().joinToString("") { "%02x".format(it) }
            actual.equals(expectedHex.trim(), ignoreCase = true)
        } catch (_: Exception) {
            false
        }
    }

    /** 校验放后台线程：13MB 在主线程算 SHA-256 会掉帧甚至 ANR；结果回主线程交给 onDone */
    private fun installApkFileAsync(
        path: String,
        expectedSha256: String? = null,
        onDone: (Map<String, Any>) -> Unit
    ) {
        val file = File(path)
        if (!file.isFile || file.length() <= 0L) {
            onDone(mapOf("ok" to false, "error" to "安装包文件不存在"))
            return
        }
        if (expectedSha256.isNullOrBlank()) {
            onDone(launchApkInstaller(file, null))
            return
        }
        Thread {
            val valid = verifyFileSha256(file, expectedSha256)
            runOnUiThread {
                if (!valid) {
                    file.delete()
                    onDone(mapOf("ok" to false, "error" to "安装包校验失败，请重新下载"))
                } else {
                    onDone(launchApkInstaller(file, expectedSha256))
                }
            }
        }.start()
    }

    private fun launchApkInstaller(file: File, expectedSha256: String?): Map<String, Any> {
        if (!isActivityResumed) {
            // Android 10-15（targetSdk 35）后台 startActivity 会被 BAL 静默拦截，
            // 这里不硬闯：先落盘，回到前台由 onResume() 自动续装
            savePendingApk(file.absolutePath, expectedSha256)
            pendingInstallDeferred = true
            return mapOf("ok" to true, "deferred" to true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            // 必须用 commit() 落盘：Android 8-15 切换「允许未知来源」会杀掉并重启进程
            savePendingApk(file.absolutePath, expectedSha256)
            val permIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            val launched = try {
                // 不加 NEW_TASK：保证授权后返回直接回到本应用，而不是落回桌面
                startActivity(permIntent)
                true
            } catch (_: Exception) {
                try {
                    startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES))
                    true
                } catch (_: Exception) {
                    false
                }
            }
            if (launched) return mapOf("ok" to false, "needPermission" to true)
            clearPendingApk()
        }
        clearPendingApk()
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                try {
                    setClipData(android.content.ClipData.newRawUri("apk", uri))
                } catch (_: Exception) {}
            }
            startActivity(intent)
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "无法调起安装器"))
        }
    }

    override fun onPause() {
        isActivityResumed = false
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        // 只有内存/prefs 里确实有待装包时才继续，正常冷启动这里是空跑
        val wasDeferred = pendingInstallDeferred
        val pending = takePendingApk() ?: return
        val (pendingPath, pendingSha) = pending
        if (!wasDeferred &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            // 从「未知来源」设置页返回但没授权：pending 已被清空，不再回跳设置页，防死循环
            notifyInstallResult(
                mapOf(
                    "ok" to false,
                    "needPermission" to true,
                    "error" to "未允许安装未知来源应用，请开启后重试"
                )
            )
            return
        }
        val file = File(pendingPath)
        if (!file.isFile || file.length() <= 0L) return
        installApkFileAsync(pendingPath, pendingSha) { res ->
            notifyInstallResult(res)
            if (res["ok"] != true && res["needPermission"] != true) {
                val err = (res["error"] as? String)?.ifBlank { null } ?: "无法调起安装器"
                Toast.makeText(applicationContext, err, Toast.LENGTH_LONG).show()
            }
        }
    }

    /** 安装结果回传 Dart：弹窗可能已关闭，失败时仍有原生 Toast 兜底 */
    private fun notifyInstallResult(res: Map<String, Any>) {
        try {
            updateEventChannel?.invokeMethod("onInstallResult", res)
        } catch (_: Exception) {}
    }

    // ---------------- 待安装 APK 持久化（未知来源授权 / 后台延迟 共用） ----------------

    private fun savePendingApk(path: String, sha256: String? = null): Boolean {
        pendingInstallPath = path
        pendingInstallSha = sha256
        return try {
            getSharedPreferences(PENDING_PREFS, MODE_PRIVATE).edit()
                .putString(PENDING_PATH_KEY, path)
                .putString(PENDING_SHA_KEY, sha256 ?: "")
                .putLong(PENDING_AT_KEY, System.currentTimeMillis())
                .commit()
        } catch (_: Exception) {
            false
        }
    }

    private fun peekPendingApk(): String? {
        try {
            val sp = getSharedPreferences(PENDING_PREFS, MODE_PRIVATE)
            val path = sp.getString(PENDING_PATH_KEY, null) ?: return null
            val at = sp.getLong(PENDING_AT_KEY, 0L)
            if (System.currentTimeMillis() - at > PENDING_TTL_MS) {
                clearPendingApk()
                return null
            }
            if (!File(path).isFile) {
                clearPendingApk()
                return null
            }
            return path
        } catch (_: Exception) {
            return null
        }
    }

    /** 取出并清空：内存优先（进程没被杀时 prefs 可能滞后） */
    private fun takePendingApk(): Pair<String, String?>? {
        val memPath = pendingInstallPath
        val memSha = pendingInstallSha
        if (!memPath.isNullOrBlank()) {
            clearPendingApk()
            return memPath to memSha
        }
        return try {
            val sp = getSharedPreferences(PENDING_PREFS, MODE_PRIVATE)
            val path = sp.getString(PENDING_PATH_KEY, null)
            val sha = sp.getString(PENDING_SHA_KEY, null)
            val at = sp.getLong(PENDING_AT_KEY, 0L)
            clearPendingApk()
            if (path.isNullOrBlank() || System.currentTimeMillis() - at > PENDING_TTL_MS) {
                null
            } else {
                path to sha?.ifBlank { null }
            }
        } catch (_: Exception) {
            clearPendingApk()
            null
        }
    }

    private fun clearPendingApk(): Boolean {
        pendingInstallPath = null
        pendingInstallSha = null
        pendingInstallDeferred = false
        return try {
            getSharedPreferences(PENDING_PREFS, MODE_PRIVATE).edit()
                .remove(PENDING_PATH_KEY)
                .remove(PENDING_SHA_KEY)
                .remove(PENDING_AT_KEY)
                .commit()
        } catch (_: Exception) {
            false
        }
    }

    /** 供 Dart 主动调用（可选）：返回 true 表示找到待装包并已发起安装 */
    private fun resumePendingInstall(): Boolean {
        val pending = takePendingApk() ?: return false
        val (path, sha) = pending
        pendingInstallDeferred = true // 视为已接管，跳过权限死循环判定
        installApkFileAsync(path, sha) { res ->
            notifyInstallResult(res)
            if (res["ok"] != true && res["needPermission"] != true) {
                val err = (res["error"] as? String)?.ifBlank { null } ?: "无法调起安装器"
                Toast.makeText(applicationContext, err, Toast.LENGTH_LONG).show()
            }
        }
        return true
    }

    private fun enterPipMode(width: Int, height: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            // Android 限制画中画宽高比在 1:2.39 ~ 2.39:1 之间
            val ratio = width.toDouble() / height.toDouble()
            val clamped = ratio.coerceIn(0.45, 2.35)
            val rational = Rational((clamped * 1000).toInt(), 1000)
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(rational)
                .build()
            enterPictureInPictureMode(params)
        } catch (_: Exception) {
            false
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        methodChannel?.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }

    private fun ensureMediaSession(): MediaSession {
        mediaSession?.let { return it }
        val session = MediaSession(this, "LvguoMediaSession")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() {
                runOnUiThread { methodChannel?.invokeMethod("onMediaAction", mapOf("action" to "play")) }
            }
            override fun onPause() {
                runOnUiThread { methodChannel?.invokeMethod("onMediaAction", mapOf("action" to "pause")) }
            }
            override fun onSkipToNext() {
                runOnUiThread { methodChannel?.invokeMethod("onMediaAction", mapOf("action" to "next")) }
            }
            override fun onSkipToPrevious() {
                runOnUiThread { methodChannel?.invokeMethod("onMediaAction", mapOf("action" to "prev")) }
            }
            override fun onSeekTo(pos: Long) {
                runOnUiThread {
                    methodChannel?.invokeMethod("onMediaAction", mapOf("action" to "seek", "positionMs" to pos))
                }
            }
        })
        session.isActive = true
        mediaSession = session
        return session
    }

    private fun updateMediaSession(
        title: String,
        subtitle: String,
        isPlaying: Boolean,
        positionMs: Long,
        durationMs: Long
    ) {
        try {
            val session = ensureMediaSession()
            val meta = MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, subtitle.ifEmpty { "绿果" })
                .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs.coerceAtLeast(0L))
                .build()
            session.setMetadata(meta)

            val actions = PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_SKIP_TO_NEXT or
                PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                PlaybackState.ACTION_SEEK_TO
            val state = PlaybackState.Builder()
                .setActions(actions)
                .setState(
                    if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    positionMs.coerceAtLeast(0L),
                    if (isPlaying) 1.0f else 0.0f
                )
                .build()
            session.setPlaybackState(state)
            if (!session.isActive) session.isActive = true
        } catch (_: Exception) {
        }
    }

    private fun clearMediaSession() {
        try {
            mediaSession?.isActive = false
            mediaSession?.release()
            mediaSession = null
        } catch (_: Exception) {
        }
    }

    private fun saveImageToGallery(bytes: ByteArray, name: String): Map<String, Any> {
        return try {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Lvguo")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return mapOf("ok" to false, "error" to "无法写入相册")
            contentResolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                out.flush()
            } ?: return mapOf("ok" to false, "error" to "无法打开相册输出流")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                contentResolver.update(uri, done, null, null)
            }
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "保存失败"))
        }
    }

    override fun onDestroy() {
        clearMediaSession()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_IMAGE) {
            val res = pendingImageResult
            pendingImageResult = null
            if (res == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                res.success(mapOf("ok" to false, "cancelled" to true))
                return
            }
            Thread {
                val payload = readAndCompressImage(uri)
                runOnUiThread { res.success(payload) }
            }.start()
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun readAndCompressImage(uri: Uri): Map<String, Any> {
        return try {
            val raw = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: return mapOf("ok" to false, "error" to "无法读取图片")
            val bmp = BitmapFactory.decodeByteArray(raw, 0, raw.size)
            val finalBytes: ByteArray
            if (bmp != null) {
                val maxSide = max(bmp.width, bmp.height)
                val target = if (maxSide > 1280) {
                    val scale = 1280f / maxSide
                    Bitmap.createScaledBitmap(
                        bmp,
                        (bmp.width * scale).toInt().coerceAtLeast(1),
                        (bmp.height * scale).toInt().coerceAtLeast(1),
                        true
                    )
                } else {
                    bmp
                }
                val bos = ByteArrayOutputStream()
                target.compress(Bitmap.CompressFormat.JPEG, 82, bos)
                if (target !== bmp) target.recycle()
                bmp.recycle()
                finalBytes = bos.toByteArray()
            } else {
                finalBytes = raw
            }
            mapOf(
                "ok" to true,
                "data" to Base64.encodeToString(finalBytes, Base64.NO_WRAP),
                "name" to "comment_${System.currentTimeMillis()}.jpg",
                "mime" to "image/jpeg"
            )
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "读取图片失败"))
        }
    }

    private fun isPackageInstalled(pkg: String): Boolean {
        return try {
            packageManager.getPackageInfo(pkg, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun openHongguoAuth(openUrl: String): Map<String, Any> {
        if (openUrl.isBlank()) {
            return mapOf("ok" to false, "error" to "授权链接为空")
        }
        val installed = isPackageInstalled(HONGGUO_PKG)
        if (installed) {
            val encoded = Uri.encode(openUrl)
            val candidates = listOf(
                Intent(Intent.ACTION_VIEW, Uri.parse("dragon8662://webview?url=$encoded")).apply {
                    setPackage(HONGGUO_PKG)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
                Intent(Intent.ACTION_VIEW, Uri.parse("dragonread://webview?url=$encoded")).apply {
                    setPackage(HONGGUO_PKG)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
                Intent(Intent.ACTION_VIEW, Uri.parse(openUrl)).apply {
                    setPackage(HONGGUO_PKG)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            )
            for (intent in candidates) {
                try {
                    if (intent.resolveActivity(packageManager) != null) {
                        startActivity(intent)
                        return mapOf("ok" to true, "mode" to "hongguo")
                    }
                } catch (_: Exception) {
                }
            }
        }
        return try {
            val fallback = Intent(Intent.ACTION_VIEW, Uri.parse(openUrl)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(fallback)
            mapOf("ok" to true, "mode" to if (installed) "system" else "browser")
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "无法调起授权页面"))
        }
    }

    private fun openSmsComposer(number: String, body: String): Map<String, Any> {
        if (number.isBlank()) {
            return mapOf("ok" to false, "error" to "收信号码为空")
        }
        return try {
            val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$number")).apply {
                putExtra("sms_body", body)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "无法打开系统短信应用"))
        }
    }

    /** 内测诊断：枚举设备支持的 video/hevc 解码器，用于判断是否存在软件 HEVC 解码器 */
    private fun listHevcDecoders(): Map<String, Any> {
        return try {
            val list = MediaCodecList(MediaCodecList.ALL_CODECS)
            val out = mutableListOf<String>()
            for (info in list.codecInfos) {
                if (info.isEncoder) continue
                if (info.supportedTypes.any { it.equals("video/hevc", ignoreCase = true) }) {
                    val sw = info.name.contains("google", ignoreCase = true) ||
                        info.name.contains("sw", ignoreCase = true) ||
                        info.name.contains("software", ignoreCase = true)
                    out.add("${info.name} [${if (sw) "可能软解" else "硬解/未知"}]")
                }
            }
            mapOf("ok" to true, "decoders" to out)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "枚举失败"))
        }
    }
}
