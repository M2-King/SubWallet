@file:OptIn(ExperimentalMaterial3Api::class)

package app.subwallet.ui

import android.Manifest
import android.app.TimePickerDialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Archive
import androidx.compose.material.icons.rounded.Brush
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.CurrencyExchange
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.subwallet.core.Aggregate
import app.subwallet.core.AppUpdate
import app.subwallet.core.Fmt
import app.subwallet.core.Rates
import app.subwallet.core.Reminders
import app.subwallet.core.ServerClient
import app.subwallet.core.ServerConfig
import app.subwallet.core.Sub
import app.subwallet.core.SubCategory
import app.subwallet.core.SubInfo
import app.subwallet.core.SyncEngine
import app.subwallet.core.t
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

private enum class Page { REMINDERS, APPEARANCE, CURRENCY, SYNC, DATA }

@Composable
fun SettingsScreen(all: List<Sub>, infos: List<SubInfo>, main: String, pad: PaddingValues) {
    val p = LocalPalette.current
    var page by rememberSaveable { mutableStateOf<Page?>(null) }
    BackHandler(enabled = page != null) { page = null }
    AnimatedContent(
        targetState = page,
        transitionSpec = {
            if (targetState != null) slideInHorizontally { it } togetherWith slideOutHorizontally { -it / 3 }
            else slideInHorizontally { -it / 3 } togetherWith slideOutHorizontally { it }
        },
        label = "settings",
    ) { current ->
        Column(
            Modifier.fillMaxSize().background(p.grouped).verticalScroll(rememberScrollState()).statusBarsPadding()
                .padding(bottom = pad.calculateBottomPadding() + 24.dp),
        ) {
            when (current) {
                null -> Overview(all, infos, main) { page = it }
                else -> {
                    PageBar(when (current) {
                        Page.REMINDERS -> t("Reminders", "提醒")
                        Page.APPEARANCE -> t("Appearance", "外观")
                        Page.CURRENCY -> t("Currency", "货币")
                        Page.SYNC -> t("Sync", "同步")
                        Page.DATA -> t("Data & Backup", "数据与备份")
                    }) { page = null }
                    when (current) {
                        Page.REMINDERS -> RemindersPage(infos)
                        Page.APPEARANCE -> AppearancePage()
                        Page.CURRENCY -> CurrencyPage()
                        Page.SYNC -> SyncPage()
                        Page.DATA -> DataPage(all)
                    }
                }
            }
        }
    }
}

