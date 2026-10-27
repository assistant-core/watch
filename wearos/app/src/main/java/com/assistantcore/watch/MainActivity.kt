package com.assistantcore.watch

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.MaterialTheme
import com.assistantcore.watch.pairing.PairingScreen
import com.assistantcore.watch.pairing.PairingViewModel
import com.assistantcore.watch.protocol.DeviceCredential
import com.assistantcore.watch.voice.VoiceScreen
import com.assistantcore.watch.voice.VoiceViewModel
import kotlinx.coroutines.flow.map

/** Not loaded yet, so neither screen flashes on start. */
private sealed interface Paired {
    data object Unknown : Paired
    data class Known(val credential: DeviceCredential?) : Paired
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val container = (application as WatchApp).container
        val paired = container.credentials.credential.map { Paired.Known(it) }
        setContent {
            MaterialTheme {
                AppScaffold {
                    val state by paired.collectAsStateWithLifecycle(Paired.Unknown)
                    App(state, container)
                }
            }
        }
    }
}

@Composable
private fun App(state: Paired, container: AppContainer) {
    when (state) {
        Paired.Unknown -> Unit
        is Paired.Known -> if (state.credential == null) {
            PairingScreen(viewModel(key = "pairing") { PairingViewModel(container) })
        } else {
            VoiceScreen(viewModel { VoiceViewModel(container) })
        }
    }
}
