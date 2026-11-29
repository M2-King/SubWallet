package app.subwallet.core

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.HttpURLConnection
import java.net.URL

/** Exchange rates (units per 1 USD) from open.er-api.com, cached on device. */
class Rates(context: Context) {
    private val sp = context.getSharedPreferences("rates", Context.MODE_PRIVATE)
    private val _rates = MutableStateFlow(loadCache() ?: BUILT_IN)
    private val _updatedAt = MutableStateFlow(sp.getLong("updatedAt", 0L).takeIf { it > 0 })
    private val _loading = MutableStateFlow(false)

    val rates: StateFlow<Map<String, Double>> = _rates
    val updatedAt: StateFlow<Long?> = _updatedAt
    val loading: StateFlow<Boolean> = _loading

    fun rate(code: String): Double = _rates.value[code] ?: BUILT_IN[code] ?: 1.0

    fun convert(amount: Double, from: String, to: String): Double {
        if (from == to) return amount
        return amount / maxOf(rate(from), 1e-7) * rate(to)
    }

    suspend fun refresh(force: Boolean = false) {
        if (_loading.value) return
        val last = _updatedAt.value
        if (!force && last != null && System.currentTimeMillis() - last < 12 * 3600_000L) return
        _loading.value = true
        try {
            val body = withContext(Dispatchers.IO) {
                val c = URL("https://open.er-api.com/v6/latest/USD").openConnection() as HttpURLConnection
                c.connectTimeout = 15_000
                c.readTimeout = 15_000
                try {
                    if (c.responseCode != 200) null else c.inputStream.bufferedReader().readText()
                } finally {
                    c.disconnect()
                }
            } ?: return
            val root = Json.parseToJsonElement(body).jsonObject
            if (root["result"]?.jsonPrimitive?.content != "success") return
            val map = (root["rates"] as? JsonObject)?.mapNotNull { (k, v) ->
                v.jsonPrimitive.doubleOrNull?.let { k to it }
            }?.toMap().orEmpty()
            if (map.isEmpty()) return
            _rates.value = map
            val now = System.currentTimeMillis()
            _updatedAt.value = now
            sp.edit().putString("rates", Json.encodeToString(JsonObject.serializer(),
                JsonObject(map.mapValues { kotlinx.serialization.json.JsonPrimitive(it.value) }))).putLong("updatedAt", now).apply()
        } catch (_: Exception) {
            // keep the cached or built-in rates
        } finally {
            _loading.value = false
        }
    }

    private fun loadCache(): Map<String, Double>? {
        val raw = sp.getString("rates", null) ?: return null
        return runCatching {
            Json.parseToJsonElement(raw).jsonObject.mapNotNull { (k, v) -> v.jsonPrimitive.doubleOrNull?.let { k to it } }.toMap()
        }.getOrNull()?.takeIf { it.isNotEmpty() }
    }

    companion object {
        val SUPPORTED = listOf(
            "USD", "EUR", "GBP", "CNY", "JPY", "HKD", "TWD", "KRW", "SGD", "MYR", "AUD", "CAD", "CHF", "INR",
            "THB", "IDR", "PHP", "VND", "NZD", "SEK", "NOK", "DKK", "PLN", "BRL", "MXN", "TRY", "AED", "SAR", "ZAR", "RUB",
        )

        private val BUILT_IN = mapOf(
            "USD" to 1.0, "EUR" to 0.86, "GBP" to 0.75, "CNY" to 7.1, "JPY" to 152.0, "HKD" to 7.78, "TWD" to 31.0,
            "KRW" to 1400.0, "SGD" to 1.3, "MYR" to 4.2, "AUD" to 1.53, "CAD" to 1.39, "CHF" to 0.8, "INR" to 88.0,
            "THB" to 32.5, "IDR" to 16500.0, "PHP" to 58.0, "VND" to 26000.0, "NZD" to 1.75, "SEK" to 9.5, "NOK" to 10.1,
            "DKK" to 6.4, "PLN" to 3.65, "BRL" to 5.4, "MXN" to 18.4, "TRY" to 42.0, "AED" to 3.67, "SAR" to 3.75,
            "ZAR" to 17.5, "RUB" to 80.0,
        )
    }
}
