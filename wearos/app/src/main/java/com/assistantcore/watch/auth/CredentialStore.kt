package com.assistantcore.watch.auth

import android.content.Context
import android.util.Log
import androidx.datastore.core.CorruptionException
import androidx.datastore.core.DataStore
import androidx.datastore.core.DataStoreFactory
import androidx.datastore.core.Serializer
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.tink.AeadSerializer
import com.assistantcore.watch.protocol.DeviceCredential
import com.assistantcore.watch.protocol.WireJson
import com.google.crypto.tink.Aead
import com.google.crypto.tink.KeyTemplate
import com.google.crypto.tink.RegistryConfiguration
import com.google.crypto.tink.aead.AeadConfig
import com.google.crypto.tink.aead.PredefinedAeadParameters
import com.google.crypto.tink.integration.android.AndroidKeysetManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.GeneralSecurityException

private const val TAG = "CredentialStore"
private const val FILE = "device_credential.pb"
private const val KEYSET_PREFS = "device_credential_keyset"
private const val KEYSET_NAME = "keyset"
private const val MASTER_KEY_URI = "android-keystore://device_credential_master_key"
private val ASSOCIATED_DATA = FILE.toByteArray()

@Serializable
private data class CredentialFile(val credential: DeviceCredential? = null)

private object CredentialFileSerializer : Serializer<CredentialFile> {
    override val defaultValue = CredentialFile()

    override suspend fun readFrom(input: InputStream): CredentialFile = try {
        WireJson.decodeFromString(input.readBytes().decodeToString())
    } catch (e: SerializationException) {
        throw CorruptionException("Unreadable credential", e)
    }

    override suspend fun writeTo(t: CredentialFile, output: OutputStream) {
        output.write(WireJson.encodeToString(t).encodeToByteArray())
    }
}

/**
 * The device credential, encrypted with a Tink AEAD key that the Android
 * Keystore wraps. If the file can't be decrypted (key lost, file damaged)
 * it is replaced with an empty one and the watch pairs again.
 */
class CredentialStore(context: Context) {
    // Built on first use, off the main thread: it talks to the Keystore.
    private val store: DataStore<CredentialFile> by lazy {
        val file = File(context.filesDir, "datastore/$FILE")
        DataStoreFactory.create(
            serializer = AeadSerializer(keysetAead(context, file), CredentialFileSerializer, ASSOCIATED_DATA),
            corruptionHandler = ReplaceFileCorruptionHandler {
                Log.w(TAG, "Credential unreadable; pairing again", it)
                CredentialFile()
            },
            produceFile = { file },
        )
    }

    /** The saved credential, or null when the watch is not paired. */
    val credential: Flow<DeviceCredential?> =
        flow { emitAll(store.data) }.map { it.credential }.flowOn(Dispatchers.IO)

    suspend fun save(credential: DeviceCredential) {
        withContext(Dispatchers.IO) { store.updateData { CredentialFile(credential) } }
    }

    suspend fun clear() {
        withContext(Dispatchers.IO) { store.updateData { CredentialFile() } }
    }
}

private fun keysetAead(context: Context, file: File): Aead {
    AeadConfig.register()
    val manager = try {
        keysetManager(context)
    } catch (e: GeneralSecurityException) {
        // The Keystore key is gone (e.g. after a factory reset of the lock
        // screen): anything encrypted with it is lost too.
        Log.w(TAG, "Keyset unusable; starting over", e)
        context.deleteSharedPreferences(KEYSET_PREFS)
        file.delete()
        keysetManager(context)
    }
    return manager.keysetHandle.getPrimitive(RegistryConfiguration.get(), Aead::class.java)
}

private fun keysetManager(context: Context): AndroidKeysetManager = AndroidKeysetManager.Builder()
    .withSharedPref(context, KEYSET_NAME, KEYSET_PREFS)
    .withKeyTemplate(KeyTemplate.createFrom(PredefinedAeadParameters.AES256_GCM))
    .withMasterKeyUri(MASTER_KEY_URI)
    .build()
