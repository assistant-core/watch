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

/** Listening mode sent in the listen message. */
export enum VoiceListenMode {
  MANUAL = 'manual',
  AUTO = 'auto',
  REALTIME = 'realtime',
}

// ── Shared types ─────────────────────────────────────────────

export interface AudioParams {
  format: string;
  sample_rate: number;
  channels: number;
  frame_duration: number;
}

/** audio_params in our hello: what we send, plus the format we want back. */
export interface HelloAudioParams {
  format: string;
  sample_rate: number;
  channels: number;
  frame_duration: number;
  output_format: string;
}

export interface Features {
  mcp: boolean;
  contract: number;
}

// ── Client → Server messages ─────────────────────────────────

/** Hello handshake sent after WebSocket open. */
export interface HelloMessage {
  type: string;
  audio_params: HelloAudioParams;
  features: Features;
}

/** Listen control message (start / stop / detect). */
export interface ListenMessage {
  type: string;
  state: string;
  mode: string;
  session_id: string;
  text: string;
}

/** Abort message to cancel TTS playback. */
export interface AbortMessage {
  type: string;
  session_id: string;
  reason: string;
}

// ── Server → Client messages (parsed via ServerMessage) ──────

/** Session token response from REST API. */
export interface SessionTokenResponse {
  token: string;
  expires_in: number;
  websocket_url: string;
  assistant_id: string;
}
