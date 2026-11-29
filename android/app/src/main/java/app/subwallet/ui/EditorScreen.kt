@file:OptIn(ExperimentalMaterial3Api::class)

package app.subwallet.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.subwallet.core.Billing
import app.subwallet.core.BillingCycle
import app.subwallet.core.Fmt
import app.subwallet.core.Hex
import app.subwallet.core.Rates
import app.subwallet.core.ServiceItem
import app.subwallet.core.Sub
import app.subwallet.core.SubCategory
import app.subwallet.core.SubInfo
import app.subwallet.core.t
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

private data class Draft(
    val name: String = "",
    val serviceID: String = "",
    val priceText: String = "",
    val currency: String = "USD",
    val cycle: BillingCycle = BillingCycle.MONTH,
    /** The next due date the user enters; stored as a real billing date. */
    val due: LocalDate = BillingCycle.MONTH.step(Billing.today(), 1),
    val dueTouched: Boolean = false,
    val category: SubCategory = SubCategory.ENT,
    val colorHex: String = "#1F1F21",
    val payment: String = "",
    val remind: Int = 1,
    val notes: String = "",
) {
    val price: Double? get() = priceText.replace(',', '.').trim().toDoubleOrNull()?.takeIf { it >= 0 }
    val valid: Boolean get() = name.isNotBlank() && price != null
}

