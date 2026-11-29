package app.subwallet.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Work
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.subwallet.core.CategoryGroup
import app.subwallet.core.Fmt
import app.subwallet.core.Hex
import app.subwallet.core.SubCategory
import app.subwallet.core.SubInfo
import app.subwallet.core.t

val SubCategory.icon: ImageVector
    get() = when (this) {
        SubCategory.ENT -> Icons.Rounded.PlayCircle
        SubCategory.WORK -> Icons.Rounded.Work
        SubCategory.MUSIC -> Icons.Rounded.MusicNote
        SubCategory.HEALTH -> Icons.Rounded.Favorite
        SubCategory.CLOUD -> Icons.Rounded.Cloud
        SubCategory.OTHER -> Icons.Rounded.MoreHoriz
    }

/** Ink that stays legible on a card of the given colour. */
data class Ink(val primary: Color, val secondary: Color, val light: Boolean)

fun ink(cardHex: String): Ink {
    val light = Hex.luminance(cardHex) > 0.6
    return if (light) Ink(Color(0xFF1C1C1E), Color.Black.copy(alpha = 0.58f), true)
    else Ink(Color.White, Color.White.copy(alpha = 0.8f), false)
}

/** The service's official icon, or a lettered tile for custom subscriptions. */
@Composable
fun ServiceIcon(serviceID: String, name: String, size: Dp, tileHex: String? = null) {
    val catalog = app().catalog
    val bmp = remember(serviceID) { catalog.icon(serviceID)?.asImageBitmap() }
    val shape = RoundedCornerShape(size * 0.235f)
    if (bmp != null) {
        Image(bmp, contentDescription = name, contentScale = ContentScale.Crop,
            modifier = Modifier.size(size).clip(shape))
    } else {
        val hex = tileHex ?: "#3A3A3C"
        Box(Modifier.size(size).clip(shape).background(hexColor(hex)), contentAlignment = Alignment.Center) {
            Text(name.trim().take(1).uppercase(), color = ink(hex).primary, fontWeight = FontWeight.Bold,
                fontSize = (size.value * 0.46f).sp)
        }
    }
}

private fun cardBrush(hex: String): Brush {
    val base = hexColor(hex)
    return Brush.verticalGradient(listOf(lerpWhite(base, 0.12f), base))
}

private fun lerpWhite(c: Color, f: Float) = Color(
    red = c.red + (1 - c.red) * f, green = c.green + (1 - c.green) * f, blue = c.blue + (1 - c.blue) * f, alpha = 1f,
)

const val CARD_HEIGHT = 200

