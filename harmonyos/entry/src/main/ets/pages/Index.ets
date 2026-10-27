/**
 * VoicePage — Main voice interaction UI for circular watch display.
 *
 * Layout:
 *   ┌──────────────────┐
 *   │   Status Dot     │  ← Connection state indicator
 *   │                  │
 *   │   Transcript /   │  ← Scrollable text area
 *   │   Response Text  │
 *   │                  │
 *   │  ╭────────────╮  │
 *   │  │   🎤 PTT   │  │  ← Push-to-Talk button
 *   │  ╰────────────╯  │
 *   └──────────────────┘
 */
import { abilityAccessCtrl, Permissions, UIAbility } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { WebSocketService, WebSocketCallbacks } from '../services/WebSocketService';
import { AudioService } from '../services/AudioService';
import { TokenStorage } from '../services/TokenStorage';
import { PairingService } from '../services/PairingService';
import { AudioParams, VoiceState, VoiceListenMode } from '../models/VoiceModels';
import { AuthConfig } from '../config/VoiceConfig';
import { str } from '../common/Strings';

const TAG = 'VoicePage';
const DOMAIN = 0x0003;

// Permissions required by the watch app
const PERMISSIONS: Permissions[] = ['ohos.permission.MICROPHONE'];

@Entry
@Component
struct VoicePage {
  // ── State ──────────────────────────────────────────────────
  @State voiceState: VoiceState = VoiceState.DISCONNECTED;
  @State transcript: string = '';
  @State assistantText: string = '';
  @State llmResponse: string = '';
  @State errorMessage: string = '';
  @State sessionId: string = '';
  @State isPressing: boolean = false;

  // ── Services ───────────────────────────────────────────────
  private wsService: WebSocketService = new WebSocketService();
  private audioService: AudioService = new AudioService();

  // ── Lifecycle ──────────────────────────────────────────────

  aboutToAppear(): void {
    hilog.info(DOMAIN, TAG, 'VoicePage aboutToAppear');
    this.setupServices();
    this.requestPermissions();
    this.loadCredentials();
  }

  aboutToDisappear(): void {
    hilog.info(DOMAIN, TAG, 'VoicePage aboutToDisappear');
    this.cleanup();
  }

  // ── Auth ───────────────────────────────────────────────

  private async loadCredentials(): Promise<void> {
    // Load the saved device credential into AuthConfig
    const credential = await TokenStorage.load();
    if (credential) {
      AuthConfig.DEVICE_ID = credential.deviceId;
      AuthConfig.DEVICE_SECRET = credential.deviceSecret;
      AuthConfig.ASSISTANT_ID = credential.assistantId;
      hilog.info(DOMAIN, TAG, 'Credentials loaded from storage');
    } else {
      hilog.info(DOMAIN, TAG, 'No saved credentials, redirecting to PairingPage');
      router.replaceUrl({ url: 'pages/PairingPage' });
    }
  }

  // ── Setup ──────────────────────────────────────────────────

  private setupServices(): void {
    // Configure WebSocket callbacks
    const callbacks: WebSocketCallbacks = {
      onStateChange: (state: VoiceState) => {
        this.voiceState = state;
        // The renderer runs for the whole session; free it once that ends.
        if (state === VoiceState.DISCONNECTED || state === VoiceState.ERROR ||
          state === VoiceState.CONNECTING) {
          this.audioService.releaseRenderer();
        }
      },
      onSessionId: (sessionId: string) => {
        this.sessionId = sessionId;
      },
      onTranscript: (text: string) => {
        this.transcript = text;
      },
      onLlmResponse: (text: string, _messageId: string) => {
        this.llmResponse = text;
      },
      onAssistantText: (text: string) => {
        this.assistantText = text;
      },
      onConversationId: (_conversationId: string) => {
        // Could be used for conversation history tracking
      },
      onError: (message: string) => {
        this.errorMessage = message;
      },
      onAudioData: (data: ArrayBuffer) => {
        this.audioService.playAudioData(data);
      },
      onAudioParams: (params: AudioParams) => {
        this.audioService.setPlaybackRate(params.sample_rate);
      },
    };
    this.wsService.setCallbacks(callbacks);

    // Configure audio capture callback → send to WebSocket
    this.audioService.setAudioDataCallback((data: ArrayBuffer) => {
      this.wsService.sendAudioData(data);
    });
  }

