package app.subwallet.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** One searchable service, with its official icon (shared with the iOS app). */
data class ServiceItem(
    val id: String,
    val en: String,
    val zh: String,
    val category: SubCategory,
    val alias: String,
    val brandHex: String,
) {
    val displayName: String get() = if (Lang.zh) zh else en
    val otherName: String get() = if (Lang.zh) en else zh
    val cardHex: String by lazy { Hex.cardColor(brandHex) }
}

/** Loads services.json and the svc_<id>.webp icons from the APK's assets. */
class Catalog(private val context: Context) {
    val items: List<ServiceItem> by lazy { load() }
    private val byID: Map<String, ServiceItem> by lazy { items.associateBy { it.id } }
    private val icons = object : LruCache<String, Bitmap>(300) {}

    private fun load(): List<ServiceItem> = runCatching {
        val text = context.assets.open("services.json").bufferedReader().readText()
        Json.parseToJsonElement(text).jsonObject["items"]!!.jsonArray.mapNotNull { row ->
            val r = row.jsonArray.map { it.jsonPrimitive.content }
            if (r.size < 6) null else ServiceItem(r[0], r[1], r[2], SubCategory.from(r[3]), r[4], "#" + r[5])
        }
    }.getOrDefault(emptyList())

    fun item(id: String): ServiceItem? = if (id.isEmpty()) null else byID[id]

    fun icon(id: String): Bitmap? {
        if (id.isEmpty()) return null
        icons.get(id)?.let { return it }
        val bmp = runCatching {
            context.assets.open("icons/svc_$id.webp").use { BitmapFactory.decodeStream(it) }
        }.getOrNull() ?: return null
        icons.put(id, bmp)
        return bmp
    }

    val popular: List<ServiceItem>
        get() {
            val ids = if (Lang.zh)
                listOf("iqiyi", "tencentvideo", "youku", "bilibili", "qqmusic", "neteasemusic", "baidunetdisk", "wps", "chatgpt", "claude", "doubao", "keep")
            else
                listOf("chatgpt", "claude", "netflix", "spotify", "youtube", "disneyplus", "appletv", "notion", "microsoft365", "xbox", "duolingo", "si_icloud")
            return ids.mapNotNull { byID[it] }
        }

    /** English and Chinese names, pinyin and aliases; best matches first (same scoring as iOS). */
    fun search(query: String): List<ServiceItem> = scored(query).map { it.second }

    private fun scored(query: String): List<Pair<Int, ServiceItem>> {
        val q = norm(query)
        if (q.isEmpty()) return emptyList()
        val qc = q.replace(" ", "")
        val out = mutableListOf<Pair<Int, ServiceItem>>()
        for (it in items) {
            val en = norm(it.en)
            val zh = norm(it.zh)
            val enc = en.replace(" ", "")
            val zhc = zh.replace(" ", "")
            val alias = norm(it.alias)
            val s = when {
                en == q || zh == q || enc == qc || zhc == qc -> 100
                en.startsWith(q) || zh.startsWith(q) || enc.startsWith(qc) || zhc.startsWith(qc) -> 80
                alias.split(" ").any { a -> a.startsWith(qc) } -> 60
                enc.contains(qc) || zhc.contains(qc) -> 40
                alias.replace(" ", "").contains(qc) -> 20
                else -> 0
            }
            if (s > 0) out += s to it
        }
        return out.sortedWith(compareByDescending<Pair<Int, ServiceItem>> { it.first }.thenBy { it.second.displayName.length })
    }

    /** The catalog entry a spoken name most likely means, or null. "YouTube" → YouTube Premium. */
    fun bestMatch(names: List<String>): ServiceItem? {
        val parts = mutableListOf<String>()
        for (n in names) {
            parts += n
            parts += n.split('/', '|', '(', ')', '（', '）', ',', '，', '、').map { it.trim() }
        }
        var best: Pair<Int, ServiceItem>? = null
        for (p in parts) {
            if (p.isEmpty()) continue
            byID[norm(p).replace(" ", "")]?.let { return it }
            val top = scored(p).firstOrNull() ?: continue
            if (top.first >= 60 && top.first > (best?.first ?: 0)) best = top
        }
        return best?.second
    }

    companion object {
        fun norm(s: String): String {
            val lower = s.lowercase().replace("+", "plus")
            val sb = StringBuilder()
            for (ch in lower) if (ch.isLetterOrDigit() || ch == ' ') sb.append(ch)
            return sb.toString().trim()
        }
    }
}
