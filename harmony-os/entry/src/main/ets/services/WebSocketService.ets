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
import { getDefaultAudioParams, ServerConfig, AuthConfig } from '../config/VoiceConfig';
import { TokenManager } from './TokenManager';
import {
  VoiceState,
  VoiceListenMode,
  SessionTokenResponse,
  HelloMessage,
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
}

/** Typed JSON message map for parsing server messages. */
interface ServerMessage {
  type: string;
  session_id: string;
  text: string;
  message_id: string;
  state: string;
  event: string;
  message: string;
  conversation_id: string;
  transport: string;
  audio_params: AudioParams;
}

export class WebSocketService {
  private ws: webSocket.WebSocket | null = null;
  private sessionId: string = '';
  private callbacks: WebSocketCallbacks | null = null;
  private isConnecting: boolean = false;

  // Auth credentials (set before connecting)
  private jwtToken: string = '';
  private userId: string = '';
  private assistantId: string = '';
  private deviceId: string = '';

  /** Configure auth credentials. Must be called before connect(). */
  setCredentials(jwtToken: string, userId: string, assistantId: string, deviceId: string): void {
    this.jwtToken = jwtToken;
    this.userId = userId;
    this.assistantId = assistantId;
    this.deviceId = deviceId;
  }

  /** Register callbacks for incoming messages. */
  setCallbacks(callbacks: WebSocketCallbacks): void {
    this.callbacks = callbacks;
  }

  /**
   * Step 1: Get a voice session token from the REST API.
   */
  async getSessionToken(): Promise<SessionTokenResponse | null> {
    try {
      const httpRequest = http.createHttp();
      const deviceParam = this.deviceId
        ? `&device_id=${encodeURIComponent(this.deviceId)}`
        : '';
      const url = `${ServerConfig.BASE_URL}${ServerConfig.SESSION_TOKEN_PATH}?assistant_id=${encodeURIComponent(this.assistantId)}${deviceParam}`;

      const response = await httpRequest.request(url, {
        method: http.RequestMethod.GET,
        header: {
          'Authorization': `Bearer ${this.jwtToken}`,
          'Content-Type': 'application/json',
          'X-Assistant-ID': this.assistantId,
        },
        connectTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
        readTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
      });

      httpRequest.destroy();

      if (response.responseCode === 200) {
        const data = JSON.parse(response.result as string) as SessionTokenResponse;
        hilog.info(DOMAIN, TAG, 'Session token obtained, expires_in=%{public}d', data.expires_in);
        return data;
      } else if (response.responseCode === 401) {
        // JWT expired — try auto-refresh and retry once
        hilog.warn(DOMAIN, TAG, 'Session token 401 — attempting JWT refresh');
        const refreshed = await TokenManager.doRefresh();
        if (refreshed) {
          this.jwtToken = AuthConfig.JWT_TOKEN;
          return this.getSessionToken(); // retry with new token
        }
        // Refresh failed — TokenManager already redirects to pairing
        return null;
      } else {
        hilog.error(DOMAIN, TAG, 'Failed to get session token: HTTP %{public}d', response.responseCode);
        return null;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'getSessionToken error: %{public}s', JSON.stringify(err));
      return null;
    }
  }

  /**
   * Step 2: Connect to the voice WebSocket.
   */
  async connect(): Promise<boolean> {
    if (this.isConnecting || this.isConnected()) {
      hilog.warn(DOMAIN, TAG, 'Already connected or connecting');
      return false;
    }

    this.isConnecting = true;
    if (this.callbacks !== null) {
      this.callbacks.onStateChange(VoiceState.CONNECTING);
    }

    try {
      const tokenResponse = await this.getSessionToken();
      if (tokenResponse === null) {
        if (this.callbacks !== null) {
          this.callbacks.onError('Failed to obtain session token');
          this.callbacks.onStateChange(VoiceState.ERROR);
        }
        this.isConnecting = false;
        return false;
      }

      // Build WebSocket URL with auth query params
      let wsUrl = tokenResponse.websocket_url;
      // Server already returns from=watch when device_id was provided,
      // but ensure it's set for backward compat
      if (wsUrl.includes('from=web')) {
        wsUrl = wsUrl.replace('from=web', 'from=watch');
      } else if (!wsUrl.includes('from=watch')) {
        wsUrl += (wsUrl.includes('?') ? '&' : '?') + 'from=watch';
      }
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
      if (this.callbacks !== null) {
        this.callbacks.onError('Connection failed');
        this.callbacks.onStateChange(VoiceState.ERROR);
      }
      this.isConnecting = false;
      return false;
    }
  }

  /** Disconnect and clean up. */
  async disconnect(): Promise<void> {
    if (this.ws !== null) {
      try {
        await this.ws.close();
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'disconnect error: %{public}s', JSON.stringify(err));
      }
      this.ws = null;
    }
    this.sessionId = '';
    if (this.callbacks !== null) {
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
      const audioParams: AudioParams = getDefaultAudioParams();
      const features: Features = { mcp: false };
      const helloMessage: HelloMessage = {
        type: 'hello',
        audio_params: audioParams,
        features: features,
      };
      if (this.ws !== null) {
        this.ws.send(JSON.stringify(helloMessage));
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
      this.ws = null;
      this.sessionId = '';
      if (this.callbacks !== null) {
        this.callbacks.onStateChange(VoiceState.DISCONNECTED);
      }
    });

    this.ws.on('error', (err: Error) => {
      hilog.error(DOMAIN, TAG, 'WebSocket error: %{public}s', err.message);
      if (this.callbacks !== null) {
        this.callbacks.onError(err.message);
        this.callbacks.onStateChange(VoiceState.ERROR);
      }
    });
  }

  /** Dispatch incoming WebSocket messages to appropriate callbacks. */
  private handleMessage(data: string | ArrayBuffer): void {
    // Binary data = audio frames from server
    if (data instanceof ArrayBuffer) {
      if (this.callbacks !== null) {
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
          this.sessionId = message.session_id || '';
          if (this.callbacks !== null) {
            this.callbacks.onSessionId(this.sessionId);
            this.callbacks.onStateChange(VoiceState.CONNECTED);
          }
          hilog.info(DOMAIN, TAG, 'Server hello received, session_id=%{public}s', this.sessionId);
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
              this.callbacks.onStateChange(VoiceState.SPEAKING);
              this.callbacks.onAssistantText('');
            } else if (message.state === 'sentence_start' && message.text) {
              this.callbacks.onAssistantText(message.text);
            } else if (message.state === 'stop') {
              this.callbacks.onStateChange(VoiceState.CONNECTED);
            }
          }
          break;

        case 'error':
          if (this.callbacks !== null) {
            this.callbacks.onError(message.message || 'Unknown error');
            this.callbacks.onStateChange(VoiceState.ERROR);
          }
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
}
