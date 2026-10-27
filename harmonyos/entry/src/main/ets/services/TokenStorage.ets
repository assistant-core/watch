/**
 * TokenStorage — Persist and retrieve the watch's device credential
 * in the Asset Store (@kit.AssetStoreKit), encrypted by the system.
 */
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'TokenStorage';
const DOMAIN = 0x0004;
const ALIAS = 'device_credential';

/** The credential a paired watch gets from /device/pair/token. */
export interface DeviceCredential {
  deviceId: string;
  deviceSecret: string;
  assistantId: string;
}

function aliasQuery(): asset.AssetMap {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(ALIAS));
  return query;
}

function isNotFound(err: BusinessError): boolean {
  return err.code === asset.ErrorCode.NOT_FOUND;
}

export class TokenStorage {
  /** Save the device credential, replacing any saved one. */
  static async save(credential: DeviceCredential): Promise<void> {
    try {
      await TokenStorage.clear();
      const attributes = aliasQuery();
      attributes.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(JSON.stringify(credential)));
      attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      await asset.add(attributes);
      hilog.info(DOMAIN, TAG, 'Device credential saved');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to save credential: %{public}s', JSON.stringify(err));
    }
  }

  /** Load the saved credential, or null if the watch is not paired. */
  static async load(): Promise<DeviceCredential | null> {
    try {
      const query = aliasQuery();
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const results = await asset.query(query);
      const secret = results[0].get(asset.Tag.SECRET) as Uint8Array;
      const credential = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(secret)) as DeviceCredential;
      if (!credential.deviceId || !credential.deviceSecret) {
        return null;
      }
      return credential;
    } catch (err) {
      if (!isNotFound(err as BusinessError)) {
        hilog.error(DOMAIN, TAG, 'Failed to load credential: %{public}s', JSON.stringify(err));
      }
      return null;
    }
  }

  /** Forget the credential. */
  static async clear(): Promise<void> {
    try {
      await asset.remove(aliasQuery());
      hilog.info(DOMAIN, TAG, 'Device credential cleared');
    } catch (err) {
      if (!isNotFound(err as BusinessError)) {
        hilog.error(DOMAIN, TAG, 'Failed to clear credential: %{public}s', JSON.stringify(err));
      }
    }
  }
}