@Composable
fun EditorScreen(req: EditorRequest, onClose: () -> Unit) {
    val app = app()
    val p = LocalPalette.current
    val existing = remember(req) { req.editing?.let { app.store.get(it) } }
    var searching by remember(req) { mutableStateOf(existing == null) }
    val loadedDue = remember(req) { existing?.let { Billing.next(it.anchor, it.cycle) } }
    var draft by remember(req) {
        mutableStateOf(
            if (existing != null) Draft(
                name = existing.name, serviceID = existing.serviceID, priceText = Fmt.priceString(existing.price),
                currency = existing.currency, cycle = existing.cycle, due = loadedDue!!, dueTouched = true,
                category = existing.category, colorHex = existing.colorHex, payment = existing.paymentMethod,
                remind = existing.remindDays, notes = existing.notes,
            ) else Draft(
                currency = app.prefs.mainCurrency.value, remind = app.prefs.defaultRemind.value,
                category = req.category ?: SubCategory.ENT,
            )
        )
    }
    var query by remember(req) { mutableStateOf("") }

    BackHandler { if (!searching && existing == null) searching = true else onClose() }

    fun pick(it: ServiceItem) {
        draft = draft.copy(name = it.displayName, serviceID = it.id, colorHex = it.cardHex,
            category = req.category ?: it.category)
        searching = false
    }

    fun previewAnchor(): LocalDate =
        if (existing != null && draft.due == loadedDue && draft.cycle == existing.cycle) existing.anchor else draft.due

    fun save() {
        val price = draft.price ?: return
        val name = draft.name.trim()
        if (existing != null) {
            app.store.upsert(existing.copy(
                name = name, serviceID = draft.serviceID, price = price, currency = draft.currency, cycle = draft.cycle,
                // keep the original billing history unless the due date or the cycle changed
                anchor = previewAnchor(), category = draft.category, colorHex = draft.colorHex,
                paymentMethod = draft.payment, remindDays = draft.remind, notes = draft.notes,
            ))
        } else {
            app.store.upsert(Sub(
                name = name, serviceID = draft.serviceID, price = price, currency = draft.currency, cycle = draft.cycle,
                anchor = draft.due, category = draft.category, colorHex = draft.colorHex, paymentMethod = draft.payment,
                remindDays = draft.remind, notes = draft.notes,
            ))
        }
        onClose()
    }

    Surface(Modifier.fillMaxSize(), color = p.grouped) {
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding()) {
            // top bar
            Row(Modifier.fillMaxWidth().height(52.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { if (!searching && existing == null) searching = true else onClose() }) {
                    Text(if (!searching && existing == null) t("Back", "返回") else t("Cancel", "取消"), color = p.accent, fontSize = 17.sp)
                }
                Text(
                    when {
                        existing != null -> t("Edit Subscription", "编辑订阅")
                        searching -> t("Add Subscription", "添加订阅")
                        else -> t("New Subscription", "新订阅")
                    },
                    color = p.primary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                )
                TextButton(onClick = { save() }, enabled = !searching && draft.valid) {
                    Text(if (existing != null) t("Save", "保存") else t("Add", "添加"),
                        color = if (!searching && draft.valid) p.accent else Color.Transparent, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            if (searching) {
                SearchPane(query, { query = it }, onPick = { pick(it) }, onCustom = {
                    draft = draft.copy(name = query.trim(), serviceID = "")
                    searching = false
                })
            } else {
                FormPane(draft, { draft = it }, previewAnchor())
            }
        }
    }
}

@Composable
private fun SearchPane(query: String, onQuery: (String) -> Unit, onPick: (ServiceItem) -> Unit, onCustom: () -> Unit) {
    val app = app()
    val p = LocalPalette.current
    val catalog = app.catalog
    val q = query.trim()
    val results = remember(q) { catalog.search(q) }
    val all = remember { catalog.items.sortedBy { it.displayName.lowercase() } }
    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Row(
                Modifier.padding(horizontal = 16.dp).padding(top = 4.dp).fillMaxWidth().height(42.dp)
                    .clip(RoundedCornerShape(12.dp)).background(p.fill).padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.Search, null, tint = p.secondary, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) Text(t("Search ${catalog.items.size} apps and platforms", "搜索 ${catalog.items.size} 个应用和平台"),
                        color = p.secondary, fontSize = 17.sp)
                    BasicTextField(query, onQuery, singleLine = true, textStyle = TextStyle(color = p.primary, fontSize = 17.sp),
                        cursorBrush = SolidColor(p.accent), modifier = Modifier.fillMaxWidth())
                }
                if (query.isNotEmpty()) Icon(Icons.Rounded.Close, t("Clear", "清除"), tint = p.secondary,
                    modifier = Modifier.size(20.dp).clickable { onQuery("") })
            }
            Spacer(Modifier.height(14.dp))
            Group {
                SettingRow(Icons.Rounded.Add, "#0A84FF", if (q.isEmpty()) t("Custom subscription", "自定义订阅") else t("Add “$q” as custom", "将“$q”添加为自定义订阅"),
                    first = true, titleColor = p.accent, onClick = onCustom)
            }
        }
        if (q.isEmpty()) {
            item {
                SectionHeader(t("Popular", "热门"))
                Group {
                    val pop = catalog.popular
                    Column(Modifier.padding(vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        pop.chunked(4).forEach { row ->
                            Row(Modifier.fillMaxWidth()) {
                                row.forEach { it ->
                                    Column(Modifier.weight(1f).clickable { onPick(it) }, horizontalAlignment = Alignment.CenterHorizontally) {
                                        ServiceIcon(it.id, it.displayName, 54.dp)
                                        Spacer(Modifier.height(6.dp))
                                        Text(it.displayName, color = p.primary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.padding(horizontal = 4.dp))
                                    }
                                }
                                repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
                            }
                        }
                    }
                }
                SectionHeader(t("All services", "全部服务"))
            }
            items(all, key = { it.id }) { ServiceRow(it, all.firstOrNull() == it, onPick) }
        } else if (results.isEmpty()) {
            item { Footnote(t("No match for “$q”. Add it as a custom subscription.", "没有找到“$q”，可以添加为自定义订阅。")) }
        } else {
            item { SectionHeader(t("Results", "搜索结果")) }
            items(results.take(80), key = { it.id }) { ServiceRow(it, results.firstOrNull() == it, onPick) }
        }
        item { Spacer(Modifier.height(30.dp)) }
    }
}

