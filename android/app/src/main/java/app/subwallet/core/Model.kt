package app.subwallet.core

import java.time.Instant
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import java.util.Locale
import java.util.UUID
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** Picks the English or Chinese text; the app follows the system language like the iOS app. */
fun t(en: String, zh: String): String = if (Lang.zh) zh else en

object Lang {
    val zh: Boolean get() = Locale.getDefault().language == "zh"
}

/** Built-in categories (same raw values as iOS). */
enum class SubCategory(val raw: String, val cardHex: String, val chartHex: String) {
    ENT("ent", "#6B1E3A", "#E0457B"),
    WORK("work", "#1F2A44", "#4C7BD9"),
    MUSIC("music", "#43307A", "#9B5DE5"),
    HEALTH("health", "#1E4D3F", "#3FA34D"),
    CLOUD("cloud", "#2E5B85", "#1597B3"),
    OTHER("other", "#3A3A3C", "#8E8E93");

    val title: String
        get() = when (this) {
            ENT -> t("Entertainment", "娱乐")
            WORK -> t("Work", "工作")
            MUSIC -> t("Music", "音乐")
            HEALTH -> t("Health", "健康")
            CLOUD -> t("Cloud", "云存储")
            OTHER -> t("Other", "其他")
        }

    companion object {
        fun from(raw: String): SubCategory = entries.firstOrNull { it.raw == raw } ?: OTHER
    }
}

/** How often a subscription renews (same raw values as iOS). */
enum class BillingCycle(val raw: String, val perYear: Double, val perMonth: Double) {
    WEEK("week", 52.0, 52.0 / 12.0),
    MONTH("month", 12.0, 1.0),
    QUARTER("quarter", 4.0, 1.0 / 3.0),
    YEAR("year", 1.0, 1.0 / 12.0);

    val title: String
        get() = when (this) {
            WEEK -> t("Weekly", "每周")
            MONTH -> t("Monthly", "每月")
            QUARTER -> t("Every 3 months", "每 3 个月")
            YEAR -> t("Yearly", "每年")
        }

    val per: String
        get() = when (this) {
            WEEK -> t("/ wk", "/ 周")
            MONTH -> t("/ mo", "/ 月")
            QUARTER -> t("/ 3 mo", "/ 季")
            YEAR -> t("/ yr", "/ 年")
        }

    /** The k-th billing date counted from [anchor] (k may be negative). Months clamp to the month's end. */
    fun step(anchor: LocalDate, k: Int): LocalDate = when (this) {
        WEEK -> anchor.plusDays(7L * k)
        MONTH -> anchor.plusMonths(k.toLong())
        QUARTER -> anchor.plusMonths(3L * k)
        YEAR -> anchor.plusYears(k.toLong())
    }

    companion object {
        fun from(raw: String): BillingCycle = entries.firstOrNull { it.raw == raw } ?: MONTH
    }
}

/** One subscription. Field names and meanings match the iOS model and its JSON format. */
data class Sub(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val name: String,
    val serviceID: String = "",
    val price: Double,
    val currency: String,
    val cycle: BillingCycle,
    /** A real billing date (the due date the user entered); every other date is counted from it. */
    val anchor: LocalDate,
    val category: SubCategory,
    val colorHex: String,
    val paymentMethod: String = "",
    val remindDays: Int = 1,
    val isArchived: Boolean = false,
    val notes: String = "",
    val createdAt: Instant = Time.now(),
    val updatedAt: Instant = Time.now(),
)

object Time {
    /** Seconds precision, like the ISO 8601 dates in the shared JSON. */
    fun now(): Instant = Instant.now().truncatedTo(ChronoUnit.SECONDS)
}

/** Billing maths shared by every screen (ported from the iOS app). */
object Billing {
    fun today(): LocalDate = LocalDate.now()