  private async requestPermissions(): Promise<void> {
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const context = getContext(this);
      const result = await atManager.requestPermissionsFromUser(context, PERMISSIONS);
      let allGranted: boolean = true;
      for (let i = 0; i < result.authResults.length; i++) {
        if (result.authResults[i] !== 0) {
          allGranted = false;
          break;
        }
      }
      if (allGranted) {
        hilog.info(DOMAIN, TAG, 'Microphone permission granted');
      } else {
        hilog.warn(DOMAIN, TAG, 'Microphone permission denied');
        this.errorMessage = str($r('app.string.error_mic_permission'));
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Permission request failed: %{public}s', JSON.stringify(err));
    }
  }

  private async cleanup(): Promise<void> {
    await this.audioService.releaseAll();
    await this.wsService.disconnect();
  }

  // ── Actions ────────────────────────────────────────────────

  /** Connect to the assistant-server voice WebSocket. */
  private async handleConnect(): Promise<void> {
    if (this.wsService.isConnected()) {
      await this.wsService.disconnect();
      return;
    }

    // Check if we have credentials
    if (!AuthConfig.hasCredentials()) {
      this.errorMessage = str($r('app.string.error_not_paired'));
      router.replaceUrl({ url: 'pages/PairingPage' });
      return;
    }

    this.wsService.setCredentials(AuthConfig.DEVICE_ID, AuthConfig.DEVICE_SECRET);

    this.errorMessage = '';
    await this.wsService.connect();
  }

  /** PTT button pressed — start recording. */
  private async handlePttPress(): Promise<void> {
    if (!this.wsService.isConnected()) {
      this.errorMessage = str($r('app.string.error_not_connected'));
      return;
    }

    this.isPressing = true;
    this.transcript = '';
    this.llmResponse = '';
    this.assistantText = '';
    this.errorMessage = '';

    // Start mic capture
    const started = await this.audioService.startCapture();
    if (started) {
      // Tell server we're starting to listen
      await this.wsService.sendListenStart(VoiceListenMode.MANUAL);
    }
  }

  /** PTT button released — stop recording. */
  private async handlePttRelease(): Promise<void> {
    this.isPressing = false;

    // Stop mic capture
    await this.audioService.stopCapture();

    // Tell server we stopped listening
    await this.wsService.sendListenStop();
  }

  /** Abort current speaking. */
  private async handleAbort(): Promise<void> {
    await this.wsService.sendAbort();
    await this.audioService.stopPlayback();
  }

  // ── Computed properties ────────────────────────────────────

  /** Check if voice is in a connected state (reactive via @State voiceState). */
  private isVoiceReady(): boolean {
    return this.voiceState === VoiceState.CONNECTED ||
      this.voiceState === VoiceState.LISTENING ||
      this.voiceState === VoiceState.PROCESSING ||
      this.voiceState === VoiceState.SPEAKING;
  }

  /** Get display text for current content. */
  private getDisplayText(): string {
    if (this.errorMessage) return this.errorMessage;
    if (this.assistantText) return this.assistantText;
    if (this.llmResponse) return this.llmResponse;
    if (this.transcript) return `🎤 ${this.transcript}`;
    return this.getStatusText();
  }

