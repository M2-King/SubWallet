package app.subwallet

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import app.subwallet.ui.Root
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private var loop: Job? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { Root() }
    }

    override fun onResume() {
        super.onResume()
        val app = application as SubWalletApp
        // pull the other devices' changes when the app comes to the front, then every 30 seconds
        loop?.cancel()
        loop = app.scope.launch {
            launch { app.rates.refresh() }
            launch { app.update.check() }
            while (isActive) {
                app.sync.sync()
                delay(30_000)
            }
        }
    }

    override fun onPause() {
        loop?.cancel()
        loop = null
        super.onPause()
    }
}
