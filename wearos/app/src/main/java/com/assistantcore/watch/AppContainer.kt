package com.assistantcore.watch

import android.app.Application
import android.content.Context
import com.assistantcore.watch.audio.AudioSession
import com.assistantcore.watch.auth.CredentialStore
import com.assistantcore.watch.net.ApiClient
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/** The app's long-lived objects, wired by hand. */
class AppContainer(val context: Context) {
    // Pings find a socket the phone's Bluetooth proxy dropped without closing it;
    // OkHttp has no read timeout once a WebSocket is open.
    val http = OkHttpClient.Builder().pingInterval(15, TimeUnit.SECONDS).build()
    val api = ApiClient(BuildConfig.BASE_URL, http)
    val credentials = CredentialStore(context)
    val audio = AudioSession(context)
}

class WatchApp : Application() {
    val container by lazy { AppContainer(this) }
}