  /** Get status text based on current state. */
  private getStatusText(): string {
    switch (this.voiceState) {
      case VoiceState.DISCONNECTED: return str($r('app.string.status_tap_to_connect'));
      case VoiceState.CONNECTING: return str($r('app.string.status_connecting'));
      case VoiceState.CONNECTED: return str($r('app.string.status_hold_to_talk'));
      case VoiceState.LISTENING: return str($r('app.string.status_listening'));
      case VoiceState.PROCESSING: return str($r('app.string.status_thinking'));
      case VoiceState.SPEAKING: return str($r('app.string.status_speaking'));
      case VoiceState.ERROR: return str($r('app.string.status_error'));
      default: return '';
    }
  }

  /** Get status dot color based on voice state. */
  private getStatusColor(): ResourceColor {
    switch (this.voiceState) {
      case VoiceState.CONNECTED: return '#4CAF50';       // Green
      case VoiceState.CONNECTING: return '#FF9800';       // Orange
      case VoiceState.LISTENING: return '#2196F3';        // Blue
      case VoiceState.PROCESSING: return '#9C27B0';       // Purple
      case VoiceState.SPEAKING: return '#00BCD4';         // Cyan
      case VoiceState.ERROR: return '#F44336';            // Red
      default: return '#9E9E9E';                          // Grey
    }
  }

  /** Get PTT button color. */
  private getPttButtonColor(): ResourceColor {
    if (this.isPressing) return '#1565C0';   // Dark blue (pressed)
    if (!this.isVoiceReady()) return '#424242'; // Dark grey (disabled)
    return '#1E88E5';                        // Blue (ready)
  }

  // ── UI ─────────────────────────────────────────────────────

  build() {
    Column() {
      // ── Status Indicator ───────────────────────────────────
      Row() {
        // Status dot
        Circle({ width: 8, height: 8 })
          .fill(this.getStatusColor())
          .margin({ right: 6 })

        // State label
        Text(this.voiceState)
          .fontSize(10)
          .fontColor('#AAAAAA')
          .maxLines(1)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ top: 8 })

      // ── Content Area (Transcript / Response) ───────────────
      Scroll() {
        Text(this.getDisplayText())
          .fontSize(14)
          .fontColor(this.errorMessage ? '#F44336' : '#FFFFFF')
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding(8)
      }
      .width('90%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .margin({ top: 4, bottom: 4 })

      // ── PTT Button ─────────────────────────────────────────
      Column() {
        // Main PTT button
        Button({ type: ButtonType.Circle }) {
          Text(this.isPressing ? '🔴' : '🎤')
            .fontSize(24)
        }
        .width(56)
        .height(56)
        .backgroundColor(this.getPttButtonColor())
        .shadow({
          radius: this.isPressing ? 12 : 6,
          color: this.isPressing ? '#1565C0' : '#000000',
          offsetX: 0,
          offsetY: 2,
        })
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down) {
            this.handlePttPress();
          } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
            this.handlePttRelease();
          }
        })
        .enabled(this.isVoiceReady())

        // Secondary actions row
        Row() {
          // Connect/Disconnect button
          Button({ type: ButtonType.Circle }) {
            Text(this.isVoiceReady() ? '⏏' : '⚡')
              .fontSize(12)
          }
          .width(32)
          .height(32)
          .backgroundColor('#333333')
          .onClick(() => {
            this.handleConnect();
          })

          // Stop/Abort button (only when speaking)
          if (this.voiceState === VoiceState.SPEAKING) {
            Button({ type: ButtonType.Circle }) {
              Text('⏹')
                .fontSize(12)
            }
            .width(32)
            .height(32)
            .backgroundColor('#C62828')
            .margin({ left: 12 })
            .onClick(() => {
              this.handleAbort();
            })
          }

          // Reset/Logout button
          Button({ type: ButtonType.Circle }) {
            Text('🔄')
              .fontSize(12)
          }
          .width(32)
          .height(32)
          .backgroundColor('#555555')
          .margin({ left: 12 })
          .onClick(async () => {
            await PairingService.unpair();
          })
        }
        .margin({ top: 6 })
      }
      .margin({ bottom: 8 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .justifyContent(FlexAlign.SpaceBetween)
  }
}
