import { localized } from '../L10n';
import { cryptoFramework as crypto } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';

export function utf8(value: string): Uint8Array { return new util.TextEncoder().encodeInto(value); }

export function concatenate(parts: Uint8Array[]): Uint8Array {
  const data = new Uint8Array(parts.reduce((size: number, part: Uint8Array) => size + part.length, 0));
  let offset = 0;
  for (const part of parts) { data.set(part, offset); offset += part.length; }
  return data;
}

const empty = new Uint8Array(0);
const zeroSalt = new Uint8Array(32);
const kem = concatenate([utf8('KEM'), new Uint8Array([0, 32])]);
const suite = concatenate([utf8('HPKE'), new Uint8Array([0, 32, 0, 1, 0, 3])]);
const privatePrefix = new Uint8Array([48,46,2,1,0,48,5,6,3,43,101,110,4,34,4,32]);
const publicPrefix = new Uint8Array([48,42,48,5,6,3,43,101,110,3,33,0]);

export async function fingerprint(bytes: Uint8Array): Promise<string> {
  const digest = crypto.createMd('SHA256');
  await digest.update({data: bytes});
  return Array.from((await digest.digest()).data, (value: number) => value.toString(16).padStart(2, '0')).join('');
}

async function mac(key: Uint8Array, parts: Uint8Array[]): Promise<Uint8Array> {
  const hmac = crypto.createMac('SHA256');
  await hmac.init(await crypto.createSymKeyGenerator('HMAC').convertKey({data: key.length ? key : zeroSalt}));
  for (const part of parts) { if (part.length) { await hmac.update({data: part}); } }
  return (await hmac.doFinal()).data;
}

// The Twelve v1 suites only need the first HKDF-SHA256 block.
async function expand(prk: Uint8Array, info: Uint8Array[], length: number): Promise<Uint8Array> {
  return (await mac(prk, info.concat(new Uint8Array([1])))).slice(0, length);
}
async function extractLabel(id: Uint8Array, salt: Uint8Array, label: string, input: Uint8Array): Promise<Uint8Array> {
  return mac(salt, [utf8('HPKE-v1'), id, utf8(label), input]);
}
async function expandLabel(id: Uint8Array, prk: Uint8Array, label: string, context: Uint8Array[], length: number): Promise<Uint8Array> {
  return expand(prk, [new Uint8Array([0, length]), utf8('HPKE-v1'), id, utf8(label)].concat(context), length);
}

async function aead(secret: Uint8Array, nonce: Uint8Array, aad: Uint8Array, data: Uint8Array,
  opening: boolean, chacha: boolean): Promise<Uint8Array> {
  const key = await crypto.createSymKeyGenerator(chacha ? 'ChaCha20' : 'AES256').convertKey({data: secret});
  const cipher = crypto.createCipher(chacha ? 'ChaCha20|Poly1305' : 'AES256|GCM|NoPadding');
  if (opening && data.length < 16) { throw new Error(localized($r('app.string.ui_incomplete_encrypted_data'))); }
  const parameters: crypto.GcmParamsSpec = {
    algName: chacha ? 'Poly1305ParamsSpec' : 'GcmParamsSpec',
    iv: {data: nonce}, aad: {data: aad}, authTag: {data: opening ? data.slice(-16) : empty}
  };
  await cipher.init(opening ? crypto.CryptoMode.DECRYPT_MODE : crypto.CryptoMode.ENCRYPT_MODE, key, parameters);
  const result = (await cipher.doFinal({data: opening ? data.slice(0, -16) : data})).data;
  // Native AEAD returns ciphertext including its tag on encryption.
  if (result.length !== data.length + (opening ? -16 : 16)) { throw new Error(localized($r('app.string.ui_unexpected_encrypted_output_length'))); }
  return result;
}

async function grant(privateKey: crypto.PriKey, peer: Uint8Array, encapsulation: Uint8Array,
  recipient: Uint8Array, info: Uint8Array, message: Uint8Array, opening: boolean): Promise<Uint8Array> {
  if (peer.length !== 32 || recipient.length !== 32 || encapsulation.length !== 32) { throw new Error(localized($r('app.string.ui_invalid_device_public_key'))); }
  const publicKey = (await crypto.createAsyKeyGenerator('X25519').convertKey({data: concatenate([publicPrefix, peer])}, null)).pubKey;
  const dh = (await crypto.createKeyAgreement('X25519').generateSecret(privateKey, publicKey)).data;
  if (dh.length !== 32 || dh.every((byte: number) => byte === 0)) { throw new Error(localized($r('app.string.ui_invalid_device_public_key'))); }
  const eae = await extractLabel(kem, empty, 'eae_prk', dh);
  const shared = await expandLabel(kem, eae, 'shared_secret', [encapsulation, recipient], 32);
  const context = [new Uint8Array([0]), await extractLabel(suite, empty, 'psk_id_hash', empty),
    await extractLabel(suite, empty, 'info_hash', info)];
  const secret = await extractLabel(suite, shared, 'secret', empty);
  const key = await expandLabel(suite, secret, 'key', context, 32);
  const nonce = await expandLabel(suite, secret, 'base_nonce', context, 12);
  return aead(key, nonce, empty, message, opening, true);
}

