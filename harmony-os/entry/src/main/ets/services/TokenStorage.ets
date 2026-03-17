/**
 * TokenStorage — Persist and retrieve authentication tokens
 * using HarmonyOS @ohos.data.preferences (key-value store).
 */
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'TokenStorage';
const DOMAIN = 0x0004;
const PREFERENCES_NAME = 'auth_tokens';

/** Token data structure. */
export interface AuthTokens {
  accessToken: string;
  refreshToken: string;
  userId: string;
  assistantId: string;
  deviceId: string;
}

export class TokenStorage {
  private static store: preferences.Preferences | null = null;

  /** Initialize the preferences store. Must be called once on app start. */
  static async init(context: Context): Promise<void> {
    try {
      TokenStorage.store = await preferences.getPreferences(context, PREFERENCES_NAME);
      hilog.info(DOMAIN, TAG, 'TokenStorage initialized');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init TokenStorage: %{public}s', JSON.stringify(err));
    }
  }

  /** Save authentication tokens. */
  static async saveTokens(tokens: AuthTokens): Promise<void> {
    if (!TokenStorage.store) {
      hilog.error(DOMAIN, TAG, 'TokenStorage not initialized');
      return;
    }
    try {
      await TokenStorage.store.put('access_token', tokens.accessToken);
      await TokenStorage.store.put('refresh_token', tokens.refreshToken);
      await TokenStorage.store.put('user_id', tokens.userId);
      await TokenStorage.store.put('assistant_id', tokens.assistantId);
      await TokenStorage.store.put('device_id', tokens.deviceId);
      await TokenStorage.store.flush();
      hilog.info(DOMAIN, TAG, 'Tokens saved successfully');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to save tokens: %{public}s', JSON.stringify(err));
    }
  }

  /** Load saved tokens, or null if not found. */
  static async loadTokens(): Promise<AuthTokens | null> {
    if (!TokenStorage.store) {
      hilog.error(DOMAIN, TAG, 'TokenStorage not initialized');
      return null;
    }
    try {
      const accessToken = await TokenStorage.store.get('access_token', '') as string;
      const refreshToken = await TokenStorage.store.get('refresh_token', '') as string;
      const userId = await TokenStorage.store.get('user_id', '') as string;
      const assistantId = await TokenStorage.store.get('assistant_id', '') as string;
      const deviceId = await TokenStorage.store.get('device_id', '') as string;

      if (!accessToken || !refreshToken) {
        return null;
      }

      return { accessToken, refreshToken, userId, assistantId, deviceId };
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to load tokens: %{public}s', JSON.stringify(err));
      return null;
    }
  }

  /** Check if authenticated tokens exist. */
  static async isLoggedIn(): Promise<boolean> {
    const tokens = await TokenStorage.loadTokens();
    return tokens !== null;
  }

  /** Clear all stored tokens (full logout, removes device_id too). */
  static async clearTokens(): Promise<void> {
    if (!TokenStorage.store) return;
    try {
      await TokenStorage.store.delete('access_token');
      await TokenStorage.store.delete('refresh_token');
      await TokenStorage.store.delete('user_id');
      await TokenStorage.store.delete('assistant_id');
      await TokenStorage.store.delete('device_id');
      await TokenStorage.store.flush();
      hilog.info(DOMAIN, TAG, 'Tokens cleared');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to clear tokens: %{public}s', JSON.stringify(err));
    }
  }

  /** Clear auth credentials but keep device_id for re-pair dedup. */
  static async clearAuthOnly(): Promise<void> {
    if (!TokenStorage.store) return;
    try {
      await TokenStorage.store.delete('access_token');
      await TokenStorage.store.delete('refresh_token');
      await TokenStorage.store.delete('user_id');
      await TokenStorage.store.delete('assistant_id');
      await TokenStorage.store.flush();
      hilog.info(DOMAIN, TAG, 'Auth tokens cleared (device_id preserved)');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to clear auth tokens: %{public}s', JSON.stringify(err));
    }
  }

  /** Load just the device_id (even when not logged in). */
  static async getDeviceId(): Promise<string> {
    if (!TokenStorage.store) return '';
    try {
      return await TokenStorage.store.get('device_id', '') as string;
    } catch (err) {
      return '';
    }
  }
}
