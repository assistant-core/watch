package com.assistantcore.watch.protocol

import kotlinx.serialization.json.Json

/**
 * JSON for the wire. Defaults are encoded so a field such as `output_format`
 * is never dropped; nulls are left out.
 */
val WireJson = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = false
}
