package app.homekitchen.home_recipes

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.homekitchen.home_recipes/updates",
        ).setMethodCallHandler { call, result ->
            if (call.method != "install") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val url = call.argument<String>("url")
            val digest = call.argument<String>("sha256")
            if (url == null || digest == null || !digest.matches(Regex("[a-fA-F0-9]{64}"))) {
                result.error("metadata", "更新文件信息无效。", null)
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                try {
                    startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                    result.error("approval", "请允许此应用安装更新，返回后再点一次「下载并安装」。", null)
                } catch (_: Exception) {
                    result.error("approval", "设备当前不允许此应用安装更新。", null)
                }
                return@setMethodCallHandler
            }
            Thread {
                try {
                    val apk = downloadApk(URL(url), digest)
                    runOnUiThread {
                        try {
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                            startActivity(Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            })
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("installer", "无法打开系统安装界面。", null)
                        }
                    }
                } catch (error: Exception) {
                    runOnUiThread {
                        val message = if (error is DigestMismatch) "安装包校验未通过，请重新检查更新。"
                            else "安装包下载失败，请检查网络后重试。"
                        result.error("download", message, null)
                    }
                }
            }.start()
        }
    }

    private fun downloadApk(source: URL, expected: String): File {
        val folder = File(cacheDir, "updates").apply { mkdirs() }
        val file = File.createTempFile("home-recipes-", ".apk", folder)
        try {
            val hash = MessageDigest.getInstance("SHA-256")
            val connection = openRelease(source)
            try {
                connection.inputStream.use { input ->
                    file.outputStream().use { output ->
                        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                        var total = 0L
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            total += count
                            if (total > 200L * 1024 * 1024) throw IOException("APK too large")
                            hash.update(buffer, 0, count)
                            output.write(buffer, 0, count)
                        }
                    }
                }
            } finally {
                connection.disconnect()
            }
            val actual = hash.digest().joinToString("") { "%02x".format(it) }
            if (!actual.equals(expected, ignoreCase = true)) throw DigestMismatch()
            folder.listFiles()?.filter { it != file }?.forEach { it.delete() }
            return file
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    private fun openRelease(source: URL): HttpURLConnection {
        var address = source
        repeat(6) {
            val host = address.host.lowercase()
            if (address.protocol != "https" || (host != "github.com" && !host.endsWith(".githubusercontent.com"))) {
                throw IOException("Untrusted APK host")
            }
            val connection = (address.openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = 15_000
                readTimeout = 30_000
            }
            val status = connection.responseCode
            if (status == 200) return connection
            val redirect = connection.getHeaderField("Location")
            connection.disconnect()
            if (status !in 300..399 || redirect == null) throw IOException("APK HTTP $status")
            address = URL(address, redirect)
        }
        throw IOException("Too many APK redirects")
    }

    private class DigestMismatch : IOException()
}
