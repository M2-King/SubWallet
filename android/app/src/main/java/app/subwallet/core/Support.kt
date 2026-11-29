package app.subwallet.core

import android.content.Context
import android.content.SharedPreferences
import java.text.DecimalFormat
import java.text.NumberFormat
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Currency
import java.util.Locale
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/** Hex colour helpers (ported from iOS). */
object Hex {
    fun rgb(hex: String): Triple<Double, Double, Double> {
        val s = hex.trim().removePrefix("#").uppercase()
        val v = if (s.length == 6) s.toLongOrNull(16) else null
        v ?: return Triple(0.12, 0.12, 0.13)
        return Triple(((v shr 16) and 0xFF) / 255.0, ((v shr 8) and 0xFF) / 255.0, (v and 0xFF) / 255.0)
    }

    fun argb(hex: String): Long {
        val (r, g, b) = rgb(hex)
        fun c(x: Double) = (x * 255).roundToInt().coerceIn(0, 255).toLong()
        return (0xFFL shl 24) or (c(r) shl 16) or (c(g) shl 8) or c(b)
    }

    /** WCAG relative luminance. */
    fun luminance(hex: String): Double {
        val (r, g, b) = rgb(hex)
        fun lin(x: Double) = if (x <= 0.03928) x / 12.92 else ((x + 0.055) / 1.055).pow(2.4)
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    fun string(r: Double, g: Double, b: Double): String {
        fun c(x: Double) = (x * 255).roundToInt().coerceIn(0, 255)
        return String.format(Locale.US, "#%02X%02X%02X", c(r), c(g), c(b))
    }

    /** Darkens a brand colour until white text on it is legible (same rule as iOS). */
    fun cardColor(brand: String): String {
        if (luminance(brand) < 0.006) return "#1F1F21"
        var (r, g, b) = rgb(brand)
        var k = 0
        while (k < 14 && 1.05 / (luminance(string(r, g, b)) + 0.05) < 4.6) {
            r *= 0.9; g *= 0.9; b *= 0.9; k++
        }
        return string(r, g, b)
    }

    const val PAPER = "#F1EFEA"

    val swatches = listOf("#1F1F21", "#B1060F", "#C2410C", "#0E6B34", "#1E4D3F", "#2D6CB5", "#45389E", PAPER)
}

/** Locale-aware money and date formatting. */
object Fmt {
    private val cache = HashMap<String, NumberFormat>()

    fun symbol(code: String): String = when (code) {
        "USD" -> "$"; "EUR" -> "€"; "GBP" -> "£"; "CNY" -> "¥"; "JPY" -> "¥"; "KRW" -> "₩"; "INR" -> "₹"
        "HKD" -> "HK$"; "TWD" -> "NT$"; "SGD" -> "S$"; "MYR" -> "RM"; "AUD" -> "A$"; "CAD" -> "C$"
        "NZD" -> "NZ$"; "THB" -> "฿"; "PHP" -> "₱"; "VND" -> "₫"; "TRY" -> "₺"; "RUB" -> "₽"
        "BRL" -> "R$"; "MXN" -> "MX$"
        else -> "$code "
    }

    fun money(value: Double, code: String): String {
        val f = cache.getOrPut(code + "|" + Locale.getDefault()) {
            val nf = NumberFormat.getCurrencyInstance(Locale.getDefault())
            runCatching { nf.currency = Currency.getInstance(code) }
            if (nf is DecimalFormat) {
                val sym = nf.decimalFormatSymbols
                sym.currencySymbol = symbol(code)
                nf.decimalFormatSymbols = sym
            }
            val noDecimals = code in setOf("JPY", "KRW", "VND", "IDR")
            nf.minimumFractionDigits = if (noDecimals) 0 else 2
            nf.maximumFractionDigits = if (noDecimals) 0 else 2
            nf
        }
        return f.format(value)
    }

    fun currencyName(code: String): String =
        runCatching { Currency.getInstance(code).getDisplayName(Locale.getDefault()) }.getOrDefault(code)

    private fun fmt(pattern: String) = DateTimeFormatter.ofPattern(pattern, Locale.getDefault())

