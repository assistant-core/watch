/**
 * Voice data models — state machine, protocol message types.
 * ArkTS-compliant: no union string literal types, no optional interface fields.
 */

/** Voice connection & conversation state machine. */
export enum VoiceState {
  DISCONNECTED = 'disconnected',
  CONNECTING = 'connecting',
  CONNECTED = 'connected',
  LISTENING = 'listening',
  PROCESSING = 'processing',
  SPEAKING = 'speaking',
  ERROR = 'error',
}

// ── Voice session (POST /voice/device-sessions) ─────────────

export interface AudioFormat {
  codec: string;
  sample_rate_hz: number;
  channels: number;
}

export interface VoiceSessionRequest {
  mode: string;
  turn_detection: string;
  input_audio_format: AudioFormat;
  output_audio_format: AudioFormat;
}

export interface VoiceSessionGrant {
  id: string;
  model: string;
  token: string;
  expires_at: string;
  websocket_url: string;
}

/** An error body from the API: `code` says what went wrong. */
export interface ApiError {
  code: string;
  message: string;
}

// ── /v1/voice events ─────────────────────────────────────────

/** The first event on the socket. */
export interface SessionStartEvent {
  type: string;
  token: string;
}

/** Any other client event: just its type. */
export interface ClientEvent {
  type: string;
}

export interface VoiceError {
  code: string;
  message: string;
  retryable: boolean;
}

/** Any server event; fields its type doesn't use are absent. */
export interface ServerEvent {
  type: string;
  sequence: number;
  session_id: string;
  conversation_id: string;
  response_id: string;
  status: string;
  text: string;
  transcript: string;
  message_id: string;
  error: VoiceError;
}
