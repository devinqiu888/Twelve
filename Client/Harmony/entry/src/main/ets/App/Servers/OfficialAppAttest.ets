import { localized } from '../L10n';
import { huks } from '@kit.UniversalKeystoreKit';
import { safetyDetect } from '@kit.DeviceSecurityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { taskpool, util } from '@kit.ArkTS';
import { json } from '../CloudStorage/TwelveAPI';
import { Instance, supportsShortAdmission } from './AlbumServer';

interface Challenge { nonce: string; expires: number; }
interface Registration { keyID: string; nonce: string; certChain: string[]; integrityJWS: string; signature: string; }
interface Registered { registered: boolean; }
interface Admitted { admitted: boolean; }

const encoding = new util.Base64Helper();
const encoder = new util.TextEncoder();
const options: huks.HuksOptions = { properties: [] };
const signing: huks.HuksParam[] = [
  { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_ECC },
  { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN },
  { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA256 }
];

async function digest(bytes: Uint8Array): Promise<string> {
  const hash = cryptoFramework.createMd('SHA256');
  if (bytes.length) { await hash.update({ data: bytes }); }
  return Array.from((await hash.digest()).data).map((b: number) => b.toString(16).padStart(2, '0')).join('');
}

async function sign(alias: string, fields: string[]): Promise<string> {
  const session = await huks.initSession(alias, { properties: signing });
  try {
    const signed = await huks.finishSession(session.handle, {
      properties: signing, inData: encoder.encodeInto(JSON.stringify(fields))
    });
    if (!signed.outData?.length || signed.outData[0] !== 0x30) { throw new Error(localized($r('app.string.ui_invalid_device_signature_format'))); }
    return encoding.encodeToStringSync(signed.outData);
  } catch (error) {
    try { await huks.abortSession(session.handle, options); } catch {}
    throw error as Error;
  }
}

async function challenge(root: string, token: string, keyID: string, purpose: string): Promise<Challenge> {
  const body: Record<string, string> = { 'purpose': purpose, 'keyID': keyID };
  const c = await json<Challenge>(root + '/challenge', 'POST', token, '', JSON.stringify(body), { 'Twelve-Harmony-Proof': 'sysintegrity-v1' }, 200);
  if (!c || typeof c.nonce !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(c.nonce) ||
    encoding.encodeToStringSync(encoding.decodeSync(c.nonce)) !== c.nonce ||
    !Number.isSafeInteger(c.expires) || c.expires <= Date.now()) { throw new Error(localized($r('app.string.ui_the_device_verification_challenge_is_invalid_or_expired'))); }
  return c;
}

@Concurrent
async function checkIntegrity(nonce: string): Promise<string> {
  return (await safetyDetect.checkSysIntegrity({ nonce: nonce })).result;
}

export async function redeemAttested(s: Instance, token: string, body: string): Promise<void> {
  if (!supportsShortAdmission(s) || !s.harmonyAdmissionInstance) { throw new Error(localized($r('app.string.ui_the_service_has_not_enabled_device_attestation'))); }
  const root = s.api + '/admission/v2/harmony';
  const member = await digest(encoder.encodeInto(token));
  const alias = 'Twelve.HarmonyAdmission.' + member;
  if (!await huks.hasKeyItem(alias, options)) {
    const properties = signing.slice();
    properties.push({ tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_ECC_KEY_SIZE_256 });
    await huks.generateKeyItem(alias, { properties: properties });
  }
  const key = (await huks.exportKeyItem(alias, options)).outData;
  if (!key?.length) { throw new Error(localized($r('app.string.ui_couldnt_read_the_device_verification_public_key'))); }
  const keyID = await digest(key);
  const prefix = ['Twelve/harmony-admission/v1', s.harmonyAdmissionInstance, member];
  const register = await challenge(root, token, keyID, 'register');
  const attested = await huks.anonAttestKeyItem(alias, { properties: [
    { tag: huks.HuksTag.HUKS_TAG_ATTESTATION_CHALLENGE, value: encoding.decodeSync(register.nonce) }
  ] });
  if (!attested.certChains?.length) { throw new Error(localized($r('app.string.ui_the_device_did_not_return_key_attestation'))); }
  const chain = attested.certChains.map((cert: string) => cert.replace(/-----BEGIN CERTIFICATE-----|-----END CERTIFICATE-----|\s/g, ''));
  const integrity = await taskpool.execute(checkIntegrity, register.nonce) as string;
  if (!integrity || register.expires <= Date.now()) { throw new Error(localized($r('app.string.ui_device_attestation_is_unavailable_or_expired'))); }
  const registration: Registration = { keyID: keyID, nonce: register.nonce, certChain: chain, integrityJWS: integrity,
    signature: await sign(alias, prefix.concat(['register', keyID, register.nonce, await digest(new Uint8Array(0))])) };
  const receipt = await json<Registered>(root + '/register', 'POST', token, '', JSON.stringify(registration), { 'Twelve-Harmony-Proof': 'sysintegrity-v1' }, 200);
  if (receipt?.registered !== true) { throw new Error(localized($r('app.string.ui_the_service_did_not_confirm_device_verification'))); }
  const redeem = await challenge(root, token, keyID, 'redeem');
  const signature = await sign(alias, prefix.concat(['redeem', keyID, redeem.nonce, await digest(encoder.encodeInto(body))]));
  const admitted = await json<Admitted>(root + '/redeem', 'POST', token, '', body, {
    'Twelve-Harmony-Proof': 'sysintegrity-v1', 'Twelve-Harmony-Key': keyID, 'Twelve-Harmony-Nonce': redeem.nonce, 'Twelve-Harmony-Signature': signature
  }, 200);
  if (admitted?.admitted !== true) { throw new Error(localized($r('app.string.ui_the_service_did_not_confirm_harmonyos_device_registration_2'))); }
}
