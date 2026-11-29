@file:OptIn(ExperimentalMaterial3Api::class)

package app.subwallet.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Wallet
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.subwallet.core.Aggregate
import app.subwallet.core.Billing
import app.subwallet.core.Fmt
import app.subwallet.core.SubCategory
import app.subwallet.core.SubInfo
import app.subwallet.core.t

@Composable
fun WalletScreen(
    infos: List<SubInfo>,
    mainCurrency: String,
    pad: PaddingValues,
    onAdd: (SubCategory?) -> Unit,
    onEdit: (String) -> Unit,
) {
    val p = LocalPalette.current
    val app = app()
    val groups = remember(infos) { Aggregate.ranked(infos) }
    var route by rememberSaveable { mutableStateOf<String?>(null) }
    var selected by remember { mutableStateOf<String?>(null) }
    val group = groups.firstOrNull { it.category.raw == route }
    if (route != null && group == null) route = null

    BackHandler(enabled = route != null) { route = null }

    Box(Modifier.fillMaxSize().background(p.wallet).padding(bottom = pad.calculateBottomPadding())) {
        AnimatedContent(
            targetState = route,
            transitionSpec = { (fadeIn() + slideInVertically { it / 12 }) togetherWith fadeOut() },
            label = "route",
        ) { r ->
            val g = groups.firstOrNull { it.category.raw == r }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().padding(bottom = 96.dp)) {
                if (g == null) {
                    Column(Modifier.padding(horizontal = 20.dp).padding(top = 18.dp)) {
                        Text("SubWallet", color = p.primary, fontSize = 34.sp, fontWeight = FontWeight.Bold)
                        Spacer(Modifier.height(8.dp))
                        Text(t("This month", "本月合计"), color = p.secondary, fontSize = 15.sp)
                        Text(Fmt.money(Aggregate.totalMonthly(infos), mainCurrency), color = p.primary, fontSize = 40.sp,
                            fontWeight = FontWeight.Bold)
                        Text("${Fmt.subscriptions(infos.size)} · " +
                            t("${Fmt.money(Aggregate.totalYearly(infos), mainCurrency)} a year", "每年 ${Fmt.money(Aggregate.totalYearly(infos), mainCurrency)}"),
                            color = p.secondary, fontSize = 15.sp)
                    }
                    Spacer(Modifier.height(22.dp))
                    if (groups.isEmpty()) {
                        EmptyWallet(onAdd = { onAdd(null) }, onSample = { app.store.insertSamples(app.catalog) })
                    } else {
                        CardStack(groups.size, 66.dp, Modifier.padding(horizontal = 16.dp)) { i ->
                            CategoryCard(groups[i], mainCurrency, Modifier.clip(RoundedCornerShape(18.dp)).clickable { route = groups[i].category.raw })
                        }
                    }
                } else {
                    Row(Modifier.padding(horizontal = 8.dp).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = { route = null }) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, t("Back", "返回"), tint = p.primary) }
                        Column(Modifier.weight(1f)) {
                            Text(g.category.title, color = p.primary, fontSize = 28.sp, fontWeight = FontWeight.Bold)
                            Text("${Fmt.subscriptions(g.subs.size)} · ${Fmt.money(g.monthly, mainCurrency)} ${t("/ mo", "/ 月")}",
                                color = p.secondary, fontSize = 15.sp)
                        }
                    }
                    Spacer(Modifier.height(18.dp))
                    CardStack(g.subs.size, 66.dp, Modifier.padding(horizontal = 16.dp)) { i ->
                        SubscriptionCard(g.subs[i], mainCurrency, Modifier.clip(RoundedCornerShape(18.dp)).clickable { selected = g.subs[i].id })
                    }
                }
            }
        }

        FloatingActionButton(
            onClick = { onAdd(group?.category) },
            containerColor = p.accent,
            contentColor = Color.White,
            shape = CircleShape,
            modifier = Modifier.align(Alignment.BottomEnd).padding(20.dp),
        ) { Icon(Icons.Rounded.Add, t("Add Subscription", "添加订阅")) }
    }

    val sel = infos.firstOrNull { it.id == selected }
    if (sel != null) {
        DetailSheet(sel, mainCurrency, onDismiss = { selected = null }, onEdit = { selected = null; onEdit(sel.id) })
    }
}

