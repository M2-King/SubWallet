package app.subwallet.core

import android.content.Context
import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.security.SecureRandom
import java.time.Duration
import java.time.Instant
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** The user's own sync server (see /server in the repo); same settings as the iOS app. */
data class ServerConfig(val baseURL: String, val token: String, val key: String) {

    val symmetricKey: ByteArray by lazy {
        SyncCrypto.hkdf(key.toByteArray(), "SubWallet.Server.v1".toByteArray(), "enc".toByteArray(), 32)
    }

    /** Where this key's data lives on the server (reveals nothing about the key). */
    val vault: String by lazy {
        MessageDigest.getInstance("SHA-256").digest("$key|vault".toByteArray()).take(16)
            .joinToString("") { String.format("%02x", it) }
    }

    val blobURL: String get() = "$baseURL/v1/blob/$vault"

    companion object {
        private const val ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"

        fun load(context: Context): ServerConfig? {
            val sp = context.getSharedPreferences("server", Context.MODE_PRIVATE)
            val url = sp.getString("url", null) ?: return null
            val token = sp.getString("token", null) ?: return null
            val key = sp.getString("key", null) ?: return null
            return ServerConfig(url, token, key)
        }

        fun save(context: Context, cfg: ServerConfig?) {
            val e = context.getSharedPreferences("server", Context.MODE_PRIVATE).edit()
            if (cfg == null) e.clear() else e.putString("url", cfg.baseURL).putString("token", cfg.token).putString("key", cfg.key)
            e.apply()
        }

        /** Accepts "1.2.3.4:8787", "http://host:8787/", "https://sync.example.com". */
        fun normalizeURL(raw: String): String? {
            var s = raw.trim()
            if (s.isEmpty()) return null
            if (!s.lowercase().startsWith("http://") && !s.lowercase().startsWith("https://")) s = "http://$s"
            s = s.trimEnd('/')
            return runCatching { URL(s); s }.getOrNull()?.takeIf { URL(it).host.isNotEmpty() }
        }

        /** "SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX" (~124 bits). */
        fun newKey(): String {
            val r = SecureRandom()
            return "SW-" + (0 until 5).joinToString("-") { (0 until 5).map { ALPHABET[r.nextInt(ALPHABET.length)] }.joinToString("") }
        }

        fun normalizeKey(raw: String): String? {
            var chars = raw.uppercase().filter { it in ALPHABET }
            if (chars.startsWith("SW") && chars.length == 27) chars = chars.drop(2)
            if (chars.length != 25) return null
            return "SW-" + chars.chunked(5).joinToString("-")
        }
    }
}

/** HKDF-SHA256 and ChaCha20-Poly1305, byte-compatible with CryptoKit's ChaChaPoly combined format. */
object SyncCrypto {
    fun hkdf(ikm: ByteArray, salt: ByteArray, info: ByteArray, length: Int): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(salt, "HmacSHA256"))
        val prk = mac.doFinal(ikm)
        mac.init(SecretKeySpec(prk, "HmacSHA256"))
        val out = java.io.ByteArrayOutputStream()
        var t = ByteArray(0)
        var counter = 1
        while (out.size() < length) {
            mac.update(t)
            mac.update(info)
            mac.update(counter.toByte())
            t = mac.doFinal()
            out.write(t)
            counter++
        }
        return out.toByteArray().copyOf(length)
    }

    private fun cipher() = runCatching { Cipher.getInstance("ChaCha20/Poly1305/NoPadding") }
        .getOrElse { Cipher.getInstance("ChaCha20-Poly1305") }

    /** nonce (12) || ciphertext || tag (16) */
    fun seal(plain: ByteArray, key: ByteArray): ByteArray {
        val nonce = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = cipher()
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(nonce))
        return nonce + c.doFinal(plain)
    }

    fun open(combined: ByteArray, key: ByteArray): ByteArray? = runCatching {
        if (combined.size < 28) return null
        val c = cipher()
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(combined.copyOfRange(0, 12)))
        c.doFinal(combined, 12, combined.size - 12)
    }.getOrNull()
}

/** HTTP for the server channel. */
object ServerClient {
    sealed class Read {
        object Missing : Read()
        data class Ok(val file: SyncDTO, val etag: String?) : Read()
        data class Failed(val message: String) : Read()
    }

    sealed class Write {
        object Ok : Write()
        object Conflict : Write()
        data class Failed(val message: String) : Write()
    }

