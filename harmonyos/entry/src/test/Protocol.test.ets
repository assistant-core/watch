import { describe, it, expect } from '@ohos/hypium';
import { buildSessionRequest } from '../main/ets/config/VoiceConfig';
import { PairingInitResult, parseTokenResponse } from '../main/ets/services/PairingService';
import { clientEvent, errorCode, sessionStart } from '../main/ets/services/WebSocketService';
import { ServerEvent, VoiceSessionGrant } from '../main/ets/models/VoiceModels';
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
    it('asks for the session in the contract', 0, () => {
      expect(JSON.stringify(buildSessionRequest()))
        .assertEqual(JSON.stringify(JSON.parse(fixture('voice_session_request'))));
    });

    it('reads the session grant', 0, () => {
      const grant = JSON.parse(fixture('voice_session_grant')) as VoiceSessionGrant;
      expect(grant.token.length > 0).assertTrue();
      expect(grant.websocket_url).assertEqual('wss://api.assistantcore.com/v1/voice');
    });

    it('reads why a session was refused', 0, () => {
      expect(errorCode(fixture('voice_session_error'))).assertEqual('VOICE_DISABLED');
      expect(errorCode('<html>')).assertEqual('');
      expect(errorCode('{"detail":"Not Found"}')).assertEqual('');
    });

    it('sends the events in the contract', 0, () => {
      expect(JSON.stringify(sessionStart('q8XvA2…')))
        .assertEqual(JSON.stringify(JSON.parse(fixture('session_start'))));
      expect(JSON.stringify(clientEvent('input_audio.start')))
        .assertEqual(JSON.stringify(JSON.parse(fixture('input_audio_start'))));
      expect(JSON.stringify(clientEvent('input_audio.commit')))
        .assertEqual(JSON.stringify(JSON.parse(fixture('input_audio_commit'))));
      expect(JSON.stringify(clientEvent('response.cancel')))
        .assertEqual(JSON.stringify(JSON.parse(fixture('response_cancel'))));
    });

    it('reads the server events it acts on', 0, () => {
      const created = JSON.parse(fixture('session_created')) as ServerEvent;
      expect(created.session_id).assertEqual('sess_5f0c2a9e8b7d4c3a9e1f2b6d7c8a9e0f');
      const started = JSON.parse(fixture('output_audio_started')) as ServerEvent;
      const completed = JSON.parse(fixture('response_completed')) as ServerEvent;
      expect(completed.response_id).assertEqual(started.response_id);
      expect(completed.status).assertEqual('completed');
      expect(completed.message_id.length > 0).assertTrue();
      const error = JSON.parse(fixture('error_event')) as ServerEvent;
      expect(error.error.code).assertEqual('NO_SPEECH');
    });
  });
}
