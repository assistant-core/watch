/**
 * WebSocket service — handles connection lifecycle, protocol messages,
 * and audio data transport to/from assistant-server.
 *
 * ArkTS-compliant: all objects use explicit class/interface types.
 */
import { webSocket } from '@kit.NetworkKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { buildHello, ServerConfig } from '../config/VoiceConfig';
import { PairingService } from './PairingService';
import { str } from '../common/Strings';
import {
  VoiceState,
  VoiceListenMode,
  SessionTokenResponse,
  ListenMessage,
  AbortMessage,
  AudioParams,
  Features,
} from '../models/VoiceModels';

const TAG = 'WebSocketService';
const DOMAIN = 0x0001;

/** Callback signatures for incoming messages. */
export interface WebSocketCallbacks {
  onStateChange: (state: VoiceState) => void;
  onSessionId: (sessionId: string) => void;
  onTranscript: (text: string) => void;
  onLlmResponse: (text: string, messageId: string) => void;
  onAssistantText: (text: string) => void;
  onConversationId: (conversationId: string) => void;
  onError: (message: string) => void;
  onAudioData: (data: ArrayBuffer) => void;
  /** The server's hello reply: play incoming audio in these params. */
  onAudioParams: (params: AudioParams) => void;
}

/** Typed JSON message map for parsing server messages. */
export interface ServerMessage {
  type: string;
  session_id: string;
  text: string;
  message_id: string;
  state: string;
  event: string;
  message: string;
  code: string;
  conversation_id: string;
  transport: string;
  audio_params: AudioParams;
  features: Features;
}

/** Playback params from the server hello, or null if it would send Opus we cannot play. */
export function playbackParams(hello: ServerMessage): AudioParams | null {
  return hello.audio_params && hello.audio_params.format === 'pcm' ? hello.audio_params : null;
}

export class WebSocketService {
  private ws: webSocket.WebSocket | null = null;
  private sessionId: string = '';
  private callbacks: WebSocketCallbacks | null = null;
  private isConnecting: boolean = false;
  /** Between tts start and tts stop or abort; audio outside it is stale. */
  private speaking: boolean = false;
  /** An error is on screen; a later close must not replace it. */
  private failed: boolean = false;
  private closedByUs: boolean = false;
  private reconnectAttempt: number = 0;
  private reconnectTimer: number = -1;
  private tokenError: string = '';

  // Auth credentials (set before connecting)
  private deviceId: string = '';
  private deviceSecret: string = '';
  private assistantId: string = '';

  /** Configure the device credential. Must be called before connect(). */
  setCredentials(deviceId: string, deviceSecret: string): void {
    this.deviceId = deviceId;
    this.deviceSecret = deviceSecret;
  }

  /** Register callbacks for incoming messages. */
  setCallbacks(callbacks: WebSocketCallbacks): void {
    this.callbacks = callbacks;
  }

