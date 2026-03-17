/**
 * PairingService — HTTP client for the watch pairing API.
 *
 * Endpoints:
 *   POST /device/pair/init   → { code, expires_in }
 *   GET  /device/pair/poll/X → { status, access_token?, ... }
 *   POST /device/token/refresh → { access_token, refresh_token }
 */
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ServerConfig } from '../config/VoiceConfig';

const TAG = 'PairingService';
const DOMAIN = 0x0005;

/** Response from POST /device/pair/init. */
export interface PairingInitResult {
  code: string;
  expires_in: number;
}

/** Response from GET /device/pair/poll/{code}. */
export interface PairingPollResult {
  status: string;  // "pending" | "paired" | "expired"
  access_token: string;
  refresh_token: string;
  user_id: string;
  assistant_id: string;
  device_id: string;
}

/** Response from POST /device/token/refresh. */
export interface TokenRefreshResult {
  access_token: string;
  refresh_token: string;
  token_type: string;
}

export class PairingService {
  /**
   * Initialize a new pairing session.
   * Returns a code to display on the watch screen.
   * Optionally sends device_id for re-pair deduplication.
   */
  static async initPairing(
    deviceId?: string,
    board?: string,
    alias?: string,
    appVersion?: string,
    osVersion?: string,
  ): Promise<PairingInitResult | null> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}/device/pair/init`;

      const body: Record<string, string> = {};
      if (deviceId) {
        body['device_id'] = deviceId;
      }
      if (board) {
        body['board'] = board;
      }
      if (alias) {
        body['alias'] = alias;
      }
      if (appVersion) {
        body['app_version'] = appVersion;
      }
      if (osVersion) {
        body['os_version'] = osVersion;
      }

      const response = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
        },
        extraData: JSON.stringify(body),
        connectTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
        readTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
      });
      httpRequest.destroy();

      if (response.responseCode === 200) {
        const data = JSON.parse(response.result as string) as PairingInitResult;
        hilog.info(DOMAIN, TAG, 'Pairing initiated: code=%{public}s, expires=%{public}d',
          data.code, data.expires_in);
        return data;
      }

      hilog.error(DOMAIN, TAG, 'initPairing failed: HTTP %{public}d', response.responseCode);
      return null;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'initPairing error: %{public}s', JSON.stringify(err));
      return null;
    }
  }

  /**
   * Poll the server for pairing status.
   * Returns tokens when status = "paired".
   */
  static async pollPairing(code: string): Promise<PairingPollResult | null> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}/device/pair/poll/${code}`;

      const response = await httpRequest.request(url, {
        method: http.RequestMethod.GET,
        header: {
          'Content-Type': 'application/json',
        },
        connectTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
        readTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
      });
      httpRequest.destroy();

      if (response.responseCode === 200) {
        return JSON.parse(response.result as string) as PairingPollResult;
      }

      hilog.error(DOMAIN, TAG, 'pollPairing failed: HTTP %{public}d', response.responseCode);
      return null;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'pollPairing error: %{public}s', JSON.stringify(err));
      return null;
    }
  }

  /**
   * Refresh an expired JWT using the refresh token.
   */
  static async refreshToken(refreshToken: string): Promise<TokenRefreshResult | null> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}/device/pair/refresh`;

      const response = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
        },
        extraData: JSON.stringify({ refresh_token: refreshToken }),
        connectTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
        readTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
      });
      httpRequest.destroy();

      if (response.responseCode === 200) {
        return JSON.parse(response.result as string) as TokenRefreshResult;
      }

      hilog.error(DOMAIN, TAG, 'refreshToken failed: HTTP %{public}d', response.responseCode);
      return null;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'refreshToken error: %{public}s', JSON.stringify(err));
      return null;
    }
  }
}