/** A subscription card, like a card in Apple Wallet. */
@Composable
fun SubscriptionCard(s: SubInfo, mainCurrency: String, modifier: Modifier = Modifier) {
    val k = ink(s.sub.colorHex)
    Box(
        modifier
            .fillMaxWidth()
            .height(CARD_HEIGHT.dp)
            .shadow(10.dp, RoundedCornerShape(18.dp))
            .clip(RoundedCornerShape(18.dp))
            .background(cardBrush(s.sub.colorHex))
            .border(0.5.dp, Color.White.copy(alpha = if (k.light) 0f else 0.12f), RoundedCornerShape(18.dp))
            .padding(horizontal = 18.dp, vertical = 16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            ServiceIcon(s.sub.serviceID, s.name, 34.dp, s.sub.colorHex)
            Spacer(Modifier.width(10.dp))
            Text(s.name, color = k.primary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            Column(horizontalAlignment = Alignment.End) {
                Text(Fmt.money(s.sub.price, s.sub.currency), color = k.primary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text(s.sub.cycle.per, color = k.secondary, fontSize = 12.sp)
            }
        }
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth()) {
            Text(t("Next charge", "下次扣费"), color = k.secondary, fontSize = 12.sp)
            Row(verticalAlignment = Alignment.Bottom) {
                Text(Fmt.long(s.next), color = k.primary, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Text(Fmt.inDays(s.daysLeft), color = if (s.daysLeft <= 3) Color(0xFFFFB340) else k.secondary, fontSize = 13.sp,
                    fontWeight = if (s.daysLeft <= 3) FontWeight.SemiBold else FontWeight.Normal)
            }
            Spacer(Modifier.height(8.dp))
            LinearProgressIndicator(
                progress = { s.progress },
                modifier = Modifier.fillMaxWidth().height(4.dp).clip(CircleShape),
                color = k.primary.copy(alpha = 0.9f),
                trackColor = k.primary.copy(alpha = 0.2f),
                drawStopIndicator = {},
            )
        }
    }
}

/** A category card: name, count, monthly total and the services inside. */
@Composable
fun CategoryCard(g: CategoryGroup, mainCurrency: String, modifier: Modifier = Modifier) {
    val hex = g.category.cardHex
    val soonest = g.subs.minByOrNull { it.daysLeft }
    Box(
        modifier
            .fillMaxWidth()
            .height(CARD_HEIGHT.dp)
            .shadow(10.dp, RoundedCornerShape(18.dp))
            .clip(RoundedCornerShape(18.dp))
            .background(cardBrush(hex))
            .border(0.5.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(18.dp))
            .padding(horizontal = 18.dp, vertical = 16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(34.dp).clip(RoundedCornerShape(9.dp)).background(Color.White.copy(alpha = 0.18f)),
                contentAlignment = Alignment.Center) {
                Icon(g.category.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(g.category.title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text(Fmt.subscriptions(g.subs.size), color = Color.White.copy(alpha = 0.75f), fontSize = 12.sp)
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(Fmt.money(g.monthly, mainCurrency), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text(t("/ mo", "/ 月"), color = Color.White.copy(alpha = 0.75f), fontSize = 12.sp)
            }
        }
        Row(Modifier.align(Alignment.BottomStart).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                if (soonest != null) {
                    Text(t("Next", "最近"), color = Color.White.copy(alpha = 0.75f), fontSize = 12.sp)
                    Text("${soonest.name} · ${Fmt.inDays(soonest.daysLeft)}", color = Color.White, fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            Box {
                g.subs.take(5).forEachIndexed { i, s ->
                    Box(Modifier.offset(x = (-(g.subs.take(5).size - 1 - i) * 20).dp)
                        .border(2.dp, Color.White.copy(alpha = 0.9f), RoundedCornerShape(8.dp))) {
                        ServiceIcon(s.sub.serviceID, s.name, 30.dp, s.sub.colorHex)
                    }
                }
            }
        }
    }
}

/** Cards stacked like a wallet: each one shows its top strip, the last one shows fully. */
@Composable
fun CardStack(count: Int, peek: Dp, modifier: Modifier = Modifier, card: @Composable (Int) -> Unit) {
    Layout(
        content = { for (i in 0 until count) Box { card(i) } },
        modifier = modifier,
    ) { measurables, constraints ->
        val placeables = measurables.map { it.measure(constraints.copy(minHeight = 0)) }
        val step = peek.roundToPx()
        val h = if (placeables.isEmpty()) 0 else step * (placeables.size - 1) + placeables.last().height
        layout(constraints.maxWidth, h) {
            placeables.forEachIndexed { i, p -> p.place(0, i * step) }
        }
    }
}

// MARK: - Grouped list building blocks (iOS Settings style)

@Composable
fun SectionHeader(text: String, first: Boolean = false) {
    val p = LocalPalette.current
    Text(text, color = p.secondary, fontSize = 13.sp,
        modifier = Modifier.padding(start = 32.dp, end = 32.dp, top = if (first) 12.dp else 26.dp, bottom = 8.dp))
}

@Composable
fun Footnote(text: String) {
    val p = LocalPalette.current
    Text(text, color = p.secondary, fontSize = 13.sp, modifier = Modifier.padding(start = 32.dp, end = 32.dp, top = 7.dp))
}

@Composable
fun Group(content: @Composable () -> Unit) {
    val p = LocalPalette.current
    Column(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.cell)) {
        content()
    }
}

@Composable
fun IconSquare(icon: ImageVector, hex: String) {
    Box(Modifier.size(29.dp).clip(RoundedCornerShape(7.dp)).background(hexColor(hex)), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(18.dp))
    }
}

/** One row: coloured icon, title and whatever sits on the right. */
@Composable
fun SettingRow(
    icon: ImageVector?,
    hex: String,
    title: String,
    first: Boolean = false,
    titleColor: Color? = null,
    onClick: (() -> Unit)? = null,
    trailing: @Composable () -> Unit = {},
) {
    val p = LocalPalette.current
    Row(
        Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(start = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            IconSquare(icon, hex)
            Spacer(Modifier.width(14.dp))
        }
        Column(Modifier.weight(1f)) {
            if (!first) Box(Modifier.fillMaxWidth().height(0.5.dp).background(p.separator))
            Row(Modifier.heightIn(min = 48.dp).padding(end = 16.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(title, color = titleColor ?: p.primary, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f))
                trailing()
            }
        }
    }
}

@Composable
fun Chevron() {
    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = LocalPalette.current.faint, modifier = Modifier.size(22.dp))
}

@Composable
fun ValueText(text: String) {
    Text(text, color = LocalPalette.current.secondary, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
}
