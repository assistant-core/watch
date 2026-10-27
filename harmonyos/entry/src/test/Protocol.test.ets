import { describe, it, expect } from '@ohos/hypium';
import { buildHello } from '../main/ets/config/VoiceConfig';
import { PairingInitResult, parseTokenResponse } from '../main/ets/services/PairingService';
import { playbackParams, ServerMessage } from '../main/ets/services/WebSocketService';
import { SessionTokenResponse } from '../main/ets/models/VoiceModels';
import { FIXTURES } from './Fixtures';

function fixture(name: string): string {
  return FIXTURES.get(name) as string;
}

/** Checks the watch's models against the examples in the server's watch contract. */
export default function protocolTest() {
  describe('pairing', () => {
    it('reads the code to show', 0, () => {
      const init = JSON.parse(fixture('pair_init_response')) as PairingInitResult;
      expect(init.user_code).assertEqual('BCDF-GHJK');
      expect(init.device_code.length > 0).assertTrue();
      expect(init.expires_in).assertEqual(300);
      expect(init.interval).assertEqual(5);
    });

    it('reads the credential', 0, () => {
      const result = parseTokenResponse(200, fixture('pair_token_response'));
      expect(result.status).assertEqual('paired');
      expect(result.deviceId).assertEqual('0b6c1e3a-4f1d-4c8e-9a51-2f7d0c9e6b11');
      expect(result.deviceSecret.length > 0).assertTrue();
      expect(result.assistantId).assertEqual('6a2f9b0e-1c3d-4e5f-8a7b-9c0d1e2f3a4b');
    });

    it('keeps asking while the code is pending', 0, () => {
      expect(parseTokenResponse(400, fixture('pair_token_pending')).status).assertEqual('pending');
    });

    it('stops when the code expired', 0, () => {
      expect(parseTokenResponse(400, fixture('pair_token_expired')).status).assertEqual('expired');
    });

    it('keeps asking on a rate limit or server error', 0, () => {
      expect(parseTokenResponse(429, '').status).assertEqual('pending');
      expect(parseTokenResponse(503, '').status).assertEqual('pending');
    });
  });

  describe('voice', () => {
    it('reads the voice token', 0, () => {
      const token = JSON.parse(fixture('device_session_token_response')) as SessionTokenResponse;
      expect(token.token.length > 0).assertTrue();
      expect(token.websocket_url).assertEqual('wss://api.assistantcore.com/voice/ws?from=watch');
      expect(token.assistant_id).assertEqual('6a2f9b0e-1c3d-4e5f-8a7b-9c0d1e2f3a4b');
    });

    it('sends the hello in the contract', 0, () => {
      expect(JSON.stringify(buildHello())).assertEqual(JSON.stringify(JSON.parse(fixture('hello_request'))));
    });

    it('plays at the rate in the server hello', 0, () => {
      const hello = JSON.parse(fixture('hello_response')) as ServerMessage;
      const params = playbackParams(hello);
      expect(params === null).assertFalse();
      expect(params?.sample_rate).assertEqual(16000);
      expect(params?.channels).assertEqual(1);
    });

    it('refuses a hello that would send Opus', 0, () => {
      const hello = JSON.parse(fixture('hello_response')) as ServerMessage;
      hello.audio_params.format = 'opus';
      expect(playbackParams(hello) === null).assertTrue();
    });
  });
}
