package app.subwallet.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.subwallet.core.Aggregate
import app.subwallet.core.Billing
import app.subwallet.core.Fmt
import app.subwallet.core.SubInfo
import app.subwallet.core.t
import java.time.LocalDate
import kotlin.math.roundToInt

@Composable
fun StatsScreen(infos: List<SubInfo>, main: String, pad: PaddingValues) {
    val p = LocalPalette.current
    val today = Billing.today()
    val groups = remember(infos) { Aggregate.ranked(infos) }
    val monthly = Aggregate.totalMonthly(infos)
    val yearly = Aggregate.totalYearly(infos)
    val week = infos.filter { it.daysLeft <= 7 }

    // charges in the next 30 days, soonest first
    val upcoming = remember(infos) {
        infos.flatMap { s -> Billing.occurrences(s.sub.anchor, s.sub.cycle, today, today.plusDays(31)).map { d -> d to s } }
            .sortedWith(compareBy({ it.first }, { it.second.name }))
    }
    // the next 12 months, by month
    val forecast = remember(infos) {
        val start = today.withDayOfMonth(1)
        (0 until 12).map { m ->
            val from = start.plusMonths(m.toLong())
            val to = from.plusMonths(1)
            val sum = infos.sumOf { s -> Billing.occurrences(s.sub.anchor, s.sub.cycle, if (m == 0) today else from, to).size * s.mainPrice }
            from to sum
        }
    }

    Column(
        Modifier.fillMaxSize().background(p.grouped).verticalScroll(rememberScrollState()).statusBarsPadding()
            .padding(bottom = pad.calculateBottomPadding() + 24.dp),
    ) {
        Text(t("Stats", "统计"), color = p.primary, fontSize = 34.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(start = 20.dp, top = 18.dp))

        Row(Modifier.padding(horizontal = 16.dp).padding(top = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Tile(t("Per month", "每月"), Fmt.money(monthly, main), Fmt.subscriptions(infos.size), Modifier.weight(1f))
            Tile(t("Per year", "每年"), Fmt.money(yearly, main), t("all subscriptions", "全部订阅"), Modifier.weight(1f))
            Tile(t("Next 7 days", "未来 7 天"), Fmt.money(week.sumOf { it.mainPrice }, main),
                if (week.size == 1) t("1 charge", "1 笔") else t("${week.size} charges", "${week.size} 笔"), Modifier.weight(1f))
        }

        if (infos.isEmpty()) {
            Footnote(t("Add subscriptions to see where your money goes.", "添加订阅后，这里会显示钱都花在哪儿了。"))
            return@Column
        }

        SectionHeader(t("By category", "按分类"))
        Group {
            Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(132.dp), contentAlignment = Alignment.Center) {
                    Canvas(Modifier.size(132.dp)) {
                        val stroke = 22.dp.toPx()
                        val total = groups.sumOf { it.monthly }.takeIf { it > 0 } ?: 1.0
                        var start = -90f
                        val gap = if (groups.size > 1) 2f else 0f
                        for (g in groups) {
                            val sweep = (g.monthly / total * 360).toFloat()
                            drawArc(hexColor(g.category.chartHex), start + gap / 2, (sweep - gap).coerceAtLeast(0.5f), false,
                                topLeft = Offset(stroke / 2, stroke / 2), size = Size(size.width - stroke, size.height - stroke),
                                style = Stroke(stroke, cap = StrokeCap.Butt))
                            start += sweep
                        }
                    }
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(Fmt.money(monthly, main), color = p.primary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                        Text(t("/ mo", "/ 月"), color = p.secondary, fontSize = 12.sp)
                    }
                }
                Spacer(Modifier.width(16.dp))
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val total = monthly.takeIf { it > 0 } ?: 1.0
                    groups.forEach { g ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(10.dp).clip(CircleShape).background(hexColor(g.category.chartHex)))
                            Spacer(Modifier.width(8.dp))
                            Text(g.category.title, color = p.primary, fontSize = 14.sp, modifier = Modifier.weight(1f), maxLines = 1)
                            Text("${(g.monthly / total * 100).roundToInt()}%", color = p.secondary, fontSize = 14.sp)
                        }
                    }
                }
            }
        }

        SectionHeader(t("Insights", "洞察"))
        Group {
            val top = infos.maxByOrNull { it.monthly }
            if (top != null) {
                SettingRow(null, "", t("Most expensive", "最贵的订阅"), first = true) {
                    ValueText("${top.name} · ${Fmt.money(top.monthly, main)} ${t("/ mo", "/ 月")}")
                }
            }
            val soonest = infos.minByOrNull { it.daysLeft }
            if (soonest != null) {
                SettingRow(null, "", t("Next charge", "下次扣费")) { ValueText("${soonest.name} · ${Fmt.inDays(soonest.daysLeft)}") }
            }
            SettingRow(null, "", t("Daily average", "日均")) { ValueText(Fmt.money(yearly / 365, main)) }
        }

        SectionHeader(t("Next 12 months", "未来 12 个月"))
        Group { ForecastChart(forecast, main) }

        SectionHeader(t("Upcoming charges", "近期扣费"))
        Group {
            if (upcoming.isEmpty()) {
                SettingRow(null, "", t("Nothing in the next 30 days", "未来 30 天没有扣费"), first = true)
            }
            upcoming.take(20).forEachIndexed { i, (d, s) ->
                Row(Modifier.padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    ServiceIcon(s.sub.serviceID, s.name, 30.dp, s.sub.colorHex)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        if (i > 0) Box(Modifier.fillMaxWidth().height(0.5.dp).background(p.separator))
                        Row(Modifier.padding(end = 16.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(s.name, color = p.primary, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text("${Fmt.short(d)} · ${Fmt.inDays(Billing.days(today, d))}", color = p.secondary, fontSize = 13.sp)
                            }
                            Text(Fmt.money(s.sub.price, s.sub.currency), color = p.primary, fontSize = 16.sp)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Tile(title: String, value: String, sub: String, modifier: Modifier) {
    val p = LocalPalette.current
    Column(modifier.clip(RoundedCornerShape(14.dp)).background(p.cell).padding(12.dp)) {
        Text(title, color = p.secondary, fontSize = 12.sp, maxLines = 1)
        Text(value, color = p.primary, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(sub, color = p.secondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun ForecastChart(data: List<Pair<LocalDate, Double>>, main: String) {
    val p = LocalPalette.current
    val max = data.maxOfOrNull { it.second }?.takeIf { it > 0 } ?: 1.0
    Column(Modifier.padding(16.dp)) {
        Text("${Fmt.money(data.sumOf { it.second }, main)} ${t("in total", "合计")}", color = p.secondary, fontSize = 13.sp)
        Spacer(Modifier.height(10.dp))
        Canvas(Modifier.fillMaxWidth().height(120.dp)) {
            val n = data.size
            val slot = size.width / n
            val bar = slot * 0.56f
            data.forEachIndexed { i, (_, v) ->
                val h = (v / max * (size.height - 4)).toFloat().coerceAtLeast(3f)
                drawRoundRect(if (i == 0) p.accent else p.accent.copy(alpha = 0.45f),
                    topLeft = Offset(i * slot + (slot - bar) / 2, size.height - h), size = Size(bar, h),
                    cornerRadius = CornerRadius(4.dp.toPx()))
            }
        }
        Spacer(Modifier.height(6.dp))
        Row(Modifier.fillMaxWidth()) {
            data.forEach { (d, _) ->
                Text(Fmt.monthShort(d), color = p.secondary, fontSize = 10.sp, maxLines = 1,
                    modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
        }
    }
}
