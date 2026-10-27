/**
 * Voice configuration — audio params, server endpoints, auth settings.
 * Mirrors assistant-web/src/lib/config/voice-config.ts
 *
 * ArkTS requires explicit class/interface types for all object literals.
 */
import BuildProfile from 'BuildProfile';
import { Features, HelloAudioParams, HelloMessage } from '../models/VoiceModels';

/** Audio capture/playback parameters. */
export class AudioConfig {
  static readonly SAMPLE_RATE: number = 16000;
  static readonly CHANNELS: number = 1;
  static readonly FRAME_DURATION_MS: number = 60;
  static readonly FRAME_SAMPLES: number = 960;
  static readonly FORMAT: string = 'pcm';
  /** No Opus decoder on the watch, so the server sends raw PCM16. */
  static readonly OUTPUT_FORMAT: string = 'pcm';
  static readonly BITS_PER_SAMPLE: number = 16;
}

/** Server connection settings. */
export class ServerConfig {
  /** Per build mode, from entry/build-profile.json5. */
  static readonly BASE_URL: string = BuildProfile.BASE_URL;
  static readonly SESSION_TOKEN_PATH: string = '/voice/device-session-token';
  static readonly RECONNECT_ATTEMPTS: number = 3;
  static readonly RECONNECT_DELAY_MS: number = 2000;
  static readonly CONNECTION_TIMEOUT_MS: number = 10000;
}

/**
 * Authentication configuration.
 * The device credential is loaded from TokenStorage after pairing.
 * These fields serve as the in-memory cache for the current session.
 */
export class AuthConfig {
  static DEVICE_ID: string = '';
  static DEVICE_SECRET: string = '';
  static ASSISTANT_ID: string = '';

  /** Check if credentials are available. */
  static hasCredentials(): boolean {
    return AuthConfig.DEVICE_ID.length > 0 &&
      AuthConfig.DEVICE_SECRET.length > 0;
  }
}

/** Watch contract version (assistant-server docs/voice/watch.md, protocol/CONTRACT.md). */
export const CONTRACT_VERSION: number = 1;

/** Build default audio_params for the WebSocket hello message. */
export function getDefaultAudioParams(): HelloAudioParams {
  const params: HelloAudioParams = {
    format: AudioConfig.FORMAT,
    sample_rate: AudioConfig.SAMPLE_RATE,
    channels: AudioConfig.CHANNELS,
    frame_duration: AudioConfig.FRAME_DURATION_MS,
    output_format: AudioConfig.OUTPUT_FORMAT,
  };
  return params;
}

/** The hello the watch sends once the WebSocket opens. */
export function buildHello(): HelloMessage {
  const features: Features = { mcp: false, contract: CONTRACT_VERSION };
  const hello: HelloMessage = {
    type: 'hello',
    audio_params: getDefaultAudioParams(),
    features: features,
  };
  return hello;
}