@Composable
private fun PageBar(title: String, onBack: () -> Unit) {
    val p = LocalPalette.current
    Row(Modifier.fillMaxWidth().height(52.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, t("Back", "返回"), tint = p.accent) }
        Text(title, color = p.primary, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun Overview(all: List<Sub>, infos: List<SubInfo>, main: String, open: (Page) -> Unit) {
    val app = app()
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    val notificationsOn by app.prefs.notificationsOn.collectAsState()
    val remind by app.prefs.defaultRemind.collectAsState()
    val minutes by app.prefs.remindMinutes.collectAsState()
    val appearance by app.prefs.appearance.collectAsState()
    val server by app.sync.server.collectAsState()
    val update by app.update.state.collectAsState()

    Text(t("Settings", "设置"), color = p.primary, fontSize = 34.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.padding(start = 20.dp, top = 18.dp))

    // summary card
    Column(
        Modifier.padding(horizontal = 16.dp).padding(top = 14.dp).fillMaxWidth().height(150.dp).clip(RoundedCornerShape(20.dp))
            .background(Brush.verticalGradient(listOf(Color(0xFF2E3A58), Color(0xFF1F2A44)))).padding(20.dp),
    ) {
        Text("SubWallet", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        Text(if (infos.size == 1) t("1 active subscription", "1 项订阅进行中") else t("${infos.size} active subscriptions", "${infos.size} 项订阅进行中"),
            color = Color.White.copy(alpha = 0.78f), fontSize = 13.sp)
        Spacer(Modifier.weight(1f))
        Text(t("This month", "本月合计"), color = Color.White.copy(alpha = 0.78f), fontSize = 13.sp)
        Text(Fmt.money(Aggregate.totalMonthly(infos), main), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
    }

    (update as? AppUpdate.State.Available)?.info?.let { info ->
        SectionHeader(t("Update", "更新"))
        UpdateCard(info)
    }

    SectionHeader(t("General", "通用"))
    Group {
        SettingRow(Icons.Rounded.Notifications, "#E0352B", t("Reminders", "提醒"), first = true, onClick = { open(Page.REMINDERS) }) {
            ValueText(if (notificationsOn) "${Fmt.remind(remind)} · ${Fmt.time(minutes)}" else t("Off", "关闭")); Chevron()
        }
        SettingRow(Icons.Rounded.Brush, "#5856D6", t("Appearance", "外观"), onClick = { open(Page.APPEARANCE) }) {
            ValueText(when (appearance) { "light" -> t("Light", "浅色"); "dark" -> t("Dark", "深色"); else -> t("Auto", "自动") }); Chevron()
        }
        SettingRow(Icons.Rounded.CurrencyExchange, "#248A3D", t("Currency", "货币"), onClick = { open(Page.CURRENCY) }) {
            ValueText(main); Chevron()
        }
    }

    SectionHeader(t("Sync & Data", "同步与数据"))
    Group {
        SettingRow(Icons.Rounded.Sync, "#0A84FF", t("Sync", "同步"), first = true, onClick = { open(Page.SYNC) }) {
            ValueText(if (server != null) t("Server", "服务器") else t("Off", "关闭")); Chevron()
        }
        SettingRow(Icons.Rounded.Archive, "#6E6E73", t("Data & Backup", "数据与备份"), onClick = { open(Page.DATA) }) {
            ValueText(Fmt.subscriptions(all.count { !it.isArchived })); Chevron()
        }
    }

    SectionHeader(t("About", "关于"))
    Group {
        SettingRow(Icons.Rounded.Info, "#8E8E93", t("Version", "版本"), first = true,
            onClick = { scope.launch { app.update.check(force = true) } }) {
            if (update is AppUpdate.State.Checking) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            val status = when (val u = update) {
                is AppUpdate.State.UpToDate -> " · " + t("Up to date", "已是最新")
                is AppUpdate.State.Available -> " · " + t("Build ${u.info.build} available", "第 ${u.info.build} 版可更新")
                else -> ""
            }
            ValueText("${app.update.currentVersion} (${app.update.currentBuild})$status")
        }
    }
    val failed = update as? AppUpdate.State.Failed
    Footnote(if (failed != null) t("Couldn’t check for updates: ${failed.message}", "检查更新失败：${failed.message}")
    else t("SubWallet checks GitHub for a newer build when it opens. Tap Version to check now.", "SubWallet 每次打开时会去 GitHub 检查新版本，点“版本”可以立即检查。"))
}

@Composable
private fun UpdateCard(info: AppUpdate.Info) {
    val app = app()
    val p = LocalPalette.current
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val downloading by app.update.downloading.collectAsState()
    Group {
        Column(Modifier.padding(16.dp)) {
            Text(t("Build ${info.build} is available", "第 ${info.build} 版可以更新"), color = p.primary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            info.notes.take(6).forEach { Text("• $it", color = p.secondary, fontSize = 14.sp) }
        }
        SettingRow(Icons.Rounded.Download, "#0A84FF", t("Download & Install", "下载并安装"), titleColor = p.accent, onClick = {
            if (!downloading) scope.launch { app.update.downloadAndInstall(info)?.let { toast(ctx, it) } }
        }) { if (downloading) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) }
    }
    Footnote(t("The new version installs over this one. Your subscriptions and settings stay.", "新版本会覆盖安装，订阅和设置都会保留。"))
}

fun toast(ctx: Context, text: String) = Toast.makeText(ctx, text, Toast.LENGTH_LONG).show()

// MARK: - Reminders

@Composable
private fun RemindersPage(infos: List<SubInfo>) {
    val app = app()
    val p = LocalPalette.current
    val ctx = LocalContext.current
    val on by app.prefs.notificationsOn.collectAsState()
    val remind by app.prefs.defaultRemind.collectAsState()
    val minutes by app.prefs.remindMinutes.collectAsState()
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        app.prefs.setNotificationsOn(granted)
        if (!granted) toast(ctx, t("Allow notifications for SubWallet in Settings to get renewal reminders.", "请在系统设置中允许 SubWallet 发送通知，才能收到续费提醒。"))
    }

    // preview of the next reminder
    val s = infos.sortedBy { it.daysLeft }.let { l -> l.firstOrNull { it.daysLeft >= maxOf(0, remind) } ?: l.firstOrNull() }
    if (s != null && on) {
        SectionHeader(t("Preview", "预览"), first = true)
        Row(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(p.cell).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            ServiceIcon(s.sub.serviceID, s.name, 38.dp, s.sub.colorHex)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(Reminders.title(s.name, maxOf(0, remind)), color = p.primary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(Reminders.body(Fmt.money(s.sub.price, s.sub.currency), s.next), color = p.secondary, fontSize = 14.sp)
            }
        }
    }

    SectionHeader(t("Reminders", "提醒"), first = s == null || !on)
    Group {
        SettingRow(Icons.Rounded.Notifications, "#E0352B", t("Notifications", "通知"), first = true) {
            Switch(on, onCheckedChange = { v ->
                if (v && Build.VERSION.SDK_INT >= 33 && !Reminders.hasPermission(ctx)) permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                else app.prefs.setNotificationsOn(v)
            }, colors = SwitchDefaults.colors(checkedTrackColor = Color(0xFF34C759)))
        }
        SettingRow(Icons.Rounded.Schedule, "#E07A00", t("Remind Me", "提前提醒")) {
            Picker(remind, listOf(0, 1, 3, 7), { Fmt.remind(it) }) { app.prefs.setDefaultRemind(it) }
        }
        SettingRow(Icons.Rounded.Schedule, "#E07A00", t("Reminder Time", "提醒时间"), onClick = {
            TimePickerDialog(ctx, { _, h, m -> app.prefs.setRemindMinutes(h * 60 + m) }, minutes / 60, minutes % 60, true).show()
        }) { Text(Fmt.time(minutes), color = p.accent, fontSize = 17.sp) }
    }
    Footnote(t("New subscriptions use this reminder. You can change it for each subscription when you edit it.", "新添加的订阅默认使用这个提醒，每个订阅也可以在编辑时单独修改。"))
}

// MARK: - Appearance

@Composable
private fun AppearancePage() {
    val app = app()
    val appearance by app.prefs.appearance.collectAsState()
    SectionHeader(t("Appearance", "外观"), first = true)
    Group {
        val options = listOf("system" to t("Auto", "自动"), "light" to t("Light", "浅色"), "dark" to t("Dark", "深色"))
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(12.dp)) {
            options.forEachIndexed { i, (key, label) ->
                SegmentedButton(selected = appearance == key, onClick = { app.prefs.setAppearance(key) },
                    shape = SegmentedButtonDefaults.itemShape(i, options.size)) { Text(label) }
            }
        }
    }
    Footnote(t("SubWallet follows your phone’s language.", "SubWallet 跟随手机的系统语言。"))
}

// MARK: - Currency

@Composable
private fun CurrencyPage() {
    val app = app()
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    val main by app.prefs.mainCurrency.collectAsState()
    val loading by app.rates.loading.collectAsState()
    val updated by app.rates.updatedAt.collectAsState()
    app.rates.rates.collectAsState().value

    SectionHeader(t("Exchange Rates", "汇率"), first = true)
    Group {
        SettingRow(Icons.Rounded.CurrencyExchange, "#0A66E0", t("Exchange Rates", "汇率"), first = true,
            onClick = { scope.launch { app.rates.refresh(force = true) } }) {
            if (loading) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            ValueText(when {
                loading -> t("Updating…", "正在更新…")
                updated == null -> t("Offline rates", "离线汇率")
                else -> t("Updated ", "更新于 ") + DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(updated!!))
            })
        }
        val picks = listOf("USD", "EUR", "GBP", "CNY", "JPY", "MYR").filter { it != main }.take(4)
        Column(Modifier.padding(start = 59.dp, end = 16.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            picks.forEach { code ->
                val v = app.rates.convert(1.0, code, main)
                val s = if (v < 0.1) String.format("%.4f", v) else String.format("%.2f", v)
                Text("1 $code = ${Fmt.symbol(main).trim()}$s", color = p.secondary, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
            }
        }
    }
    SectionHeader(t("Main Currency", "主货币"))
    Group {
        Rates.SUPPORTED.forEachIndexed { i, code ->
            SettingRow(null, "", "$code · ${Fmt.currencyName(code)}", first = i == 0, onClick = { app.prefs.setMainCurrency(code) }) {
                RadioButton(selected = code == main, onClick = { app.prefs.setMainCurrency(code) },
                    colors = RadioButtonDefaults.colors(selectedColor = p.accent))
            }
        }
    }
    Footnote(t("Totals and stats are shown in the main currency, converted with live exchange rates.", "总额和统计都按主货币显示，使用实时汇率换算。"))
}

// MARK: - Sync

@Composable
private fun SyncPage() {
    val app = app()
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    val server by app.sync.server.collectAsState()
    val state by app.sync.state.collectAsState()
    var editing by remember { mutableStateOf(false) }

    SectionHeader(t("Your Server", "自己的服务器"), first = true)
    Group {
        SettingRow(Icons.Rounded.Dns, "#5856D6", t("Your Server", "自己的服务器"), first = true) {
            if (state.syncing) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            ValueText(server?.let { (Uri.parse(it.baseURL).host ?: "") + " · " + SyncEngine.peerStatus(state.peers) } ?: t("Off", "关闭"))
        }
        if (server != null) {
            SettingRow(Icons.Rounded.Sync, "#248A3D", t("Sync Now", "立即同步"), titleColor = p.accent,
                onClick = { scope.launch { app.sync.sync() } })
            SettingRow(Icons.Rounded.Key, "#FF9F0A", t("Address, Token & Key", "地址、令牌和密钥"), onClick = { editing = true }) { Chevron() }
            SettingRow(Icons.Rounded.Cloud, "#8E8E93", t("Disconnect Server", "断开服务器"), titleColor = p.danger,
                onClick = { app.sync.setServer(null) })
        } else {
            SettingRow(Icons.Rounded.Dns, "#5856D6", t("Connect Your Server…", "连接自己的服务器…"), titleColor = p.accent,
                onClick = { editing = true })
        }
    }
    Footnote(when {
        server == null -> t("Sync with your iPhone, iPad and other Android devices through your own cloud server. Run the small SubWallet sync server on it, then connect here on each device with the same encryption key.",
            "通过自己的云服务器，在 iPhone、iPad 和其他安卓设备之间同步。在服务器上运行 SubWallet 同步服务，然后在每台设备上用同一个加密密钥连接。")
        state.lastError != null -> state.lastError!!
        state.lastSync != null -> t("Syncs when SubWallet opens, after every change and every 30 seconds while it’s open. Data is end-to-end encrypted with your key.",
            "在打开 SubWallet 时、每次修改后，以及打开期间每 30 秒同步一次。数据用你的密钥端到端加密。")
        else -> t("Data is end-to-end encrypted with your key.", "数据用你的密钥端到端加密。")
    })

    SectionHeader(t("Wi‑Fi Sync", "Wi‑Fi 同步"))
    Group {
        SettingRow(Icons.Rounded.Wifi, "#34C759", t("Wi‑Fi Sync", "Wi‑Fi 同步"), first = true) { ValueText(t("Coming soon", "即将推出")) }
    }

    if (editing) ServerDialog(server, onDismiss = { editing = false }) { cfg ->
        app.sync.setServer(cfg)
        editing = false
        scope.launch { app.sync.sync() }
    }
}

@Composable
private fun ServerDialog(existing: ServerConfig?, onDismiss: () -> Unit, onSave: (ServerConfig) -> Unit) {
    val ctx = LocalContext.current
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    var address by remember { mutableStateOf(existing?.baseURL ?: "") }
    var token by remember { mutableStateOf(existing?.token ?: "") }
    var key by remember { mutableStateOf(existing?.key ?: "") }
    var testing by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(t("Your Server", "自己的服务器")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(address, { address = it }, label = { Text(t("Address", "地址")) }, placeholder = { Text("http://1.2.3.4:8787") },
                    singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Uri))
                OutlinedTextField(token, { token = it }, label = { Text(t("Access token", "访问令牌")) }, singleLine = true)
                OutlinedTextField(key, { key = it }, label = { Text(t("Encryption key", "加密密钥")) },
                    placeholder = { Text("SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX") })
                Row {
                    TextButton(onClick = { key = ServerConfig.newKey() }) { Text(t("Create New Key", "生成新密钥")) }
                    TextButton(onClick = {
                        val cm = ctx.getSystemService(ClipboardManager::class.java)
                        cm.setPrimaryClip(ClipData.newPlainText("SubWallet key", ServerConfig.normalizeKey(key) ?: key))
                        toast(ctx, t("Copied", "已拷贝"))
                    }, enabled = key.isNotEmpty()) { Text(t("Copy Key", "拷贝密钥")) }
                }
                Text(t("Use the same key on all your devices (including iPhone and iPad). Without it the data can’t be recovered.",
                    "所有设备（包括 iPhone 和 iPad）都要用同一个密钥。丢了密钥数据就无法恢复。"), color = p.secondary, fontSize = 13.sp)
                if (error != null) Text(error!!, color = p.danger, fontSize = 13.sp)
            }
        },
        confirmButton = {
            TextButton(enabled = !testing && address.isNotBlank() && token.isNotBlank() && key.isNotBlank(), onClick = {
                val url = ServerConfig.normalizeURL(address)
                val k = ServerConfig.normalizeKey(key)
                when {
                    url == null -> error = t("Enter the server address, like http://1.2.3.4:8787.", "请输入服务器地址，例如 http://1.2.3.4:8787。")
                    k == null -> error = t("The encryption key should look like SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.", "加密密钥的格式应该是 SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX。")
                    else -> {
                        val cfg = ServerConfig(url, token.trim(), k)
                        testing = true
                        error = null
                        scope.launch {
                            val problem = ServerClient.test(cfg)
                            testing = false
                            if (problem != null) error = problem else onSave(cfg)
                        }
                    }
                }
            }) { if (testing) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Text(t("Test & Connect", "测试并连接")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(t("Cancel", "取消")) } },
    )
}

// MARK: - Data

@Composable
private fun DataPage(all: List<Sub>) {
    val app = app()
    val p = LocalPalette.current
    val ctx = LocalContext.current
    val archived = all.filter { it.isArchived }
    var showArchived by remember { mutableStateOf(false) }
    val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri != null) runCatching {
            ctx.contentResolver.openOutputStream(uri)?.use { it.write(app.store.backupJSON().toByteArray()) }
            toast(ctx, t("Backup saved.", "备份已保存。"))
        }.onFailure { toast(ctx, it.localizedMessage ?: it.toString()) }
    }
    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) runCatching {
            val text = ctx.contentResolver.openInputStream(uri)!!.bufferedReader().readText()
            val n = app.store.restore(text)
            toast(ctx, if (n == 1) t("Imported 1 subscription.", "已导入 1 项订阅。") else t("Imported $n subscriptions.", "已导入 $n 项订阅。"))
        }.onFailure { toast(ctx, t("This file is not a SubWallet backup.", "这不是 SubWallet 的备份文件。")) }
    }

    SectionHeader(t("Subscriptions", "订阅"), first = true)
    Group {
        SettingRow(null, "", t("Active", "使用中"), first = true) { ValueText("${all.size - archived.size}") }
        SettingRow(null, "", t("Archived", "已归档"), onClick = { showArchived = !showArchived }) {
            ValueText("${archived.size}"); Chevron()
        }
        SettingRow(null, "", t("Categories", "分类")) { ValueText("${SubCategory.entries.size}") }
    }
    if (showArchived && archived.isNotEmpty()) {
        SectionHeader(t("Archived", "已归档"))
        Group {
            archived.forEachIndexed { i, s ->
                Row(Modifier.padding(start = 16.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    ServiceIcon(s.serviceID, s.name, 30.dp, s.colorHex)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        if (i > 0) Box(Modifier.fillMaxWidth().height(0.5.dp).background(p.separator))
                        Row(Modifier.padding(end = 8.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(s.name, color = p.primary, fontSize = 16.sp, modifier = Modifier.weight(1f))
                            TextButton(onClick = { app.store.upsert(s.copy(isArchived = false)) }) { Text(t("Restore", "恢复"), color = p.accent) }
                            TextButton(onClick = { app.store.delete(s.id) }) { Text(t("Delete", "删除"), color = p.danger) }
                        }
                    }
                }
            }
        }
    }

    SectionHeader(t("Backup", "备份"))
    Group {
        SettingRow(Icons.Rounded.Upload, "#248A3D", t("Export Backup (JSON)", "导出备份（JSON）"), first = true, titleColor = p.accent,
            onClick = { exporter.launch("SubWallet-${java.time.LocalDate.now()}.json") })
        SettingRow(Icons.Rounded.Download, "#5856D6", t("Import Backup", "导入备份"), titleColor = p.accent,
            onClick = { importer.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) })
    }
    Footnote(t("Backups are JSON files that work with the iPhone and iPad version too.", "备份是 JSON 文件，iPhone 和 iPad 版也能导入。"))
}

@Suppress("unused")
private fun openUrl(ctx: Context, url: String) = ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))

@Suppress("unused")
private val linkIcon = Icons.Rounded.Link
