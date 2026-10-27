/**
 * PairingService — HTTP client for the watch pairing API (RFC 8628).
 *
 * Endpoints:
 *   POST /device/pair/init  → { device_code, user_code, expires_in, interval }
 *   POST /device/pair/token → { device_id, device_secret, assistant_id }
 *                             or 400 { error: authorization_pending | expired_token }
 *
 * The watch keeps device_code to itself and shows user_code, which its owner
 * enters in the web app (Settings → Devices). It never gets an account token.
 */
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { ServerConfig, AuthConfig } from '../config/VoiceConfig';
import { TokenStorage } from './TokenStorage';

const TAG = 'PairingService';
const DOMAIN = 0x0005;

/** Response from POST /device/pair/init. */
export interface PairingInitResult {
  device_code: string;
  user_code: string;
  expires_in: number;
  interval: number;
}

/** Body of a successful POST /device/pair/token. */
interface PairingTokenBody {
  device_id: string;
  device_secret: string;
  assistant_id: string;
}

/** Body of a 400 from POST /device/pair/token. */
interface PairingTokenError {
  error: string;
}

/** Outcome of one POST /device/pair/token. */
export interface PairingTokenResult {
  status: string;  // "paired" | "pending" | "expired"
  deviceId: string;
  deviceSecret: string;
  assistantId: string;
}

function tokenResult(status: string): PairingTokenResult {
  const result: PairingTokenResult = {
    status: status,
    deviceId: '',
    deviceSecret: '',
    assistantId: '',
  };
  return result;
}

/** Read one /device/pair/token response (docs/voice/watch.md). */
export function parseTokenResponse(responseCode: number, body: string): PairingTokenResult {
  if (responseCode === 200) {
    const data = JSON.parse(body) as PairingTokenBody;
    const result = tokenResult('paired');
    result.deviceId = data.device_id;
    result.deviceSecret = data.device_secret;
    result.assistantId = data.assistant_id;
    return result;
  }
  if (responseCode === 400) {
    const data = JSON.parse(body) as PairingTokenError;
    return tokenResult(data.error === 'authorization_pending' ? 'pending' : 'expired');
  }
  return tokenResult('pending');
}

export class PairingService {
  /**
   * Start pairing. Returns the code to show and the secret device_code.
   */
  static async initPairing(
    board?: string,
    alias?: string,
    appVersion?: string,
    osVersion?: string,
  ): Promise<PairingInitResult | null> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}/device/pair/init`;

      const body: Record<string, string> = {};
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
        hilog.info(DOMAIN, TAG, 'Pairing initiated: expires=%{public}d', data.expires_in);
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
   * Ask for the device credential. "pending" until the owner enters the code;
   * the credential is handed out once, after which the code is "expired".
   * Network errors and rate limits count as "pending": the caller keeps asking
   * until its countdown ends.
   */
  static async requestToken(deviceCode: string): Promise<PairingTokenResult> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}/device/pair/token`;
      const body: Record<string, string> = {};
      body['device_code'] = deviceCode;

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

      if (response.responseCode !== 200 && response.responseCode !== 400) {
        hilog.warn(DOMAIN, TAG, 'requestToken: HTTP %{public}d', response.responseCode);
      }
      return parseTokenResponse(response.responseCode, response.result as string);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'requestToken error: %{public}s', JSON.stringify(err));
      return tokenResult('pending');
    }
  }

  /**
   * Forget the device credential and go back to pairing.
   * The old device stays in the owner's list until they remove it.
   */
  static async unpair(): Promise<void> {
    await TokenStorage.clear();
    AuthConfig.DEVICE_ID = '';
    AuthConfig.DEVICE_SECRET = '';
    AuthConfig.ASSISTANT_ID = '';
    try {
      router.replaceUrl({ url: 'pages/PairingPage' });
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Router navigation failed: %{public}s', JSON.stringify(e));
    }
  }
}
