package app.subwallet.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Wallet
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import app.subwallet.core.AppUpdate
import app.subwallet.core.SubCategory
import app.subwallet.core.SubInfo
import app.subwallet.core.t
import kotlinx.coroutines.launch

/** Opens the add / edit screen. */
data class EditorRequest(val category: SubCategory? = null, val editing: String? = null, val nonce: Long = System.nanoTime())

@Composable
fun Root() {
    val app = app()
    val appearance by app.prefs.appearance.collectAsState()
    val dark = when (appearance) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }
    SWTheme(dark) {
        val p = LocalPalette.current
        var tab by rememberSaveable { mutableIntStateOf(0) }
        var editor by remember { mutableStateOf<EditorRequest?>(null) }
        val subs by app.store.subs.collectAsState()
        val rates by app.rates.rates.collectAsState()
        val main by app.prefs.mainCurrency.collectAsState()
        val infos = remember(subs, rates, main) {
            subs.filter { !it.isArchived }.map { SubInfo.of(it, app.rates, main) }
        }

        Box(Modifier.fillMaxSize()) {
            Scaffold(
                containerColor = if (tab == 0) p.wallet else p.grouped,
                bottomBar = {
                    NavigationBar(containerColor = p.cell) {
                        val items = listOf(
                            Triple(t("Wallet", "卡包"), Icons.Rounded.Wallet, 0),
                            Triple(t("Stats", "统计"), Icons.Rounded.BarChart, 1),
                            Triple(t("Settings", "设置"), Icons.Rounded.Tune, 2),
                        )
                        for ((label, icon, i) in items) {
                            NavigationBarItem(
                                selected = tab == i,
                                onClick = { tab = i },
                                icon = { Icon(icon, null) },
                                label = { Text(label) },
                                colors = NavigationBarItemDefaults.colors(selectedIconColor = p.accent, selectedTextColor = p.accent,
                                    indicatorColor = p.fill),
                            )
                        }
                    }
                },
            ) { pad: PaddingValues ->
                Crossfade(targetState = tab, label = "tab") { current ->
                    when (current) {
                        0 -> WalletScreen(infos, main, pad,
                            onAdd = { cat -> editor = EditorRequest(category = cat) },
                            onEdit = { id -> editor = EditorRequest(editing = id) })
                        1 -> StatsScreen(infos, main, pad)
                        else -> SettingsScreen(subs, infos, main, pad)
                    }
                }
            }

            AnimatedVisibility(
                visible = editor != null,
                enter = slideInVertically { it } + fadeIn(),
                exit = slideOutVertically { it } + fadeOut(),
            ) {
                val req = editor
                if (req != null) EditorScreen(req, onClose = { editor = null })
            }
        }

        UpdatePrompt { tab = 2 }
    }
}

/** Offers a newer build once per build number. */
@Composable
private fun UpdatePrompt(onView: () -> Unit) {
    val app = app()
    val state by app.update.state.collectAsState()
    val info = (state as? AppUpdate.State.Available)?.info
    var dismissed by remember { mutableIntStateOf(app.prefs.sp.getInt("update.dismissedBuild", 0)) }
    if (info != null && info.build > dismissed) {
        fun dismiss() {
            app.prefs.sp.edit().putInt("update.dismissedBuild", info.build).apply()
            dismissed = info.build
        }
        AlertDialog(
            onDismissRequest = { dismiss() },
            title = { Text(t("Update Available", "有新版本")) },
            text = {
                Text(t("SubWallet build ${info.build} is available.", "SubWallet 第 ${info.build} 版可以更新了。") + "\n\n" +
                    info.notes.take(4).joinToString("\n") { "• $it" })
            },
            confirmButton = { TextButton(onClick = { dismiss(); onView() }) { Text(t("View", "查看")) } },
            dismissButton = { TextButton(onClick = { dismiss() }) { Text(t("Later", "稍后")) } },
        )
    }
}
