package com.assistantcore.watch.pairing

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.CircularProgressIndicator
import androidx.wear.compose.material3.EdgeButton
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.assistantcore.watch.R

@Composable
fun PairingScreen(viewModel: PairingViewModel) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    LaunchedEffect(viewModel) { viewModel.startIfIdle() }
    val listState = rememberTransformingLazyColumnState()
    val canRetry = state == PairingUiState.Expired || state == PairingUiState.Failed

    ScreenScaffold(
        scrollState = listState,
        edgeButton = {
            if (canRetry) {
                EdgeButton(onClick = viewModel::start) { Text(stringResource(R.string.pair_retry)) }
            }
        },
    ) { contentPadding ->
        TransformingLazyColumn(state = listState, contentPadding = contentPadding) {
            item { ListHeader { Text(stringResource(R.string.pair_title)) } }
            when (val s = state) {
                PairingUiState.Loading -> item { CircularProgressIndicator() }
                is PairingUiState.Code -> {
                    item {
                        Text(
                            s.userCode,
                            style = MaterialTheme.typography.displaySmall,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                    item { Centered(stringResource(R.string.pair_instructions)) }
                    item {
                        Text(
                            stringResource(R.string.pair_time_left, s.secondsLeft / 60, s.secondsLeft % 60),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                PairingUiState.Expired -> item { Centered(stringResource(R.string.pair_expired)) }
                PairingUiState.Failed -> item { Centered(stringResource(R.string.pair_code_failed)) }
            }
        }
    }
}

@Composable
private fun Centered(text: String) {
    Text(
        text,
        modifier = Modifier.fillMaxWidth(),
        textAlign = TextAlign.Center,
        style = MaterialTheme.typography.bodyMedium,
    )
}
