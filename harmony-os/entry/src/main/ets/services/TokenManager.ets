/**
 * TokenManager — Centralized JWT lifecycle manager for the watch.
 *
 * Two refresh mechanisms:
 *  1. Proactive timer:  schedules refresh ~5 min before JWT expiry.
 *  2. Reactive fallback: 401 intercept retries after on-demand refresh.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { buffer } from '@kit.ArkTS';
import { TokenStorage, AuthTokens } from './TokenStorage';
import { PairingService } from './PairingService';
import { AuthConfig } from '../config/VoiceConfig';

const TAG = 'TokenManager';
const DOMAIN = 0x0009;

/** How many ms before expiry to trigger proactive refresh. */
const REFRESH_BUFFER_MS = 5 * 60 * 1000; // 5 minutes

export class TokenManager {
  private static refreshTimerId: number = -1;

  // ── JWT parsing ──────────────────────────────────────────

  /**
   * Decode the `exp` claim from a JWT (seconds since epoch).
   * Returns null if the token is malformed.
   */
  static getTokenExpiryMs(jwt: string): number | null {
    try {
      const parts = jwt.split('.');
      if (parts.length !== 3) {
        return null;
      }

      // Base64url → Base64
      let payload = parts[1];
      payload = payload.replace(/-/g, '+').replace(/_/g, '/');
      while (payload.length % 4 !== 0) {
        payload += '=';
      }

      // Decode using ArkTS buffer API (atob is not available)
      const decoded = buffer.from(payload, 'base64').toString('utf-8');
      const claims = JSON.parse(decoded) as Record<string, number>;

      if (typeof claims['exp'] === 'number') {
        return claims['exp'] * 1000; // convert to ms
      }
      return null;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to parse JWT exp: %{public}s', JSON.stringify(err));
      return null;
    }
  }

  // ── Proactive refresh ────────────────────────────────────

  /**
   * Schedule a token refresh before the current JWT expires.
   * Call after loading credentials or after a successful refresh.
   */
  static scheduleRefresh(): void {
    TokenManager.cancelRefresh();

    const expiryMs = TokenManager.getTokenExpiryMs(AuthConfig.JWT_TOKEN);
    if (expiryMs === null) {
      hilog.warn(DOMAIN, TAG, 'Cannot schedule refresh: unable to parse JWT expiry');
      return;
    }

    const now = Date.now();
    const refreshAt = expiryMs - REFRESH_BUFFER_MS;
    const delay = refreshAt - now;

    if (delay <= 0) {
      // Token already near expiry — refresh immediately
      hilog.info(DOMAIN, TAG, 'Token near expiry, refreshing immediately');
      TokenManager.doRefresh();
      return;
    }

    hilog.info(
      DOMAIN, TAG,
      'Scheduled token refresh in %{public}d ms (token expires in %{public}d ms)',
      delay,
      expiryMs - now,
    );

    TokenManager.refreshTimerId = setTimeout(async () => {
      await TokenManager.doRefresh();
    }, delay);
  }

  /**
   * Cancel any pending refresh timer.
   */
  static cancelRefresh(): void {
    if (TokenManager.refreshTimerId !== -1) {
      clearTimeout(TokenManager.refreshTimerId);
      TokenManager.refreshTimerId = -1;
    }
  }

  // ── Core refresh logic ───────────────────────────────────

  /**
   * Perform a token refresh and update storage + in-memory cache.
   * Returns true on success, false on failure.
   *
   * On failure (revoked refresh token), redirects to PairingPage.
   */
  static async doRefresh(): Promise<boolean> {
    const tokens = await TokenStorage.loadTokens();
    if (!tokens || !tokens.refreshToken) {
      hilog.error(DOMAIN, TAG, 'No refresh token available');
      await TokenManager.logout();
      return false;
    }

    hilog.info(DOMAIN, TAG, 'Refreshing JWT...');
    const result = await PairingService.refreshToken(tokens.refreshToken);

    if (result) {
      // Update in-memory
      AuthConfig.JWT_TOKEN = result.access_token;

      // Update persistent storage (preserve deviceId and other fields)
      const updatedTokens: AuthTokens = {
        accessToken: result.access_token,
        refreshToken: result.refresh_token,
        userId: tokens.userId,
        assistantId: tokens.assistantId,
        deviceId: tokens.deviceId,
      };
      await TokenStorage.saveTokens(updatedTokens);

      hilog.info(DOMAIN, TAG, 'JWT refreshed successfully');

      // Schedule next refresh
      TokenManager.scheduleRefresh();
      return true;
    }

    // Refresh failed — token revoked or server error
    hilog.error(DOMAIN, TAG, 'JWT refresh failed — logging out');
    await TokenManager.logout();
    return false;
  }

  // ── Helpers ──────────────────────────────────────────────

  /**
   * Clear all auth state and redirect to pairing.
   * Single source of truth for logout — call this instead of inline logic.
   */
  static async logout(): Promise<void> {
    TokenManager.cancelRefresh();
    await TokenStorage.clearAuthOnly();
    AuthConfig.JWT_TOKEN = '';
    AuthConfig.USER_ID = '';
    AuthConfig.ASSISTANT_ID = '';
    AuthConfig.DEVICE_ID = '';
    try {
      router.replaceUrl({ url: 'pages/PairingPage' });
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Router navigation failed: %{public}s', JSON.stringify(e));
    }
  }
}