@Composable
private fun EmptyWallet(onAdd: () -> Unit, onSample: () -> Unit) {
    val p = LocalPalette.current
    Column(Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 40.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Rounded.Wallet, null, tint = p.secondary, modifier = Modifier.size(48.dp))
        Text(t("No subscriptions yet", "还没有订阅"), color = p.primary, fontSize = 22.sp, fontWeight = FontWeight.SemiBold)
        Text(t("Add the services you pay for and SubWallet keeps track of every renewal.", "添加你付费的服务，SubWallet 会帮你记住每一次续费。"),
            color = p.secondary, fontSize = 15.sp, textAlign = TextAlign.Center)
        Button(onClick = onAdd, colors = ButtonDefaults.buttonColors(containerColor = p.accent)) {
            Text(t("Add Subscription", "添加订阅"), fontWeight = FontWeight.SemiBold)
        }
        TextButton(onClick = onSample) { Text(t("Try with sample data", "先用示例数据看看"), color = p.accent) }
    }
}

/** Rows and actions for an opened subscription. */
@Composable
private fun DetailSheet(s: SubInfo, mainCurrency: String, onDismiss: () -> Unit, onEdit: () -> Unit) {
    val p = LocalPalette.current
    val app = app()
    var confirmDelete by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = p.grouped) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            SubscriptionCard(s, mainCurrency, Modifier.padding(horizontal = 16.dp))
            Spacer(Modifier.height(16.dp))
            Group {
                SettingRow(null, "", t("Due date", "到期日"), first = true) { ValueText(Fmt.long(s.next)) }
                SettingRow(null, "", t("Started", "本期开始")) { ValueText(Fmt.long(s.previous)) }
                SettingRow(null, "", t("Then", "之后")) {
                    ValueText(Billing.upcoming(s.sub.anchor, s.sub.cycle, 3).drop(1).joinToString(" · ") { Fmt.short(it) })
                }
                val amount = if (s.sub.currency == mainCurrency) "${Fmt.money(s.sub.price, s.sub.currency)} ${s.sub.cycle.per}"
                else "${Fmt.money(s.sub.price, s.sub.currency)} ≈ ${Fmt.money(s.mainPrice, mainCurrency)}"
                SettingRow(null, "", t("Amount", "金额")) { ValueText(amount) }
                SettingRow(null, "", t("This cycle", "本周期")) {
                    LinearProgressIndicator(progress = { s.progress }, modifier = Modifier.width(80.dp), color = p.accent,
                        trackColor = p.fill, drawStopIndicator = {})
                    ValueText(t("Day ${s.elapsed} of ${s.cycleLength}", "第 ${s.elapsed} / ${s.cycleLength} 天"))
                }
                SettingRow(null, "", t("Payment", "支付方式")) { ValueText(s.sub.paymentMethod.ifEmpty { "—" }) }
                SettingRow(null, "", t("Reminder", "提醒")) { ValueText(Fmt.remind(s.sub.remindDays)) }
                SettingRow(null, "", t("Paid so far", "累计支付")) {
                    ValueText(if (s.chargesSoFar > 0) Fmt.money(s.chargesSoFar * s.sub.price, s.sub.currency) else "—")
                }
                if (s.sub.notes.isNotEmpty()) SettingRow(null, "", t("Notes", "备注")) { ValueText(s.sub.notes) }
            }
            Spacer(Modifier.height(16.dp))
            Group {
                SettingRow(null, "", t("Edit", "编辑"), first = true, titleColor = p.accent, onClick = onEdit)
                SettingRow(null, "", t("Archive", "归档"), titleColor = p.accent, onClick = {
                    app.store.upsert(s.sub.copy(isArchived = true))
                    onDismiss()
                })
                SettingRow(null, "", t("Delete Subscription", "删除订阅"), titleColor = p.danger, onClick = { confirmDelete = true })
            }
        }
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(t("Delete this subscription?", "删除这个订阅？")) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    app.store.delete(s.id)
                    onDismiss()
                }) { Text(t("Delete", "删除"), color = p.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(t("Cancel", "取消")) } },
        )
    }
}
