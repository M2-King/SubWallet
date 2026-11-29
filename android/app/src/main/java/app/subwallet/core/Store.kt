package app.subwallet.core

import android.content.Context
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

// MARK: - JSON format shared with the iOS app (backup files and sync files)

@Serializable
data class ItemDTO(
    val id: String,
    val name: String,
    val serviceID: String = "",
    val price: Double,
    val currency: String,
    val cycle: String,
    val anchorDate: String,
    val category: String,
    val colorHex: String,
    val paymentMethod: String = "",
    val remindDays: Int = 1,
    val isArchived: Boolean = false,
    val notes: String = "",
    val createdAt: String,
    val updatedAt: String? = null,
)

@Serializable
data class BackupDTO(
    val app: String = "SubWallet",
    val version: Int = 1,
    val exportedAt: String,
    val subscriptions: List<ItemDTO>,
)

@Serializable
data class TombDTO(val id: String, val at: String)

@Serializable
data class PeerDTO(val id: String, val kind: String, val seen: String)

@Serializable
data class SyncDTO(
    val app: String = "SubWallet",
    val version: Int = 1,
    val updatedAt: String,
    val subscriptions: List<ItemDTO>,
    val deleted: List<TombDTO> = emptyList(),
    val devices: List<PeerDTO>? = null,
)

object Iso {
    /** ISO 8601 without fractional seconds, which is what the iOS app writes and reads. */
    fun format(i: Instant): String = i.truncatedTo(ChronoUnit.SECONDS).toString()

    fun parse(s: String): Instant =
        runCatching { Instant.parse(s) }.getOrElse { OffsetDateTime.parse(s).toInstant() }.truncatedTo(ChronoUnit.SECONDS)

    fun day(i: Instant): LocalDate = i.atZone(ZoneId.systemDefault()).toLocalDate()

    fun startOfDay(d: LocalDate): Instant = d.atStartOfDay(ZoneId.systemDefault()).toInstant()
}

val json = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = false
}

private val prettyJson = Json(from = json) { prettyPrint = true }

fun Sub.toDTO() = ItemDTO(
    id = id, name = name, serviceID = serviceID, price = price, currency = currency, cycle = cycle.raw,
    anchorDate = Iso.format(Iso.startOfDay(anchor)), category = category.raw, colorHex = colorHex,
    paymentMethod = paymentMethod, remindDays = remindDays, isArchived = isArchived, notes = notes,
    createdAt = Iso.format(createdAt), updatedAt = Iso.format(updatedAt),
)

fun ItemDTO.toSub(): Sub {
    val created = Iso.parse(createdAt)
    return Sub(
        id = id.uppercase(), name = name, serviceID = serviceID, price = price, currency = currency,
        cycle = BillingCycle.from(cycle), anchor = Iso.day(Iso.parse(anchorDate)), category = SubCategory.from(category),
        colorHex = colorHex, paymentMethod = paymentMethod, remindDays = remindDays, isArchived = isArchived,
        notes = notes, createdAt = created, updatedAt = updatedAt?.let { Iso.parse(it) } ?: created,
    )
}

// MARK: - Store

/** Every subscription on this device plus deletion tombstones, saved as JSON in app storage. */
class SubStore(context: Context) {
    private val file = File(context.filesDir, "subscriptions.json")
    private val _subs = MutableStateFlow<List<Sub>>(emptyList())
    private var tombstones = HashMap<String, Instant>()
    private val _edits = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    val subs: StateFlow<List<Sub>> = _subs
    /** Fires after every local change (not after merging another device's changes). */
    val edits: SharedFlow<Unit> = _edits

    init { load() }

    @Synchronized
    private fun load() {
        if (!file.exists()) return
        runCatching {
            val f = json.decodeFromString(SyncDTO.serializer(), file.readText())
            _subs.value = f.subscriptions.map { it.toSub() }
            tombstones = HashMap(f.deleted.associate { it.id.uppercase() to Iso.parse(it.at) })
        }
    }

    @Synchronized
    private fun persist() {
        val f = SyncDTO(
            updatedAt = Iso.format(Time.now()),
            subscriptions = _subs.value.map { it.toDTO() },
            deleted = tombstones.map { TombDTO(it.key, Iso.format(it.value)) },
        )
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.writeText(json.encodeToString(SyncDTO.serializer(), f))
        tmp.renameTo(file)
    }

    fun get(id: String): Sub? = _subs.value.firstOrNull { it.id == id }

    /** Adds or replaces a subscription, marking it as the newest version. */
    @Synchronized
    fun upsert(sub: Sub) {
        val s = sub.copy(updatedAt = Time.now())
        val list = _subs.value.toMutableList()
        val i = list.indexOfFirst { it.id == s.id }
        if (i >= 0) list[i] = s else list += s
        _subs.value = list
        persist()
        _edits.tryEmit(Unit)
    }