export interface GrantKeyPair { publicKey: Uint8Array; privateKey: Uint8Array; }
export async function grantKeyPair(): Promise<GrantKeyPair> {
  const pair = await crypto.createAsyKeyGenerator('X25519').generateKeyPair();
  const pub = pair.pubKey.getEncoded().data;
  const pri = pair.priKey.getEncoded().data;
  if (pub.length !== publicPrefix.length + 32 || pri.length !== privatePrefix.length + 32 ||
    !publicPrefix.every((value: number, i: number) => pub[i] === value) ||
    !privatePrefix.every((value: number, i: number) => pri[i] === value)) { throw new Error(localized($r('app.string.ui_invalid_platform_device_key_format'))); }
  return {publicKey: pub.slice(-32), privateKey: pri.slice(-32)};
}

export async function wrapGrant(key: Uint8Array, recipient: Uint8Array, info: Uint8Array): Promise<Uint8Array> {
  if (key.length !== 32) { throw new Error(localized($r('app.string.ui_invalid_album_key'))); }
  const pair = await grantKeyPair();
  try {
    const pri = (await crypto.createAsyKeyGenerator('X25519').convertKey(null,
      {data: concatenate([privatePrefix, pair.privateKey])})).priKey;
    return concatenate([pair.publicKey, await grant(pri, recipient, pair.publicKey, recipient, info, key, false)]);
  } finally { pair.privateKey.fill(0); }
}
export async function unwrapGrant(envelope: Uint8Array, pair: GrantKeyPair, info: Uint8Array, id: string): Promise<Uint8Array> {
  if (envelope.length !== 80 || pair.privateKey.length !== 32) { throw new Error(localized($r('app.string.ui_invalid_device_authorization_envelope'))); }
  const pri = (await crypto.createAsyKeyGenerator('X25519').convertKey(null,
    {data: concatenate([privatePrefix, pair.privateKey])})).priKey;
  const enc = envelope.slice(0, 32);
  const key = await grant(pri, enc, enc, pair.publicKey, info, envelope.slice(32), true);
  if (await fingerprint(key) !== id) { key.fill(0); throw new Error(localized($r('app.string.ui_the_authorized_key_does_not_match_the_album'))); }
  return key;
}

export async function transformMedia(input: string, output: string, size: number, root: Uint8Array,
  context: string, opening: boolean): Promise<number> {
  const width = 1048576 + (opening ? 48 : 0);
  const frames = Math.ceil(size / width);
  const plainSize = opening ? size - frames * 48 : size;
  if (root.length !== 32 || !Number.isSafeInteger(size) || size < 1 || size > 2147483648 ||
    plainSize <= (frames - 1) * 1048576) { throw new Error(localized($r('app.string.ui_invalid_encrypted_media_length'))); }
  const prefix = 'Twelve/v1/' + context + '/' + plainSize + '/';
  const prk = await mac(zeroSalt, [root]);
  const content = await expand(prk, [utf8(prefix + 'content')], 32);
  const frame = await expand(prk, [utf8(prefix + 'frame')], 32);
  const source = await fs.open(input, fs.OpenMode.READ_ONLY);
  try {
    const target = await fs.open(output, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    try {
      if ((await fs.stat(source.fd)).size !== size) { throw new Error(localized($r('app.string.ui_original_file_length_changed'))); }
      for (let i = 0; i < frames; i++) {
        const length = Math.min(width, size - i * width);
        const bytes = new ArrayBuffer(length);
        if (await fs.read(source.fd, bytes, {offset: i * width, length: length}) !== length) { throw new Error(localized($r('app.string.ui_couldnt_read_the_complete_original'))); }
        const data = new Uint8Array(bytes);
        const aad = utf8(prefix + i);
        const salt = opening ? data.slice(0, 32) : await mac(content, [aad, data]);
        const key = await expand(await mac(salt, [frame]), [aad], 32);
        const sealed = await aead(key, new Uint8Array(12), aad, opening ? data.slice(32) : data, opening, false);
        const result = opening ? sealed : concatenate([salt, sealed]);
        if (await fs.write(target.fd, result.buffer) !== result.byteLength) { throw new Error(localized($r('app.string.ui_couldnt_finish_writing_encrypted_media'))); }
      }
    } catch (e) {
      try { await fs.unlink(output); } catch {}
      throw e as Error;
    } finally { await fs.close(target); }
  } finally { await fs.close(source); }
  return opening ? plainSize : size + frames * 48;
}
