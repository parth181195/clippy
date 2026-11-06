// Reference vectors for the sync wire, from v0.4.2's own compiled sync code
// (desktop/dist-electron/sync, built from desktop/electron at v0.4.2) and the
// libsodium-wrappers it ships. Plain Node, no Electron:
//   node tool/it/make_sync_vectors.mjs > test/sync/fixtures/vectors.json
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const desktop = path.resolve(here, '../../../desktop');
const require = createRequire(path.join(desktop, 'package.json'));
const sodium = require('libsodium-wrappers');
await sodium.ready;
const crypto = require(path.join(desktop, 'dist-electron/sync/crypto.js'));
const pairing = require(path.join(desktop, 'dist-electron/sync/pairing.js'));
const protocol = require(path.join(desktop, 'dist-electron/sync/protocol.js'));
await crypto.initCrypto();

const psk = Uint8Array.from({ length: 32 }, (_, i) => i + 1);
const nonce = Uint8Array.from({ length: 24 }, (_, i) => 0xa0 + i);
const seed = Uint8Array.from({ length: 32 }, (_, i) => 0x40 + i);
const b64 = (b) => sodium.to_base64(b, sodium.base64_variants.ORIGINAL);

// encryptEnvelope draws a random nonce; the same construction with a fixed one.
const env = { ...protocol.makeEnvelope('clipboard', 'CLIP_NEW', { kind: 'text', mime: 'text/plain', preview: 'héllo', hash: 'ab', content_inline: b64(new TextEncoder().encode('héllo')) }), id: '6f1c2a4e-1b2c-4d3e-8f40-0123456789ab', ts: 1735000000000 };
const plain = new TextEncoder().encode(JSON.stringify(env));
const ct = sodium.crypto_secretbox_easy(plain, nonce, psk);
const frame = b64(new Uint8Array([...nonce, ...ct]));
const opened = crypto.decryptEnvelope(psk, frame);
if (!opened || new TextDecoder().decode(opened) !== JSON.stringify(env)) throw new Error('decryptEnvelope disagrees');
// A frame encryptEnvelope made itself (random nonce): Dart must open it too.
const randomFrame = crypto.encryptEnvelope(psk, plain);

const kp = sodium.crypto_sign_seed_keypair(seed);
const signed = 'phone-1|1735000000000|AAECAwQFBgcICQoLDA0ODw==';
const signature = sodium.crypto_sign_detached(new TextEncoder().encode(signed), kp.privateKey);

const payload = { ...pairing.makePairingPayload({ deviceName: 'studio', deviceId: 'clippy-desktop-0123456789abcdef', port: 43117, psk, pubkey: kp.publicKey }), host: '192.168.1.42', ts: 1735000000000, qr_id: '00112233445566778899aabbccddeeff' };

console.log(JSON.stringify({
  psk: b64(psk), nonce: b64(nonce), envelope_json: JSON.stringify(env), frame, random_frame: randomFrame,
  seed: b64(seed), public_key: b64(kp.publicKey), signed, signature: b64(signature),
  pairing_json: JSON.stringify(payload), short_code: pairing.payloadToShortCode(payload),
}, null, 2));
