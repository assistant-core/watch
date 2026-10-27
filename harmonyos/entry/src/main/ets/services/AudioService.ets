/**
 * Audio service — microphone capture (PCM) and audio playback.
 *
 * Phase 1: Captures PCM audio from mic and sends via WebSocket.
 *          Receives OPUS audio from server — buffered for future decode.
 * Phase 2: Add OPUS encode/decode via native binding or WASM.
 */
import { audio } from '@kit.AudioKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AudioConfig } from '../config/VoiceConfig';

const TAG = 'AudioService';
const DOMAIN = 0x0002;

/** Callback when PCM audio data is captured from mic. */
export type AudioDataCallback = (data: ArrayBuffer) => void;

export class AudioService {
  private audioCapturer: audio.AudioCapturer | null = null;
  private audioRenderer: audio.AudioRenderer | null = null;
  private isCapturing: boolean = false;
  private isPlaying: boolean = false;
  private onAudioData: AudioDataCallback | null = null;

  /** Register callback for captured audio data. */
  setAudioDataCallback(callback: AudioDataCallback): void {
    this.onAudioData = callback;
  }

  // ── Microphone Capture ─────────────────────────────────────

  /** Initialize the audio capturer (microphone). */
  async initCapturer(): Promise<boolean> {
    try {
      const audioStreamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW,
      };

      const audioCapturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0,
      };

      const audioCapturerOptions: audio.AudioCapturerOptions = {
        streamInfo: audioStreamInfo,
        capturerInfo: audioCapturerInfo,
      };

      this.audioCapturer = await audio.createAudioCapturer(audioCapturerOptions);
      hilog.info(DOMAIN, TAG, 'AudioCapturer initialized successfully');

      // Set up read data callback
      this.audioCapturer.on('readData', (buffer: ArrayBuffer) => {
        if (this.isCapturing && this.onAudioData) {
          this.onAudioData(buffer);
        }
      });

      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init capturer: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  /** Start capturing audio from microphone. */
  async startCapture(): Promise<boolean> {
    if (!this.audioCapturer) {
      const initialized = await this.initCapturer();
      if (!initialized) return false;
    }

    try {
      await this.audioCapturer!.start();
      this.isCapturing = true;
      hilog.info(DOMAIN, TAG, 'Audio capture started');
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to start capture: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  /** Stop capturing audio. */
  async stopCapture(): Promise<void> {
    this.isCapturing = false;
    if (this.audioCapturer) {
      try {
        await this.audioCapturer.stop();
        hilog.info(DOMAIN, TAG, 'Audio capture stopped');
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'Failed to stop capture: %{public}s', JSON.stringify(err));
      }
    }
  }

  /** Release capturer resources. */
  async releaseCapturer(): Promise<void> {
    this.isCapturing = false;
    if (this.audioCapturer) {
      try {
        await this.audioCapturer.release();
        this.audioCapturer = null;
        hilog.info(DOMAIN, TAG, 'AudioCapturer released');
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'Failed to release capturer: %{public}s', JSON.stringify(err));
      }
    }
  }

  // ── Audio Playback ─────────────────────────────────────────

  /** Initialize the audio renderer (speaker). */
  async initRenderer(): Promise<boolean> {
    try {
      const audioStreamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW,
      };

      const audioRendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_VOICE_ASSISTANT,
        rendererFlags: 0,
      };

      const audioRendererOptions: audio.AudioRendererOptions = {
        streamInfo: audioStreamInfo,
        rendererInfo: audioRendererInfo,
      };

      this.audioRenderer = await audio.createAudioRenderer(audioRendererOptions);
      hilog.info(DOMAIN, TAG, 'AudioRenderer initialized successfully');
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init renderer: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  /**
   * Queue audio data for playback.
   *
   * Phase 1: Expects PCM 16kHz mono S16LE data.
   * Phase 2: Will accept OPUS data and decode before playback.
   */
  async playAudioData(data: ArrayBuffer): Promise<void> {
    if (!this.audioRenderer) {
      const initialized = await this.initRenderer();
      if (!initialized) return;
    }

    try {
      if (!this.isPlaying) {
        await this.audioRenderer!.start();
        this.isPlaying = true;
      }
      await this.audioRenderer!.write(data);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to play audio: %{public}s', JSON.stringify(err));
    }
  }

  /** Stop audio playback. */
  async stopPlayback(): Promise<void> {
    this.isPlaying = false;
    if (this.audioRenderer) {
      try {
        await this.audioRenderer.stop();
        hilog.info(DOMAIN, TAG, 'Audio playback stopped');
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'Failed to stop playback: %{public}s', JSON.stringify(err));
      }
    }
  }

  /** Release renderer resources. */
  async releaseRenderer(): Promise<void> {
    this.isPlaying = false;
    if (this.audioRenderer) {
      try {
        await this.audioRenderer.release();
        this.audioRenderer = null;
        hilog.info(DOMAIN, TAG, 'AudioRenderer released');
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'Failed to release renderer: %{public}s', JSON.stringify(err));
      }
    }
  }

  // ── Lifecycle ──────────────────────────────────────────────

  /** Release all audio resources. */
  async releaseAll(): Promise<void> {
    await this.releaseCapturer();
    await this.releaseRenderer();
  }

  /** Get current capture state. */
  getIsCapturing(): boolean {
    return this.isCapturing;
  }

  /** Get current playback state. */
  getIsPlaying(): boolean {
    return this.isPlaying;
  }
}