  /**
   * Step 1: Get a voice session token with the device credential.
   */
  async getSessionToken(): Promise<SessionTokenResponse | null> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}${ServerConfig.SESSION_TOKEN_PATH}`;

      const response = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Device-Id': this.deviceId,
          'Device-Secret': this.deviceSecret,
        },
        connectTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
        readTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
      });

      httpRequest.destroy();

      if (response.responseCode === 200) {
        const data = JSON.parse(response.result as string) as SessionTokenResponse;
        this.assistantId = data.assistant_id;
        hilog.info(DOMAIN, TAG, 'Session token obtained, expires_in=%{public}d', data.expires_in);
        return data;
      } else if (response.responseCode === 401) {
        // The owner removed this watch: pair again.
        hilog.warn(DOMAIN, TAG, 'Device credential rejected — unpairing');
        await PairingService.unpair();
        this.tokenError = str($r('app.string.error_watch_removed'));
        return null;
      } else if (response.responseCode === 403) {
        // The owner lost access to the assistant; the credential stays valid.
        this.tokenError = str($r('app.string.error_no_access'));
        return null;
      } else {
        hilog.error(DOMAIN, TAG, 'Failed to get session token: HTTP %{public}d', response.responseCode);
        this.tokenError = str($r('app.string.error_server_unavailable'));
        return null;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'getSessionToken error: %{public}s', JSON.stringify(err));
      this.tokenError = str($r('app.string.error_no_connection'));
      return null;
    }
  }

  /**
   * Step 2: Connect to the voice WebSocket.
   */
  async connect(): Promise<boolean> {
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    this.reconnectAttempt = 0;
    return this.open();
  }

  private async open(): Promise<boolean> {
    if (this.isConnecting || this.isConnected()) {
      hilog.warn(DOMAIN, TAG, 'Already connected or connecting');
      return false;
    }

    this.isConnecting = true;
    this.failed = false;
    this.closedByUs = false;
    if (this.callbacks !== null) {
      this.callbacks.onStateChange(VoiceState.CONNECTING);
    }

    try {
      const tokenResponse = await this.getSessionToken();
      if (tokenResponse === null) {
        this.fail(this.tokenError);
        this.isConnecting = false;
        return false;
      }

      // Build WebSocket URL with auth query params (the server returns from=watch)
      let wsUrl = tokenResponse.websocket_url;
      wsUrl += `&device-id=${encodeURIComponent(this.deviceId)}`;
      wsUrl += `&assistant-id=${encodeURIComponent(this.assistantId)}`;

      hilog.info(DOMAIN, TAG, 'Connecting to WebSocket...');

      this.ws = webSocket.createWebSocket();
      this.setupWebSocketListeners();
      const wsOptions: webSocket.WebSocketRequestOptions = {
        header: { 'Authorization': 'Bearer ' + tokenResponse.token } as Record<string, string>
      };
      await this.ws.connect(wsUrl, wsOptions);

      hilog.info(DOMAIN, TAG, 'WebSocket connect initiated, waiting for open event...');

      // Hello message is sent in the on('open') callback (setupWebSocketListeners)
      this.isConnecting = false;
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'connect error: %{public}s', JSON.stringify(err));
      this.fail(str($r('app.string.error_connection_failed')));
      this.isConnecting = false;
      return false;
    }
  }

  /** Disconnect and clean up. */
  async disconnect(): Promise<void> {
    this.closedByUs = true;
    this.speaking = false;
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    if (this.ws !== null) {
      try {
        await this.ws.close();
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'disconnect error: %{public}s', JSON.stringify(err));
      }
      this.ws = null;
    }
    this.sessionId = '';
    if (this.callbacks !== null && !this.failed) {
      this.callbacks.onStateChange(VoiceState.DISCONNECTED);
    }
  }

  /** Check if WebSocket is currently connected. */
  isConnected(): boolean {
    return this.ws !== null && this.sessionId !== '';
  }

  // ── Outgoing messages ──────────────────────────────────────

  /** Send listen start (begin recording). */
  async sendListenStart(mode: VoiceListenMode = VoiceListenMode.MANUAL): Promise<void> {
    if (this.ws === null) return;
    try {
      const message: ListenMessage = {
        type: 'listen',
        state: 'start',
        mode: mode,
        session_id: this.sessionId,
        text: '',
      };
      await this.ws.send(JSON.stringify(message));
      hilog.info(DOMAIN, TAG, 'Sent listen start, mode=%{public}s', mode);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'sendListenStart error: %{public}s', JSON.stringify(err));
    }
  }

  /** Send listen stop (finish recording). */
  async sendListenStop(): Promise<void> {
    if (this.ws === null) return;
    try {
      const message: ListenMessage = {
        type: 'listen',
        state: 'stop',
        mode: VoiceListenMode.MANUAL,
        session_id: this.sessionId,
        text: '',
      };
      await this.ws.send(JSON.stringify(message));
      hilog.info(DOMAIN, TAG, 'Sent listen stop');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'sendListenStop error: %{public}s', JSON.stringify(err));
    }
  }

  /** Send text message (detect mode — no audio needed). */
  async sendTextMessage(text: string): Promise<void> {
    if (this.ws === null) return;
    try {
      const message: ListenMessage = {
        type: 'listen',
        state: 'detect',
        mode: VoiceListenMode.MANUAL,
        text: text,
        session_id: this.sessionId,
      };
      await this.ws.send(JSON.stringify(message));
      hilog.info(DOMAIN, TAG, 'Sent text message');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'sendTextMessage error: %{public}s', JSON.stringify(err));
    }
  }

  /** Send abort to cancel current TTS playback. */
  async sendAbort(): Promise<void> {
    if (this.ws === null) return;
    this.speaking = false;
    try {
      const message: AbortMessage = {
        type: 'abort',
        session_id: this.sessionId,
        reason: 'user_requested',
      };
      await this.ws.send(JSON.stringify(message));
      hilog.info(DOMAIN, TAG, 'Sent abort');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'sendAbort error: %{public}s', JSON.stringify(err));
    }
  }

  /** Send binary audio data (PCM frames). */
  async sendAudioData(data: ArrayBuffer): Promise<void> {
    if (this.ws === null) return;
    try {
      await this.ws.send(data);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'sendAudioData error: %{public}s', JSON.stringify(err));
    }
  }

  // ── Private: WebSocket event listeners ─────────────────────

  private setupWebSocketListeners(): void {
    if (this.ws === null) return;

    this.ws.on('open', () => {
      hilog.info(DOMAIN, TAG, 'WebSocket opened, sending hello...');
      // Send hello message after handshake is complete
      if (this.ws !== null) {
        this.ws.send(JSON.stringify(buildHello()));
      }
    });

    this.ws.on('message', (err: Error, data: string | ArrayBuffer) => {
      if (err) {
        hilog.error(DOMAIN, TAG, 'WebSocket message error: %{public}s', err.message);
        return;
      }
      this.handleMessage(data);
    });

    this.ws.on('close', (err: Error, value: webSocket.CloseResult) => {
      hilog.info(DOMAIN, TAG, 'WebSocket closed: code=%{public}d', value.code);
      const wasOpen = this.sessionId !== '';
      this.ws = null;
      this.sessionId = '';
      this.speaking = false;
      if (this.failed || this.closedByUs) {
        if (!this.failed && this.callbacks !== null) {
          this.callbacks.onStateChange(VoiceState.DISCONNECTED);
        }
      } else if (wasOpen && this.reconnectAttempt < ServerConfig.RECONNECT_ATTEMPTS) {
        this.scheduleReconnect();
      } else {
        this.fail(str($r('app.string.error_connection_lost')));
      }
    });

    this.ws.on('error', (err: Error) => {
      hilog.error(DOMAIN, TAG, 'WebSocket error: %{public}s', err.message);
      // A session that was open reconnects from the close event.
      if (this.sessionId === '') {
        this.fail(str($r('app.string.error_connection_failed')));
      }
    });
  }

  /** Dispatch incoming WebSocket messages to appropriate callbacks. */
  private handleMessage(data: string | ArrayBuffer): void {
    // Binary data = audio frames from server
    if (data instanceof ArrayBuffer) {
      if (this.speaking && this.callbacks !== null) {
        this.callbacks.onAudioData(data);
      }
      return;
    }

    // Text data = JSON protocol messages
    try {
      const message = JSON.parse(data) as ServerMessage;
      const msgType: string = message.type;

      switch (msgType) {
        case 'hello':
          // A server without PCM output would send Opus we cannot play.
          const params = playbackParams(message);
          if (params === null) {
            hilog.error(DOMAIN, TAG, 'Server does not send PCM; contract=%{public}s',
              JSON.stringify(message.features));
            this.fail(str($r('app.string.error_server_too_old')));
            this.disconnect();
            break;
          }
          this.reconnectAttempt = 0;
          this.sessionId = message.session_id || '';
          if (this.callbacks !== null) {
            this.callbacks.onAudioParams(params);
            this.callbacks.onSessionId(this.sessionId);
            this.callbacks.onStateChange(VoiceState.CONNECTED);
          }
          hilog.info(DOMAIN, TAG, 'Server hello received, session_id=%{public}s, rate=%{public}d',
            this.sessionId, params.sample_rate);
          break;

        case 'stt':
          if (this.callbacks !== null) {
            this.callbacks.onTranscript(message.text || '');
            this.callbacks.onStateChange(VoiceState.PROCESSING);
          }
          break;

        case 'llm':
          if (this.callbacks !== null) {
            this.callbacks.onLlmResponse(message.text || '', message.message_id || '');
          }
          break;

        case 'tts':
          if (this.callbacks !== null) {
            if (message.state === 'start') {
              this.speaking = true;
              this.callbacks.onStateChange(VoiceState.SPEAKING);
              this.callbacks.onAssistantText('');
            } else if (message.state === 'sentence_start' && message.text) {
              this.callbacks.onAssistantText(message.text);
            } else if (message.state === 'stop') {
              this.speaking = false;
              this.callbacks.onStateChange(VoiceState.CONNECTED);
            }
          }
          break;

        case 'error':
          this.handleServerError(message.code || '', message.message || str($r('app.string.error_unknown')));
          break;

        case 'server':
          if (message.event === 'idle_timeout') {
            hilog.warn(DOMAIN, TAG, 'Server idle timeout, disconnecting');
            this.disconnect();
          }
          break;

        case 'conversation':
          if (message.conversation_id && this.callbacks !== null) {
            this.callbacks.onConversationId(message.conversation_id);
          }
          break;

        default:
          hilog.info(DOMAIN, TAG, 'Unhandled message type: %{public}s', msgType);
          break;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to parse message: %{public}s', JSON.stringify(err));
    }
  }

  /** Error codes from docs/voice/watch.md (protocol/CONTRACT.md). */
  private handleServerError(code: string, message: string): void {
    hilog.warn(DOMAIN, TAG, 'Server error: %{public}s', code);
    switch (code) {
      case 'device_not_bound':
        this.failed = true;
        PairingService.unpair();
        break;
      case 'unauthorized':
        this.fail(str($r('app.string.error_session_expired')));
        break;
      case 'voice_disabled':
        this.fail(str($r('app.string.error_voice_disabled')));
        break;
      case 'voice_config_unavailable':
        this.fail(str($r('app.string.error_voice_unavailable')));
        break;
      case 'insufficient_credits':
        // The socket stays open; only this turn failed.
        this.speaking = false;
        if (this.callbacks !== null) {
          this.callbacks.onError(str($r('app.string.error_out_of_credits')));
          this.callbacks.onStateChange(VoiceState.CONNECTED);
        }
        break;
      default:
        this.fail(message);
        break;
    }
  }

  /** Show an error; the close that follows keeps it on screen. */
  private fail(message: string): void {
    this.failed = true;
    if (this.callbacks !== null) {
      this.callbacks.onError(message);
      this.callbacks.onStateChange(VoiceState.ERROR);
    }
  }

  /** Reconnect after an unexpected close: 2 s, 4 s, 8 s. */
  private scheduleReconnect(): void {
    const delay = ServerConfig.RECONNECT_DELAY_MS * Math.pow(2, this.reconnectAttempt);
    this.reconnectAttempt++;
    hilog.info(DOMAIN, TAG, 'Reconnecting in %{public}d ms', delay);
    if (this.callbacks !== null) {
      this.callbacks.onStateChange(VoiceState.CONNECTING);
    }
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      this.open();
    }, delay);
  }
}
