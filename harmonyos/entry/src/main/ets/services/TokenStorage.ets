/**
 * TokenStorage — Persist and retrieve the watch's device credential
 * using HarmonyOS @ohos.data.preferences (key-value store).
 */
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'TokenStorage';
const DOMAIN = 0x0004;
const PREFERENCES_NAME = 'auth_tokens';

// Account tokens older app versions kept; the watch no longer holds any.
const OLD_ACCOUNT_KEYS: string[] = ['access_token', 'refresh_token', 'user_id'];

/** The credential a paired watch gets from /device/pair/token. */
export interface DeviceCredential {
  deviceId: string;
  deviceSecret: string;
  assistantId: string;
}

export class TokenStorage {
  private static store: preferences.Preferences | null = null;

  /** Initialize the preferences store. Must be called once on app start. */
  static async init(context: Context): Promise<void> {
    try {
      TokenStorage.store = await preferences.getPreferences(context, PREFERENCES_NAME);
      for (const key of OLD_ACCOUNT_KEYS) {
        await TokenStorage.store.delete(key);
      }
      await TokenStorage.store.flush();
      hilog.info(DOMAIN, TAG, 'TokenStorage initialized');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init TokenStorage: %{public}s', JSON.stringify(err));
    }
  }

  /** Save the device credential. */
  static async save(credential: DeviceCredential): Promise<void> {
    if (!TokenStorage.store) {
      hilog.error(DOMAIN, TAG, 'TokenStorage not initialized');
      return;
    }
    try {
      await TokenStorage.store.put('device_id', credential.deviceId);
      await TokenStorage.store.put('device_secret', credential.deviceSecret);
      await TokenStorage.store.put('assistant_id', credential.assistantId);
      await TokenStorage.store.flush();
      hilog.info(DOMAIN, TAG, 'Device credential saved');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to save credential: %{public}s', JSON.stringify(err));
    }
  }

  /** Load the saved credential, or null if the watch is not paired. */
  static async load(): Promise<DeviceCredential | null> {
    if (!TokenStorage.store) {
      hilog.error(DOMAIN, TAG, 'TokenStorage not initialized');
      return null;
    }
    try {
      const deviceId = await TokenStorage.store.get('device_id', '') as string;
      const deviceSecret = await TokenStorage.store.get('device_secret', '') as string;
      const assistantId = await TokenStorage.store.get('assistant_id', '') as string;

      if (!deviceId || !deviceSecret) {
        return null;
      }

      const credential: DeviceCredential = { deviceId, deviceSecret, assistantId };
      return credential;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to load credential: %{public}s', JSON.stringify(err));
      return null;
    }
  }

  /** Forget the credential. */
  static async clear(): Promise<void> {
    if (!TokenStorage.store) return;
    try {
      await TokenStorage.store.delete('device_id');
      await TokenStorage.store.delete('device_secret');
      await TokenStorage.store.delete('assistant_id');
      await TokenStorage.store.flush();
      hilog.info(DOMAIN, TAG, 'Device credential cleared');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to clear credential: %{public}s', JSON.stringify(err));
    }
  }
}