@Composable
private fun ServiceRow(it: ServiceItem, first: Boolean, onPick: (ServiceItem) -> Unit) {
    val p = LocalPalette.current
    Row(
        Modifier.padding(horizontal = 16.dp).fillMaxWidth().background(p.cell).clickable { onPick(it) }.padding(start = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ServiceIcon(it.id, it.displayName, 34.dp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            if (!first) Box(Modifier.fillMaxWidth().height(0.5.dp).background(p.separator))
            Row(Modifier.heightIn(min = 54.dp).padding(end = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(it.displayName, color = p.primary, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (it.otherName != it.displayName) Text(it.otherName, color = p.secondary, fontSize = 13.sp, maxLines = 1)
                }
                Text(it.category.title, color = p.secondary, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun FormPane(draft: Draft, onChange: (Draft) -> Unit, anchor: LocalDate) {
    val app = app()
    val p = LocalPalette.current
    val main = app.prefs.mainCurrency.value
    var pickingDate by remember { mutableStateOf(false) }
    val preview = SubInfo.of(
        Sub(name = draft.name.ifBlank { t("Subscription name", "订阅名称") }, serviceID = draft.serviceID, price = draft.price ?: 0.0,
            currency = draft.currency, cycle = draft.cycle, anchor = anchor, category = draft.category, colorHex = draft.colorHex),
        app.rates, main,
    )
    val dates = Billing.upcoming(anchor, draft.cycle, 4)

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 40.dp)) {
        SubscriptionCard(preview, main, Modifier.padding(horizontal = 28.dp, vertical = 8.dp))

        Spacer(Modifier.height(10.dp))
        Group {
            FieldRow(t("Name", "名称"), draft.name, { onChange(draft.copy(name = it)) }, first = true)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) {
                    FieldRow(t("Price", "价格"), draft.priceText, { onChange(draft.copy(priceText = it)) }, keyboard = KeyboardType.Decimal)
                }
                Picker(draft.currency, Rates.SUPPORTED, { "$it · ${Fmt.symbol(it).trim()}" }) { onChange(draft.copy(currency = it)) }
            }
            LabeledRow(t("Billing cycle", "扣费周期")) {
                Picker(draft.cycle, BillingCycle.entries.toList(), { it.title }) { c ->
                    // an untouched default follows the cycle: one period from today
                    onChange(if (draft.dueTouched) draft.copy(cycle = c) else draft.copy(cycle = c, due = c.step(Billing.today(), 1)))
                }
            }
            LabeledRow(t("Due date", "到期日"), onClick = { pickingDate = true }) {
                Text(Fmt.long(draft.due), color = p.accent, fontSize = 17.sp)
            }
            val next = dates.firstOrNull()
            if (next != null && next != draft.due) {
                LabeledRow(t("Next charge", "下次扣费")) {
                    ValueText("${Fmt.long(next)} · ${Fmt.inDays(Billing.days(Billing.today(), next))}")
                }
            }
            LabeledRow(t("Started", "本期开始")) { ValueText(Fmt.long(Billing.previous(anchor, draft.cycle))) }
            LabeledRow(t("Then", "之后")) { ValueText(dates.drop(1).joinToString(" · ") { Fmt.short(it) }) }
        }
        Footnote(t("Enter the next due date. SubWallet works out when this period started and keeps every later due date going automatically.",
            "填写下一次到期日。SubWallet 会自动算出本期是哪天开始的，之后每一期的到期日也会一直自动往后排。"))

        SectionHeader(t("Category", "分类"))
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SubCategory.entries.forEach { c ->
                val on = draft.category == c
                Row(
                    Modifier.clip(CircleShape).background(if (on) hexColor(c.cardHex) else p.fill)
                        .clickable { onChange(draft.copy(category = c)) }.padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(c.icon, null, tint = if (on) Color.White else p.primary, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(c.title, color = if (on) Color.White else p.primary, fontSize = 15.sp, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal)
                }
            }
        }

        SectionHeader(t("Card color", "卡片颜色"))
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val brand = app.catalog.item(draft.serviceID)?.cardHex
            (listOfNotNull(brand) + Hex.swatches).distinct().forEach { hex ->
                val on = draft.colorHex.equals(hex, ignoreCase = true)
                Box(
                    Modifier.size(38.dp).clip(CircleShape)
                        .border(2.5.dp, if (on) p.accent else Color.Transparent, CircleShape)
                        .padding(4.dp).clip(CircleShape).background(hexColor(hex))
                        .border(0.5.dp, if (hex == Hex.PAPER) p.faint else Color.Transparent, CircleShape)
                        .clickable { onChange(draft.copy(colorHex = hex)) },
                )
            }
        }

        Spacer(Modifier.height(22.dp))
        Group {
            FieldRow(t("Payment method", "支付方式"), draft.payment, { onChange(draft.copy(payment = it)) }, first = true,
                placeholder = t("e.g. Visa •• 4242", "例如 Visa •• 4242"))
            LabeledRow(t("Reminder", "提醒")) {
                Picker(draft.remind, listOf(-1, 0, 1, 3, 7), { Fmt.remind(it) }) { onChange(draft.copy(remind = it)) }
            }
            FieldRow(t("Notes", "备注"), draft.notes, { onChange(draft.copy(notes = it)) }, singleLine = false)
        }
    }

    if (pickingDate) {
        val state = rememberDatePickerState(initialSelectedDateMillis = draft.due.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli())
        DatePickerDialog(
            onDismissRequest = { pickingDate = false },
            confirmButton = {
                TextButton(onClick = {
                    state.selectedDateMillis?.let {
                        onChange(draft.copy(due = Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate(), dueTouched = true))
                    }
                    pickingDate = false
                }) { Text(t("Done", "完成")) }
            },
            dismissButton = { TextButton(onClick = { pickingDate = false }) { Text(t("Cancel", "取消")) } },
        ) { DatePicker(state = state) }
    }
}

/** A text field laid out as a grouped-list row. */
@Composable
fun FieldRow(
    label: String,
    value: String,
    onChange: (String) -> Unit,
    first: Boolean = false,
    keyboard: KeyboardType = KeyboardType.Text,
    singleLine: Boolean = true,
    placeholder: String? = null,
) {
    val p = LocalPalette.current
    Column(Modifier.padding(start = 16.dp)) {
        if (!first) Box(Modifier.fillMaxWidth().height(0.5.dp).background(p.separator))
        Box(Modifier.heightIn(min = 48.dp).padding(end = 16.dp, top = 12.dp, bottom = 12.dp), contentAlignment = Alignment.CenterStart) {
            if (value.isEmpty()) Text(placeholder ?: label, color = p.faint, fontSize = 17.sp)
            BasicTextField(value, onChange, singleLine = singleLine, textStyle = TextStyle(color = p.primary, fontSize = 17.sp),
                cursorBrush = SolidColor(p.accent), keyboardOptions = KeyboardOptions(keyboardType = keyboard),
                modifier = Modifier.fillMaxWidth())
        }
    }
}

/** A label on the left and a control on the right. */
@Composable
fun LabeledRow(label: String, onClick: (() -> Unit)? = null, trailing: @Composable () -> Unit) {
    SettingRow(null, "", label, onClick = onClick, trailing = trailing)
}

/** A compact menu picker showing the current value. */
@Composable
fun <T> Picker(value: T, options: List<T>, title: (T) -> String, onPick: (T) -> Unit) {
    val p = LocalPalette.current
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.clip(RoundedCornerShape(8.dp)).clickable { open = true }.padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(title(value), color = p.accent, fontSize = 17.sp, maxLines = 1)
            Icon(Icons.Rounded.UnfoldMore, null, tint = p.accent, modifier = Modifier.size(18.dp))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { o ->
                DropdownMenuItem(text = { Text(title(o)) }, onClick = { open = false; onPick(o) })
            }
        }
    }
}