    /** "Nov 30" / "11月30日" (adds the year when it is not this year). */
    fun short(d: LocalDate): String {
        val same = d.year == LocalDate.now().year
        return if (Lang.zh) d.format(fmt(if (same) "M月d日" else "yyyy年M月d日"))
        else d.format(fmt(if (same) "MMM d" else "MMM d, yyyy"))
    }

    /** "Mon, Nov 30" / "11月30日 周一". */
    fun long(d: LocalDate): String {
        val same = d.year == LocalDate.now().year
        return if (Lang.zh) d.format(fmt(if (same) "M月d日 EEE" else "yyyy年M月d日 EEE"))
        else d.format(fmt(if (same) "EEE, MMM d" else "EEE, MMM d, yyyy"))
    }

    fun monthShort(d: LocalDate): String = if (Lang.zh) "${d.monthValue}月" else d.format(fmt("MMM"))

    fun inDays(n: Int): String = when {
        n <= 0 -> t("today", "今天")
        n == 1 -> t("tomorrow", "明天")
        else -> t("in $n days", "$n 天后")
    }

    fun remind(days: Int): String = when {
        days < 0 -> t("Off", "关闭")
        days == 0 -> t("On the day", "当天")
        days == 1 -> t("1 day before", "提前 1 天")
        else -> t("$days days before", "提前 $days 天")
    }

    fun subscriptions(n: Int): String = if (n == 1) t("1 subscription", "1 项订阅") else t("$n subscriptions", "$n 项订阅")

    fun time(minutes: Int): String = String.format(Locale.getDefault(), "%d:%02d", minutes / 60, minutes % 60)

    fun priceString(v: Double): String =
        if (v == Math.rint(v)) v.toLong().toString() else String.format(Locale.US, "%.2f", v)
}

/** App preferences, observable from Compose. */
class Prefs(context: Context) {
    val sp: SharedPreferences = context.getSharedPreferences("subwallet", Context.MODE_PRIVATE)

    private fun stringFlow(key: String, def: String) = MutableStateFlow(sp.getString(key, def) ?: def)
    private fun intFlow(key: String, def: Int) = MutableStateFlow(sp.getInt(key, def))
    private fun boolFlow(key: String, def: Boolean) = MutableStateFlow(sp.getBoolean(key, def))

    private val _mainCurrency = stringFlow("mainCurrency", defaultCurrency())
    private val _notificationsOn = boolFlow("notificationsOn", true)
    private val _defaultRemind = intFlow("defaultRemind", 1)
    private val _remindMinutes = intFlow("remindMinutes", 9 * 60)
    private val _appearance = stringFlow("appearance", "system")

    val mainCurrency: StateFlow<String> = _mainCurrency
    val notificationsOn: StateFlow<Boolean> = _notificationsOn
    val defaultRemind: StateFlow<Int> = _defaultRemind
    val remindMinutes: StateFlow<Int> = _remindMinutes
    val appearance: StateFlow<String> = _appearance

    fun setMainCurrency(v: String) { _mainCurrency.value = v; sp.edit().putString("mainCurrency", v).apply() }
    fun setNotificationsOn(v: Boolean) { _notificationsOn.value = v; sp.edit().putBoolean("notificationsOn", v).apply() }
    fun setDefaultRemind(v: Int) { _defaultRemind.value = v; sp.edit().putInt("defaultRemind", v).apply() }
    fun setRemindMinutes(v: Int) { _remindMinutes.value = v; sp.edit().putInt("remindMinutes", v).apply() }
    fun setAppearance(v: String) { _appearance.value = v; sp.edit().putString("appearance", v).apply() }

    /** This install's id for the sync file's device list. */
    val deviceID: String by lazy {
        sp.getString("deviceID", null) ?: java.util.UUID.randomUUID().toString().uppercase().also {
            sp.edit().putString("deviceID", it).apply()
        }
    }

    companion object {
        fun defaultCurrency(): String {
            val code = runCatching { Currency.getInstance(Locale.getDefault()).currencyCode }.getOrNull() ?: "USD"
            return if (code in Rates.SUPPORTED) code else "USD"
        }
    }
}
