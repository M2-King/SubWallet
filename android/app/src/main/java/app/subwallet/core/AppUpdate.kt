package app.subwallet.core

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import app.subwallet.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * In-app update channel. Every CI build publishes update-android.json next to the APK in the
 * rolling `latest-apk` release; when its build number is newer, the APK is downloaded and handed
 * to the system installer (signed with the same key, so it installs over this version).
 */
class AppUpdate(private val context: Context) {
    @Serializable
    data class Info(val build: Int, val version: String, val notes: List<String> = emptyList(), val apk: String, val date: String? = null)

    sealed class State {
        object Idle : State()
        object Checking : State()
        object UpToDate : State()
        data class Available(val info: Info) : State()
        data class Failed(val message: String) : State()
    }

    private val _state = MutableStateFlow<State>(State.Idle)
    private val _downloading = MutableStateFlow(false)
    val state: StateFlow<State> = _state
    val downloading: StateFlow<Boolean> = _downloading
    private var lastChecked = 0L

    val currentBuild: Int get() = BuildConfig.VERSION_CODE
    val currentVersion: String get() = BuildConfig.VERSION_NAME

    val available: Info? get() = (_state.value as? State.Available)?.info

    suspend fun check(force: Boolean = false) {
        if (_state.value is State.Checking) return
        if (!force && System.currentTimeMillis() - lastChecked < 4 * 3600_000L) return
        _state.value = State.Checking
        _state.value = try {
            val text = withContext(Dispatchers.IO) { get(MANIFEST) }
            if (text == null) State.Failed(t("No update information has been published yet.", "还没有发布更新信息。"))
            else {
                val info = json.decodeFromString(Info.serializer(), text)
                lastChecked = System.currentTimeMillis()
                if (info.build > currentBuild) State.Available(info) else State.UpToDate
            }
        } catch (e: Exception) {
            State.Failed(e.localizedMessage ?: e.toString())
        }
    }

    /** Downloads the APK and opens the system installer. Returns an error message, or null. */
    suspend fun downloadAndInstall(info: Info): String? {
        if (_downloading.value) return null
        if (!context.packageManager.canRequestPackageInstalls()) {
            val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + context.packageName))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(i)
            return t("Allow SubWallet to install apps, then tap Download again.", "请允许 SubWallet 安装应用，然后再点一次下载。")
        }
        _downloading.value = true
        try {
            val file = withContext(Dispatchers.IO) {
                val dir = File(context.cacheDir, "updates").apply { mkdirs(); listFiles()?.forEach { it.delete() } }
                val out = File(dir, "SubWallet-${info.version}-build${info.build}.apk")
                val c = URL(info.apk).openConnection() as HttpURLConnection
                c.connectTimeout = 20_000
                c.readTimeout = 60_000
                c.instanceFollowRedirects = true
                try {
                    if (c.responseCode != 200) throw IllegalStateException(t("GitHub answered with error ${c.responseCode}.", "GitHub 返回错误 ${c.responseCode}。"))
                    c.inputStream.use { input -> out.outputStream().use { input.copyTo(it) } }
                } finally {
                    c.disconnect()
                }
                out
            }
            val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
            val i = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(i)
            return null
        } catch (e: Exception) {
            return e.localizedMessage ?: e.toString()
        } finally {
            _downloading.value = false
        }
    }

    private fun get(url: String): String? {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = 20_000
        c.readTimeout = 20_000
        c.useCaches = false
        c.instanceFollowRedirects = true
        return try {
            if (c.responseCode == 200) c.inputStream.bufferedReader().readText() else null
        } finally {
            c.disconnect()
        }
    }

    companion object {
        const val MANIFEST = "https://github.com/M2-King/SubWallet/releases/download/latest-apk/update-android.json"
    }
}
