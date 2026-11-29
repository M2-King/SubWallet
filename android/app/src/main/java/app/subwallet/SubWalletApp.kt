package app.subwallet

import android.app.Application
import app.subwallet.core.AppUpdate
import app.subwallet.core.Catalog
import app.subwallet.core.Prefs
import app.subwallet.core.Rates
import app.subwallet.core.Reminders
import app.subwallet.core.SubStore
import app.subwallet.core.SyncEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.launch

/** Holds the app's long-lived services. */
class SubWalletApp : Application() {
    lateinit var prefs: Prefs
    lateinit var store: SubStore
    lateinit var rates: Rates
    lateinit var catalog: Catalog
    lateinit var sync: SyncEngine
    lateinit var update: AppUpdate
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    @OptIn(FlowPreview::class)
    override fun onCreate() {
        super.onCreate()
        prefs = Prefs(this)
        store = SubStore(this)
        rates = Rates(this)
        catalog = Catalog(this)
        sync = SyncEngine(this, store, prefs)
        update = AppUpdate(this)
        Reminders.ensureChannel(this)

        // keep reminders in step with the data and the reminder settings
        scope.launch {
            combine(store.subs, prefs.notificationsOn, prefs.remindMinutes) { subs, _, _ -> subs }
                .debounce(800)
                .collect { Reminders.reschedule(this@SubWalletApp, it, prefs) }
        }
        // push local changes to the server shortly after they happen
        scope.launch {
            store.edits.debounce(1500).collect { sync.sync() }
        }
    }
}
