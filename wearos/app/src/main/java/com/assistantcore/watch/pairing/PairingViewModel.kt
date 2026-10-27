package com.assistantcore.watch.pairing

import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.assistantcore.watch.AppContainer
import com.assistantcore.watch.BuildConfig
import com.assistantcore.watch.protocol.PairInitRequest
import com.assistantcore.watch.protocol.PairTokenResult
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

sealed interface PairingUiState {
    data object Loading : PairingUiState
    data class Code(val userCode: String, val secondsLeft: Int) : PairingUiState
    data object Expired : PairingUiState
    data object Failed : PairingUiState
}

/**
 * Shows a code the owner enters in the web app, then polls for the device
 * credential (RFC 8628). Saving it moves the app to the voice screen.
 */
class PairingViewModel(private val container: AppContainer) : ViewModel() {
    private val _state = MutableStateFlow<PairingUiState>(PairingUiState.Loading)
    val state: StateFlow<PairingUiState> = _state.asStateFlow()

    private var job: Job? = null

    /** Start pairing unless it is already running (the screen shows again after a forget). */
    fun startIfIdle() {
        if (job?.isActive != true) start()
    }

    fun start() {
        job?.cancel()
        job = viewModelScope.launch {
            _state.value = PairingUiState.Loading
            val code = container.api.pairInit(deviceInfo())
            if (code == null) {
                _state.value = PairingUiState.Failed
                return@launch
            }
            val deadline = SystemClock.elapsedRealtime() + code.expiresIn * 1000L
            fun secondsLeft() = ((deadline - SystemClock.elapsedRealtime()) / 1000).toInt().coerceAtLeast(0)

            val countdown = launch {
                while (true) {
                    _state.value = PairingUiState.Code(code.userCode, secondsLeft())
                    delay(1000)
                }
            }
            val interval = code.interval.coerceAtLeast(1) * 1000L
            while (true) {
                // The last request goes out as the code expires, in case it was
                // entered between two polls.
                val wait = minOf(interval, deadline - SystemClock.elapsedRealtime()).coerceAtLeast(0)
                val last = wait < interval
                delay(wait)
                when (val result = container.api.pairToken(code.deviceCode)) {
                    is PairTokenResult.Paired -> {
                        countdown.cancel()
                        container.credentials.save(result.credential)
                        return@launch
                    }
                    PairTokenResult.Expired -> break
                    PairTokenResult.Pending -> if (last) break
                }
            }
            countdown.cancel()
            _state.value = PairingUiState.Expired
        }
    }

    private fun deviceInfo(): PairInitRequest {
        val name = Settings.Global.getString(container.context.contentResolver, Settings.Global.DEVICE_NAME)
        return PairInitRequest(
            board = Build.MODEL,
            alias = name ?: "${Build.MANUFACTURER} ${Build.MODEL}",
            appVersion = BuildConfig.VERSION_NAME,
            osVersion = "Android ${Build.VERSION.RELEASE}",
        )
    }
}