    /** Index k such that step(anchor, k) is the first billing date on or after [day]. */
    fun nextIndex(anchor: LocalDate, cycle: BillingCycle, day: LocalDate): Int {
        val approxDays = ChronoUnit.DAYS.between(anchor, day).toDouble()
        val periodDays = 365.25 / cycle.perYear
        var k = floor(approxDays / periodDays).toInt() - 1
        while (cycle.step(anchor, k) < day) k++
        while (cycle.step(anchor, k - 1) >= day) k--
        return k
    }

    fun next(anchor: LocalDate, cycle: BillingCycle, day: LocalDate = today()): LocalDate =
        cycle.step(anchor, nextIndex(anchor, cycle, day))

    /** When the current period started: the billing date before the next one, counted from the anchor. */
    fun previous(anchor: LocalDate, cycle: BillingCycle, day: LocalDate = today()): LocalDate =
        cycle.step(anchor, nextIndex(anchor, cycle, day) - 1)

    /** The next [count] billing dates, starting with the next one. */
    fun upcoming(anchor: LocalDate, cycle: BillingCycle, count: Int, day: LocalDate = today()): List<LocalDate> {
        val k = nextIndex(anchor, cycle, day)
        return (0 until max(0, count)).map { cycle.step(anchor, k + it) }
    }

    /** All billing dates in [start, end). */
    fun occurrences(anchor: LocalDate, cycle: BillingCycle, start: LocalDate, end: LocalDate): List<LocalDate> {
        var k = nextIndex(anchor, cycle, start)
        val out = mutableListOf<LocalDate>()
        var guard = 0
        while (guard < 400) {
            val d = cycle.step(anchor, k)
            if (d >= end) break
            out += d
            k++
            guard++
        }
        return out
    }

    fun days(a: LocalDate, b: LocalDate): Int = ChronoUnit.DAYS.between(a, b).toInt()
}

/** A display-ready view of one subscription for today, in the main currency. */
data class SubInfo(
    val sub: Sub,
    val next: LocalDate,
    val previous: LocalDate,
    val daysLeft: Int,
    val cycleLength: Int,
    val elapsed: Int,
    val mainPrice: Double,
    val monthly: Double,
    val yearly: Double,
    val chargesSoFar: Int,
) {
    val id get() = sub.id
    val name get() = sub.name
    val progress: Float get() = if (cycleLength > 0) min(1f, elapsed.toFloat() / cycleLength) else 0f

    companion object {
        fun of(s: Sub, rates: Rates, mainCurrency: String, today: LocalDate = Billing.today()): SubInfo {
            val n = Billing.next(s.anchor, s.cycle, today)
            val p = Billing.previous(s.anchor, s.cycle, today)
            val len = max(1, Billing.days(p, n))
            val left = max(0, Billing.days(today, n))
            val main = rates.convert(s.price, s.currency, mainCurrency)
            val charges = if (s.anchor > today) 0 else max(0, Billing.nextIndex(s.anchor, s.cycle, today.plusDays(1)))
            return SubInfo(s, n, p, left, len, max(0, len - left), main, main * s.cycle.perMonth, main * s.cycle.perYear, charges)
        }
    }
}

data class CategoryGroup(val category: SubCategory, val subs: List<SubInfo>, val monthly: Double, val yearly: Double)

object Aggregate {
    /** Non-empty categories, most expensive first; subscriptions inside sorted by next charge. */
    fun ranked(subs: List<SubInfo>): List<CategoryGroup> =
        SubCategory.entries.mapNotNull { c ->
            val list = subs.filter { it.sub.category == c }.sortedWith(compareBy({ it.daysLeft }, { it.name }))
            if (list.isEmpty()) null else CategoryGroup(c, list, list.sumOf { it.monthly }, list.sumOf { it.yearly })
        }.sortedByDescending { it.monthly }

    fun totalMonthly(subs: List<SubInfo>) = subs.sumOf { it.monthly }
    fun totalYearly(subs: List<SubInfo>) = subs.sumOf { it.yearly }
}
