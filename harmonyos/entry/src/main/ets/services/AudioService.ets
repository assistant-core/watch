/**
 * Audio service — microphone capture and playback, both PCM16 mono.
 *
 * The app asks the server for PCM output in hello (no Opus decoder on the
 * watch) and plays it at the rate named in the server's hello reply.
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
  private playbackRate: number = AudioConfig.SAMPLE_RATE;
  private playbackQueue: Uint8Array[] = [];
  private playbackOffset: number = 0;
  private captureFrame: Uint8Array = new Uint8Array(AudioConfig.FRAME_SAMPLES * 2);
  private captureLength: number = 0;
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

      // The capturer picks its own buffer size; send whole 60 ms frames.
      this.audioCapturer.on('readData', (buffer: ArrayBuffer) => {
        if (this.isCapturing) {
          this.queueCaptured(new Uint8Array(buffer));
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

  /** Stop capturing audio and send the last, shorter frame. */
  async stopCapture(): Promise<void> {
    this.isCapturing = false;
    if (this.captureLength > 0 && this.onAudioData) {
      this.onAudioData(this.takeCaptured());
    }
    this.captureLength = 0;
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
    this.captureLength = 0;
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

  private queueCaptured(data: Uint8Array): void {
    let read = 0;
    while (read < data.length) {
      const n = Math.min(data.length - read, this.captureFrame.length - this.captureLength);
      this.captureFrame.set(data.subarray(read, read + n), this.captureLength);
      this.captureLength += n;
      read += n;
      if (this.captureLength === this.captureFrame.length) {
        if (this.onAudioData) {
          this.onAudioData(this.takeCaptured());
        }
      }
    }
  }

  /** Copy out the frame being filled and start a new one. */
  private takeCaptured(): ArrayBuffer {
    const frame = new ArrayBuffer(this.captureLength);
    new Uint8Array(frame).set(this.captureFrame.subarray(0, this.captureLength));
    this.captureLength = 0;
    return frame;
  }

  // ── Audio Playback ─────────────────────────────────────────

  /**
   * Use the sample rate from the server's hello reply. A renderer opened at
   * another rate is released and reopened on the next frame.
   */
  async setPlaybackRate(sampleRate: number): Promise<void> {
    if (sampleRate === this.playbackRate) return;
    this.playbackRate = sampleRate;
    await this.releaseRenderer();
  }

  /** Initialize the audio renderer (speaker), fed from the frame queue. */
  async initRenderer(): Promise<boolean> {
    try {
      const audioStreamInfo: audio.AudioStreamInfo = {
        samplingRate: this.playbackRate === 24000 ?
          audio.AudioSamplingRate.SAMPLE_RATE_24000 : audio.AudioSamplingRate.SAMPLE_RATE_16000,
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
      this.audioRenderer.on('writeData', (buffer: ArrayBuffer) => this.fillPlayback(buffer));
      hilog.info(DOMAIN, TAG, 'AudioRenderer initialized at %{public}d Hz', this.playbackRate);
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init renderer: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  /** Queue one PCM16 mono frame from the server; frames play back to back. */
  async playAudioData(data: ArrayBuffer): Promise<void> {
    this.playbackQueue.push(new Uint8Array(data.slice(0)));
    if (this.isPlaying) return;
    // Set before awaiting: frames arrive without waiting for each other.
    this.isPlaying = true;

    if (!this.audioRenderer) {
      const initialized = await this.initRenderer();
      if (!initialized) {
        this.isPlaying = false;
        return;
      }
    }

    try {
      await this.audioRenderer!.start();
    } catch (err) {
      this.isPlaying = false;
      hilog.error(DOMAIN, TAG, 'Failed to play audio: %{public}s', JSON.stringify(err));
    }
  }

  /** Stop audio playback now and drop queued audio. */
  async stopPlayback(): Promise<void> {
    this.isPlaying = false;
    this.playbackQueue = [];
    this.playbackOffset = 0;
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
    this.playbackQueue = [];
    this.playbackOffset = 0;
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

  /**
   * writeData callback: copy queued frames into the buffer, silence for the
   * rest. The renderer keeps running between replies, so a new reply never
   * races a stop; abort and disconnect stop it.
   */
  private fillPlayback(buffer: ArrayBuffer): audio.AudioDataCallbackResult {
    const out = new Uint8Array(buffer);
    let written = 0;
    while (written < out.length && this.playbackQueue.length > 0) {
      const head = this.playbackQueue[0];
      const n = Math.min(head.length - this.playbackOffset, out.length - written);
      out.set(head.subarray(this.playbackOffset, this.playbackOffset + n), written);
      written += n;
      this.playbackOffset += n;
      if (this.playbackOffset === head.length) {
        this.playbackQueue.shift();
        this.playbackOffset = 0;
      }
    }
    out.fill(0, written);
    return audio.AudioDataCallbackResult.VALID;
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