    private fun open(url: String, cfg: ServerConfig, method: String): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 15_000
            readTimeout = 20_000
            useCaches = false
            setRequestProperty("Authorization", "Bearer " + cfg.token)
        }

    fun describe(code: Int): String = when (code) {
        401 -> t("The server rejected the access token.", "服务器拒绝了访问令牌。")
        404 -> t("This address doesn’t look like a SubWallet sync server.", "这个地址看起来不是 SubWallet 同步服务器。")
        413 -> t("The server refused the upload (too large).", "服务器拒绝了上传（太大）。")
        else -> t("The server answered with error $code.", "服务器返回错误 $code。")
    }

    suspend fun read(cfg: ServerConfig): Read = withContext(Dispatchers.IO) {
        try {
            val c = open(cfg.blobURL, cfg, "GET")
            try {
                val code = c.responseCode
                if (code == 404) {
                    val h = open("${cfg.baseURL}/v1/health", cfg, "GET")
                    val ok = runCatching { h.responseCode == 200 && h.inputStream.bufferedReader().readText() == "ok" }.getOrDefault(false)
                    h.disconnect()
                    return@withContext if (ok) Read.Missing else Read.Failed(describe(404))
                }
                if (code != 200) return@withContext Read.Failed(describe(code))
                val data = c.inputStream.readBytes()
                val plain = SyncCrypto.open(data, cfg.symmetricKey)
                    ?: return@withContext Read.Failed(t("The encryption key doesn’t match the data on the server. Use the same key on every device.", "加密密钥和服务器上的数据不匹配。请在每台设备上使用同一个密钥。"))
                Read.Ok(json.decodeFromString(SyncDTO.serializer(), plain.decodeToString()), c.getHeaderField("ETag"))
            } finally {
                c.disconnect()
            }
        } catch (e: Exception) {
            Read.Failed(e.localizedMessage ?: e.toString())
        }
    }

    suspend fun write(file: SyncDTO, cfg: ServerConfig, etag: String?): Write = withContext(Dispatchers.IO) {
        try {
            val body = SyncCrypto.seal(json.encodeToString(SyncDTO.serializer(), file).toByteArray(), cfg.symmetricKey)
            val c = open(cfg.blobURL, cfg, "PUT")
            try {
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/octet-stream")
                if (etag != null) c.setRequestProperty("If-Match", etag) else c.setRequestProperty("If-None-Match", "*")
                c.setFixedLengthStreamingMode(body.size)
                c.outputStream.use { it.write(body) }
                when (val code = c.responseCode) {
                    200, 201 -> Write.Ok
                    412 -> Write.Conflict
                    else -> Write.Failed(describe(code))
                }
            } finally {
                c.disconnect()
            }
        } catch (e: Exception) {
            Write.Failed(e.localizedMessage ?: e.toString())
        }
    }

    /** Checks the address, the token and (if data exists) the encryption key. */
    suspend fun test(cfg: ServerConfig): String? = when (val r = read(cfg)) {
        is Read.Failed -> r.message
        else -> null
    }
}

/** Syncs with the user's server: read, merge (newest edit wins), write back if anything differs. */
class SyncEngine(private val context: Context, private val store: SubStore, private val prefs: Prefs) {
    data class State(
        val syncing: Boolean = false,
        val lastSync: Instant? = null,
        val lastError: String? = null,
        val peers: List<PeerDTO> = emptyList(),
    )

    private val _server = MutableStateFlow(ServerConfig.load(context))
    private val _state = MutableStateFlow(State())
    val server: StateFlow<ServerConfig?> = _server
    val state: StateFlow<State> = _state
    private val mutex = Mutex()
    private var etag: String? = null

    fun setServer(cfg: ServerConfig?) {
        ServerConfig.save(context, cfg)
        _server.value = cfg
        etag = null
        _state.value = State()
    }

    suspend fun sync() {
        val cfg = _server.value ?: return
        if (mutex.isLocked) return
        mutex.withLock {
            _state.value = _state.value.copy(syncing = true)
            val err = syncOne(cfg, retry = true)
            _state.value = _state.value.copy(
                syncing = false,
                lastError = err,
                lastSync = if (err == null) Instant.now() else _state.value.lastSync,
            )
        }
    }

    private suspend fun syncOne(cfg: ServerConfig, retry: Boolean): String? {
        val remote: SyncDTO? = when (val r = ServerClient.read(cfg)) {
            is ServerClient.Read.Missing -> { etag = null; null }
            is ServerClient.Read.Ok -> { etag = r.etag; r.file }
            // never overwrite something we could not read
            is ServerClient.Read.Failed -> return r.message
        }
        val m = store.merge(remote)

        // device presence: refresh our own entry at most once an hour
        val peers = remote?.devices.orEmpty().toMutableList()
        val now = Time.now()
        var presenceChanged = false
        val i = peers.indexOfFirst { it.id == prefs.deviceID }
        if (i >= 0) {
            if (Duration.between(Iso.parse(peers[i].seen), now).seconds > 3600) {
                peers[i] = peers[i].copy(seen = Iso.format(now))
                presenceChanged = true
            }
        } else {
            peers += PeerDTO(prefs.deviceID, deviceKind(), Iso.format(now))
            presenceChanged = true
        }
        _state.value = _state.value.copy(peers = peers.filter { it.id != prefs.deviceID })

        val remoteSig = remote?.let { syncSignature(it.subscriptions, it.deleted) }
        if (presenceChanged || syncSignature(m.items, m.deleted) != remoteSig) {
            val out = SyncDTO(updatedAt = Iso.format(now), subscriptions = m.items, deleted = m.deleted, devices = peers)
            when (val w = ServerClient.write(out, cfg, etag)) {
                is ServerClient.Write.Ok -> Unit
                // another device wrote in between: merge its version and try once more
                is ServerClient.Write.Conflict -> if (retry) return syncOne(cfg, retry = false)
                is ServerClient.Write.Failed -> return w.message
            }
        }
        return null
    }

    companion object {
        fun deviceKind(): String = "Android"

        /** "Connected to iPhone, iPad" once another device has synced through the server recently. */
        fun peerStatus(peers: List<PeerDTO>): String {
            val recent = peers.filter { Duration.between(Iso.parse(it.seen), Instant.now()).toDays() < 60 }
            if (recent.isEmpty()) return t("This device only", "仅此设备")
            val kinds = recent.map { it.kind }.toSet().sorted().joinToString(", ")
            return t("Connected to $kinds", "已连接 $kinds")
        }

        @Suppress("unused")
        val model: String get() = Build.MODEL
    }
}
