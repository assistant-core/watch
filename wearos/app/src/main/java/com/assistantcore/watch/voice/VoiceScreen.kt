package com.assistantcore.watch.voice

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.EdgeButton
import androidx.wear.compose.material3.EdgeButtonSize
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.OutlinedButton
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.assistantcore.watch.R

@Composable
fun VoiceScreen(viewModel: VoiceViewModel) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val askMic = rememberLauncherForActivityResult(RequestPermission()) { granted ->
        if (granted) viewModel.onTap() else viewModel.onMicDenied()
    }
    val onTap = {
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        if (state.phase == Phase.Idle && !granted) askMic.launch(Manifest.permission.RECORD_AUDIO) else viewModel.onTap()
    }

    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { viewModel.onStop() }
    KeepScreenOn(state.phase != Phase.Idle)

    val listState = rememberTransformingLazyColumnState()
    ScreenScaffold(
        scrollState = listState,
        edgeButton = {
            EdgeButton(onClick = onTap, buttonSize = EdgeButtonSize.Medium) {
                val (icon, label) = when (state.phase) {
                    Phase.Idle -> R.drawable.ic_mic to R.string.action_talk
                    Phase.Listening -> R.drawable.ic_send to R.string.action_done
                    else -> R.drawable.ic_stop to R.string.action_stop
                }
                Icon(painterResource(icon), contentDescription = stringResource(label))
            }
        },
    ) { contentPadding ->
        TransformingLazyColumn(state = listState, contentPadding = contentPadding) {
            item { ListHeader { Text(stringResource(state.phase.label)) } }
            state.notice?.let { notice ->
                item { Centered(stringResource(notice), MaterialTheme.colorScheme.error) }
            }
            if (state.heard.isNotEmpty()) {
                item { Centered(state.heard, MaterialTheme.colorScheme.onSurfaceVariant) }
            }
            if (state.reply.isNotEmpty()) {
                item { Centered(state.reply, MaterialTheme.colorScheme.onSurface) }
            }
            if (state.phase == Phase.Idle) {
                item { ForgetButton(viewModel::forget) }
            }
        }
    }
}

private val Phase.label: Int
    get() = when (this) {
        Phase.Idle -> R.string.status_idle
        Phase.Connecting -> R.string.status_connecting
        Phase.Listening -> R.string.status_listening
        Phase.Thinking -> R.string.status_thinking
        Phase.Speaking -> R.string.status_speaking
    }

/** Two taps, so a stray touch doesn't unpair the watch. */
@Composable
private fun ForgetButton(onForget: () -> Unit) {
    var confirming by remember { mutableStateOf(false) }
    OutlinedButton(
        onClick = { if (confirming) onForget() else confirming = true },
        modifier = Modifier.fillMaxWidth(),
        label = {
            Text(
                stringResource(if (confirming) R.string.forget_confirm else R.string.forget_watch),
                color = if (confirming) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
    )
}

@Composable
private fun Centered(text: String, color: androidx.compose.ui.graphics.Color) {
    Text(
        text,
        modifier = Modifier.fillMaxWidth(),
        textAlign = TextAlign.Center,
        color = color,
        style = MaterialTheme.typography.bodyMedium,
    )
}

/** Only while a turn runs: the screen timing out would stop the activity and end it. */
@Composable
private fun KeepScreenOn(on: Boolean) {
    val view = LocalView.current
    DisposableEffect(on) {
        view.keepScreenOn = on
        onDispose { view.keepScreenOn = false }
    }
}
