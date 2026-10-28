/**
 * Voice configuration — audio params, server endpoints, auth settings.
 * Mirrors assistant-web/src/lib/config/voice-config.ts
 *
 * ArkTS requires explicit class/interface types for all object literals.
 */
import BuildProfile from 'BuildProfile';
import { AudioFormat, VoiceSessionRequest } from '../models/VoiceModels';

/** Audio capture/playback parameters. */
export class AudioConfig {
  static readonly SAMPLE_RATE: number = 16000;
  static readonly CHANNELS: number = 1;
  static readonly FRAME_DURATION_MS: number = 60;
  static readonly FRAME_SAMPLES: number = 960;
  /** PCM16 little-endian both ways: no Opus decoder on the watch. */
  static readonly CODEC: string = 'pcm_s16le';
  static readonly BITS_PER_SAMPLE: number = 16;
}

/** Server connection settings. */
export class ServerConfig {
  /** Per build mode, from entry/build-profile.json5. */
  static readonly BASE_URL: string = BuildProfile.BASE_URL;
  static readonly VOICE_SESSION_PATH: string = '/voice/device-sessions';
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

/** PCM16 mono at 16 kHz, the format of the microphone and of replies. */
export function pcmFormat(): AudioFormat {
  const format: AudioFormat = {
    codec: AudioConfig.CODEC,
    sample_rate_hz: AudioConfig.SAMPLE_RATE,
    channels: AudioConfig.CHANNELS,
  };
  return format;
}

/** Hold to talk: the watch ends each turn itself (`manual`). */
export function buildSessionRequest(): VoiceSessionRequest {
  const request: VoiceSessionRequest = {
    mode: 'standard',
    turn_detection: 'manual',
    input_audio_format: pcmFormat(),
    output_audio_format: pcmFormat(),
  };
  return request;
}
