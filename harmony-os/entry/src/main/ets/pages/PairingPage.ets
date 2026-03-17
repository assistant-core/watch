/**
 * PairingPage — Displays a pairing code for the watch to be paired
 * via the admin dashboard.
 *
 * Layout (circular watch):
 *   ┌──────────────────┐
 *   │   ⌚ Pair Watch   │
 *   │                  │
 *   │    A 3 X 9 K 2   │  ← Large pairing code
 *   │                  │
 *   │  Enter in Admin  │
 *   │    ⏱ 4:32       │  ← Countdown
 *   │   [🔄 Retry]    │
 *   └──────────────────┘
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { bundleManager } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { PairingService } from '../services/PairingService';
import { TokenStorage, AuthTokens } from '../services/TokenStorage';

const TAG = 'PairingPage';
const DOMAIN = 0x0006;

const POLL_INTERVAL_MS = 3000;

@Entry
@Component
struct PairingPage {
  @State pairingCode: string = '';
  @State remainingSeconds: number = 0;
  @State statusText: string = 'Initializing...';
  @State isLoading: boolean = true;
  @State isExpired: boolean = false;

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
    this.statusText = 'Getting code...';

    // Load existing device_id for re-pair deduplication
    const existingDeviceId = await TokenStorage.getDeviceId();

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
      existingDeviceId || undefined,
      board,
      alias,
      appVersion,
      osVersion,
    );
    if (!result) {
      this.statusText = 'Failed to get code';
      this.isLoading = false;
      this.isExpired = true;
      return;
    }

    this.pairingCode = result.code;
    this.remainingSeconds = result.expires_in;
    this.isLoading = false;
    this.statusText = 'Enter code in Admin';

    // Start countdown
    this.countdownTimer = setInterval(() => {
      this.remainingSeconds -= 1;
      if (this.remainingSeconds <= 0) {
        this.onExpired();
      }
    }, 1000);

    // Start polling
    this.pollTimer = setInterval(() => {
      this.pollStatus();
    }, POLL_INTERVAL_MS);
  }

  private async pollStatus(): Promise<void> {
    if (!this.pairingCode) return;

    const result = await PairingService.pollPairing(this.pairingCode);
    if (!result) return;

    if (result.status === 'paired') {
      hilog.info(DOMAIN, TAG, 'Pairing successful!');
      this.stopTimers();
      this.statusText = 'Paired! ✓';

      // Save tokens and device_id
      const tokens: AuthTokens = {
        accessToken: result.access_token,
        refreshToken: result.refresh_token,
        userId: result.user_id,
        assistantId: result.assistant_id,
        deviceId: result.device_id || '',
      };
      await TokenStorage.saveTokens(tokens);

      // Navigate to VoicePage after short delay
      setTimeout(() => {
        router.replaceUrl({ url: 'pages/Index' });
      }, 1000);
    } else if (result.status === 'expired') {
      this.onExpired();
    }
  }

  private onExpired(): void {
    this.stopTimers();
    this.isExpired = true;
    this.statusText = 'Code expired';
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
      Text('⌚ Pair Watch')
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
          .fontSize(32)
          .fontWeight(FontWeight.Bold)
          .fontColor('#64B5F6')
          .letterSpacing(6)
          .margin({ top: 16 })
      }

      // ── Status ────────────────────────────────────────
      Text(this.statusText)
        .fontSize(12)
        .fontColor(this.isExpired ? '#F44336' : '#CCCCCC')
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
        Button('🔄 Retry')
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
