/**
 * PairingPage — Shows a code that the watch's owner enters in the web app
 * (Settings → Devices), then picks up the device credential (RFC 8628).
 *
 * Layout (circular watch):
 *   ┌──────────────────┐
 *   │   ⌚ Pair Watch   │
 *   │                  │
 *   │    BCDF-GHJK     │  ← Large pairing code
 *   │                  │
 *   │ Settings›Devices │
 *   │    ⏱ 4:32       │  ← Countdown
 *   │   [🔄 Retry]    │
 *   └──────────────────┘
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { bundleManager } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { PairingService } from '../services/PairingService';
import { TokenStorage, DeviceCredential } from '../services/TokenStorage';
import { str } from '../common/Strings';

const TAG = 'PairingPage';
const DOMAIN = 0x0006;

@Entry
@Component
struct PairingPage {
  @State pairingCode: string = '';
  @State remainingSeconds: number = 0;
  @State statusText: string = str($r('app.string.pair_initializing'));
  @State isLoading: boolean = true;
  @State isExpired: boolean = false;

  private deviceCode: string = '';
  private isRequesting: boolean = false;
  private pollTimer: number = -1;
  private countdownTimer: number = -1;

  aboutToAppear(): void {
    hilog.info(DOMAIN, TAG, 'PairingPage appeared');
    this.startPairing();
  }

  aboutToDisappear(): void {
    this.stopTimers();
  }

  private stopTimers(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    if (this.countdownTimer !== -1) {
      clearInterval(this.countdownTimer);
      this.countdownTimer = -1;
    }
  }

  private async startPairing(): Promise<void> {
    this.stopTimers();
    this.isLoading = true;
    this.isExpired = false;
    this.statusText = str($r('app.string.pair_getting_code'));

    // Collect device metadata from HarmonyOS APIs
    const board = deviceInfo.productModel || undefined;
    const alias = deviceInfo.marketName || undefined;
    const osVersion = deviceInfo.osFullName || undefined;
    let appVersion: string | undefined = undefined;
    try {
      const bundleInfo = bundleManager.getBundleInfoForSelfSync(0);
      appVersion = bundleInfo.versionName || undefined;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to get bundle info: %{public}s', JSON.stringify(err));
    }

    const result = await PairingService.initPairing(
      board,
      alias,
      appVersion,
      osVersion,
    );
    if (!result) {
      this.statusText = str($r('app.string.pair_code_failed'));
      this.isLoading = false;
      this.isExpired = true;
      return;
    }

    this.deviceCode = result.device_code;
    this.pairingCode = result.user_code;
    this.remainingSeconds = result.expires_in;
    this.isLoading = false;
    this.statusText = str($r('app.string.pair_instructions'));

    // Start countdown; ask one last time when it ends, in case the code
    // was entered between two requests.
    this.countdownTimer = setInterval(() => {
      this.remainingSeconds -= 1;
      if (this.remainingSeconds <= 0) {
        this.stopTimers();
        this.requestToken(true);
      }
    }, 1000);

    // Ask for the credential every `interval` seconds
    this.pollTimer = setInterval(() => {
      this.requestToken(false);
    }, Math.max(result.interval, 1) * 1000);
  }

  private async requestToken(isLast: boolean): Promise<void> {
    // The last request goes out even if one is in flight: the server hands
    // the credential to only one of them.
    if (!this.deviceCode || (this.isRequesting && !isLast)) return;

    this.isRequesting = true;
    const result = await PairingService.requestToken(this.deviceCode);
    this.isRequesting = false;

    if (result.status === 'paired') {
      hilog.info(DOMAIN, TAG, 'Pairing successful!');
      this.stopTimers();
      this.deviceCode = '';
      this.statusText = str($r('app.string.pair_done'));

      const credential: DeviceCredential = {
        deviceId: result.deviceId,
        deviceSecret: result.deviceSecret,
        assistantId: result.assistantId,
      };
      await TokenStorage.save(credential);

      // Navigate to VoicePage after short delay
      setTimeout(() => {
        router.replaceUrl({ url: 'pages/Index' });
      }, 1000);
    } else if (result.status === 'expired' || isLast) {
      this.onExpired();
    }
  }

  private onExpired(): void {
    this.stopTimers();
    this.deviceCode = '';
    this.isExpired = true;
    this.statusText = str($r('app.string.pair_expired'));
  }

  private formatTime(seconds: number): string {
    const m = Math.floor(seconds / 60);
    const s = seconds % 60;
    const sStr = s < 10 ? `0${s}` : `${s}`;
    return `${m}:${sStr}`;
  }

  build() {
    Column() {
      // ── Title ──────────────────────────────────────────
      Text($r('app.string.pair_title'))
        .fontSize(14)
        .fontColor('#AAAAAA')
        .margin({ top: 16 })

      // ── Pairing Code ──────────────────────────────────
      if (this.isLoading) {
        Text('...')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .margin({ top: 20 })
      } else if (this.pairingCode) {
        Text(this.pairingCode)
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor('#64B5F6')
          .letterSpacing(2)
          .margin({ top: 16 })
      }

      // ── Status ────────────────────────────────────────
      Text(this.statusText)
        .fontSize(12)
        .fontColor(this.isExpired ? '#F44336' : '#CCCCCC')
        .width('80%')
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })

      // ── Countdown ─────────────────────────────────────
      if (this.remainingSeconds > 0 && !this.isExpired) {
        Text(`⏱ ${this.formatTime(this.remainingSeconds)}`)
          .fontSize(11)
          .fontColor('#888888')
          .margin({ top: 4 })
      }

      // ── Retry Button ──────────────────────────────────
      if (this.isExpired) {
        Button($r('app.string.pair_retry'))
          .fontSize(12)
          .width(80)
          .height(32)
          .backgroundColor('#333333')
          .margin({ top: 12 })
          .onClick(() => {
            this.startPairing();
          })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}
