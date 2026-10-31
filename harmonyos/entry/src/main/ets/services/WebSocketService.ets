/**
 * WebSocket service — the watch's /v1/voice session: the session grant,
 * connection lifecycle, events, and audio to and from assistant-server.
 *
 * ArkTS-compliant: all objects use explicit class/interface types.
 */
import { webSocket } from '@kit.NetworkKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { router } from '@kit.ArkUI';
import { buildSessionRequest, ServerConfig } from '../config/VoiceConfig';
import { PairingService } from './PairingService';
import { str } from '../common/Strings';
import {
  VoiceState,
  VoiceSessionGrant,
  ApiError,
  SessionStartEvent,
  ClientEvent,
  ServerEvent,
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

/** The first event on the socket. */
export function sessionStart(token: string): SessionStartEvent {
  const event: SessionStartEvent = { type: 'session.start', token: token };
  return event;
}

export function clientEvent(type: string): ClientEvent {
  const event: ClientEvent = { type: type };
  return event;
}

/** The `code` of an API error body, or '' if it has none. */
export function errorCode(body: string): string {
  try {
    const error = JSON.parse(body) as ApiError;
    return error && typeof error.code === 'string' ? error.code : '';
  } catch (err) {
    return '';
  }
}

/** What to tell the user about an error code from the server. */
function messageFor(code: string, fallback: Resource): string {
  switch (code) {
    case 'ASSISTANT_ACCESS_DENIED': return str($r('app.string.error_no_access'));
    case 'VOICE_DISABLED': return str($r('app.string.error_voice_disabled'));
    case 'ASSISTANT_INACTIVE':
    case 'UPSTREAM_UNAVAILABLE': return str($r('app.string.error_voice_unavailable'));
    case 'INSUFFICIENT_CREDITS': return str($r('app.string.error_out_of_credits'));
    case 'CONTEXT_TOO_LARGE': return str($r('app.string.error_conversation_too_long'));
    case 'NO_SPEECH':
    case 'INVALID_EVENT':
    case 'RESPONSE_IN_PROGRESS': return str($r('app.string.error_not_heard'));
    default: return str(fallback);
  }
}

export class WebSocketService {
  private ws: webSocket.WebSocket | null = null;
  private sessionId: string = '';
  private token: string = '';
  private callbacks: WebSocketCallbacks | null = null;
  private isConnecting: boolean = false;
  /** Between output_audio.started and stopped; audio outside it is stale. */
  private speaking: boolean = false;
  /** From response.created to response.completed. */
  private responseId: string = '';
  /** A response the user cancelled: its events are dropped. */
  private cancelledResponse: string = '';
  /** An error is on screen; a later close must not replace it. */
  private failed: boolean = false;
  private closedByUs: boolean = false;
  private reconnectAttempt: number = 0;
  private reconnectTimer: number = -1;
  private grantError: string = '';

  // Auth credentials (set before connecting)
  private deviceId: string = '';
  private deviceSecret: string = '';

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
   * Step 1: Get a voice session with the device credential.
   */
  async getVoiceSession(): Promise<VoiceSessionGrant | null> {
    try {
      const httpRequest = http.createHttp();
      const url = `${ServerConfig.BASE_URL}${ServerConfig.VOICE_SESSION_PATH}`;

      const response = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Device-Id': this.deviceId,
          'Device-Secret': this.deviceSecret,
          'Content-Type': 'application/json',
        },
        extraData: JSON.stringify(buildSessionRequest()),
        connectTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
        readTimeout: ServerConfig.CONNECTION_TIMEOUT_MS,
      });

      httpRequest.destroy();

      if (response.responseCode === 201) {
        const grant = JSON.parse(response.result as string) as VoiceSessionGrant;
        hilog.info(DOMAIN, TAG, 'Voice session granted, expires_at=%{public}s', grant.expires_at);
        return grant;
      } else if (response.responseCode === 401) {
        // The owner removed this watch: pair again.
        hilog.warn(DOMAIN, TAG, 'Device credential rejected — unpairing');
        await PairingService.unpair();
        this.grantError = str($r('app.string.error_watch_removed'));
        return null;
      } else if (response.responseCode === 404) {
        // The server predates the /v1/voice watch contract.
        this.grantError = str($r('app.string.error_server_too_old'));
        return null;
      } else {
        // The credential stays valid; the code says why not now.
        const code = errorCode(response.result as string);
        hilog.error(DOMAIN, TAG, 'No voice session: HTTP %{public}d %{public}s', response.responseCode, code);
        this.grantError = messageFor(code, $r('app.string.error_server_unavailable'));
        return null;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'getVoiceSession error: %{public}s', JSON.stringify(err));
      this.grantError = str($r('app.string.error_no_connection'));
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
      const grant = await this.getVoiceSession();
      if (grant === null) {
        this.fail(this.grantError);
        this.isConnecting = false;
        return false;
      }
      // Sent in session.start, never in the URL or headers.
      this.token = grant.token;

      hilog.info(DOMAIN, TAG, 'Connecting to WebSocket...');

      this.ws = webSocket.createWebSocket();
      this.setupWebSocketListeners();
      await this.ws.connect(grant.websocket_url);

      hilog.info(DOMAIN, TAG, 'WebSocket connect initiated, waiting for open event...');

      // session.start is sent in the on('open') callback (setupWebSocketListeners)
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
    this.responseId = '';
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

  // ── Outgoing events ───────────────────────────────────────

  /** Open the microphone input (hold to talk pressed). A reply still running is cancelled first. */
  async startInput(): Promise<void> {
    if (this.responseId !== '') {
      await this.cancelResponse();
    }
    await this.sendEvent(clientEvent('input_audio.start'));
  }

  /** End the turn (released). Always sent after a start, even with no audio. */
  async commitInput(): Promise<void> {
    await this.sendEvent(clientEvent('input_audio.commit'));
  }

  /** Stop the reply; its remaining events and audio are dropped. */
  async cancelResponse(): Promise<void> {
    this.speaking = false;
    if (this.responseId !== '') {
      this.cancelledResponse = this.responseId;
      this.responseId = '';
    }
    await this.sendEvent(clientEvent('response.cancel'));
  }

  private async sendEvent(event: ClientEvent): Promise<void> {
    if (this.ws === null) return;
    try {
      await this.ws.send(JSON.stringify(event));
      hilog.info(DOMAIN, TAG, 'Sent %{public}s', event.type);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'send %{public}s error: %{public}s', event.type, JSON.stringify(err));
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
      hilog.info(DOMAIN, TAG, 'WebSocket opened, sending session.start...');
      if (this.ws !== null) {
        this.ws.send(JSON.stringify(sessionStart(this.token)));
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
      this.responseId = '';
      this.cancelledResponse = '';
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

    try {
      const event = JSON.parse(data) as ServerEvent;
      if (event.response_id && event.response_id === this.cancelledResponse) {
        if (event.type === 'response.completed') {
          this.cancelledResponse = '';
        }
        return;
      }
      const callbacks = this.callbacks;
      if (callbacks === null) return;

      switch (event.type) {
        case 'session.created':
          this.reconnectAttempt = 0;
          this.sessionId = event.session_id || '';
          callbacks.onSessionId(this.sessionId);
          if (event.conversation_id) {
            callbacks.onConversationId(event.conversation_id);
          }
          callbacks.onStateChange(VoiceState.CONNECTED);
          hilog.info(DOMAIN, TAG, 'Session created, session_id=%{public}s', this.sessionId);
          break;

        case 'conversation.created':
          if (event.conversation_id) {
            callbacks.onConversationId(event.conversation_id);
          }
          break;

        case 'input_audio.speech_stopped':
          callbacks.onStateChange(VoiceState.PROCESSING);
          break;

        case 'transcript.completed':
          callbacks.onTranscript(event.transcript || '');
          break;

        case 'response.created':
          this.responseId = event.response_id || '';
          break;

        case 'output_audio.started':
          this.speaking = true;
          callbacks.onStateChange(VoiceState.SPEAKING);
          callbacks.onAssistantText('');
          break;

        case 'output_audio.sentence_start':
          if (event.text) {
            callbacks.onAssistantText(event.text);
          }
          break;

        case 'output_audio.stopped':
          this.speaking = false;
          break;

        case 'response.completed':
          this.responseId = '';
          this.speaking = false;
          if (event.text) {
            callbacks.onLlmResponse(event.text, event.message_id || '');
          }
          callbacks.onStateChange(VoiceState.CONNECTED);
          break;

        case 'error':
          if (event.error) {
            this.handleServerError(event.error.code || '',
              event.error.message || str($r('app.string.error_unknown')));
          }
          break;

        default:
          // Other events (deltas, tool calls, pong) need nothing here.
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
      case 'INVALID_SESSION_TOKEN':
        this.fail(str($r('app.string.error_session_expired')));
        break;
      // On ASSISTANT_ACCESS_DENIED the next connect's 401 unpairs a removed watch.
      case 'ASSISTANT_ACCESS_DENIED':
      case 'VOICE_DISABLED':
      case 'ASSISTANT_INACTIVE':
        this.fail(messageFor(code, $r('app.string.error_unknown')));
        break;
      case 'IDLE_TIMEOUT':
        hilog.warn(DOMAIN, TAG, 'Server idle timeout, disconnecting');
        this.disconnect();
        break;
      case 'CONTEXT_TOO_LARGE':
        // A new session starts a new conversation.
        if (this.callbacks !== null) {
          this.callbacks.onError(messageFor(code, $r('app.string.error_unknown')));
        }
        this.disconnect();
        break;
      case 'INSUFFICIENT_CREDITS':
      case 'UPSTREAM_UNAVAILABLE':
      case 'INTERNAL_SERVER_ERROR':
      case 'NO_SPEECH':
      case 'INVALID_EVENT':
      case 'RESPONSE_IN_PROGRESS':
        // The socket stays open; only this turn failed.
        this.speaking = false;
        if (this.callbacks !== null) {
          this.callbacks.onError(messageFor(code, $r('app.string.error_unknown')));
          this.callbacks.onStateChange(VoiceState.CONNECTED);
        }
        break;
      case 'INVALID_EVENT_ORDER':
        // A start while input is still open: that input carries the turn.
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