    @Synchronized
    fun delete(id: String) {
        _subs.value = _subs.value.filterNot { it.id == id }
        tombstones[id] = Time.now()
        persist()
        _edits.tryEmit(Unit)
    }

    /** Inserts or updates every subscription in a backup (matched by id). Returns how many. */
    @Synchronized
    fun restore(text: String): Int {
        val items = runCatching { json.decodeFromString(BackupDTO.serializer(), text).subscriptions }
            .getOrElse { json.decodeFromString(SyncDTO.serializer(), text).subscriptions }
        val byID = LinkedHashMap(_subs.value.associateBy { it.id })
        val now = Time.now()
        for (it in items) {
            val s = it.toSub().copy(updatedAt = now)
            byID[s.id] = s
            tombstones.remove(s.id)
        }
        _subs.value = byID.values.toList()
        persist()
        _edits.tryEmit(Unit)
        return items.size
    }

    fun backupJSON(): String =
        prettyJson.encodeToString(BackupDTO.serializer(), BackupDTO(exportedAt = Iso.format(Time.now()), subscriptions = _subs.value.map { it.toDTO() }))

    data class MergeResult(val added: Int, val items: List<ItemDTO>, val deleted: List<TombDTO>)

    /** Merges another device's state (newest edit wins, tombstones delete) and returns the merged state to share back. */
    @Synchronized
    fun merge(remote: SyncDTO?): MergeResult {
        val byID = LinkedHashMap(_subs.value.associateBy { it.id })
        for (t in remote?.deleted.orEmpty()) {
            val id = t.id.uppercase()
            val at = Iso.parse(t.at)
            if (at > (tombstones[id] ?: Instant.MIN)) tombstones[id] = at
        }
        var added = 0
        for (item in remote?.subscriptions.orEmpty()) {
            val stamp = Iso.parse(item.updatedAt ?: item.createdAt)
            val id = item.id.uppercase()
            val t = tombstones[id]
            if (t != null && t >= stamp) continue
            val s = byID[id]
            if (s != null) {
                if (stamp > s.updatedAt) byID[id] = item.toSub().copy(updatedAt = stamp)
            } else {
                byID[id] = item.toSub().copy(updatedAt = stamp)
                added++
            }
        }
        for ((id, t) in tombstones) {
            val s = byID[id]
            if (s != null && s.updatedAt <= t) byID.remove(id)
        }
        val merged = byID.values.sortedBy { it.createdAt }
        _subs.value = merged
        persist()
        return MergeResult(added, merged.map { it.toDTO() }, tombstones.map { TombDTO(it.key, Iso.format(it.value)) }.sortedBy { it.at })
    }

    fun insertSamples(catalog: Catalog) {
        val today = Billing.today()
        fun color(id: String, fallback: String) = catalog.item(id)?.cardHex ?: fallback
        fun cat(id: String, fallback: SubCategory) = catalog.item(id)?.category ?: fallback
        val samples = listOf(
            Triple("netflix", "Netflix", Triple(15.49, "USD", 3)),
            Triple("disneyplus", "Disney+", Triple(13.99, "USD", 12)),
            Triple("youtube", "YouTube Premium", Triple(13.99, "USD", 21)),
            Triple("spotify", "Spotify", Triple(11.99, "USD", 8)),
            Triple("chatgpt", "ChatGPT Plus", Triple(20.0, "USD", 4)),
            Triple("notion", "Notion", Triple(9.5, "EUR", 15)),
            Triple("si_icloud", "iCloud+", Triple(2.99, "USD", 17)),
            Triple("googleone", "Google One", Triple(1.99, "USD", 25)),
        )
        for ((id, name, p) in samples) {
            upsert(Sub(name = name, serviceID = id, price = p.first, currency = p.second, cycle = BillingCycle.MONTH,
                anchor = today.plusDays(p.third.toLong()), category = cat(id, SubCategory.OTHER), colorHex = color(id, "#1F1F21")))
        }
    }
}

/** Order-independent fingerprint of a sync state, to tell whether anything changed. */
fun syncSignature(items: List<ItemDTO>, deleted: List<TombDTO>): String {
    val a = items.map { "${it.id.uppercase()}@${Iso.parse(it.updatedAt ?: it.createdAt).epochSecond}" }.sorted().joinToString(",")
    val b = deleted.map { "${it.id.uppercase()}@${Iso.parse(it.at).epochSecond}" }.sorted().joinToString(",")
    return "$a|$b"
}
