import { localized } from '../L10n';
import { redeemAttested } from './OfficialAppAttest';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { Failure, json, Session } from '../CloudStorage/TwelveAPI';
import { Instance, official, supportsShortAdmission } from './AlbumServer';

interface Ticket { token: string; }
interface Grant extends Ticket { member: string; expiresAt: number; }
interface SMSResult { success: boolean; }
function hex(bytes: Uint8Array): string {
  return Array.from(bytes).map((b: number) => b.toString(16).padStart(2, '0')).join('');
}
async function deviceAlias(api:string):Promise<Uint8Array>{
  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: new util.TextEncoder().encodeInto(api) });
  return (await md.digest()).data;
}
export async function knownDevice(api:string):Promise<boolean>{
  const query:asset.AssetMap=new Map();query.set(asset.Tag.ALIAS,await deviceAlias(api));
  try {return (await asset.query(query)).length>0;}catch(e){if((e as BusinessError).code===asset.ErrorCode.NOT_FOUND){return false;}throw new Error(localized($r('app.string.ui_couldnt_read_local_device_identity')));}
}
async function identity(api: string, persistent: boolean = false): Promise<string> {
  const alias=await deviceAlias(api);
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, alias); query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const row = (await asset.query(query))[0]; return hex(row.get(asset.Tag.SECRET) as Uint8Array);
  } catch (e) { if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) { throw new Error(localized($r('app.string.ui_couldnt_read_local_device_identity'))); } }
  const bytes = (await cryptoFramework.createRandom().generateRandom(32)).data;
  const record: asset.AssetMap = new Map(); record.set(asset.Tag.ALIAS, alias); record.set(asset.Tag.SECRET, bytes);
  if (persistent) { record.set(asset.Tag.IS_PERSISTENT,true); }
  await asset.add(record); return hex(bytes);
}
interface AdmissionResult { admitted:boolean; }
export function normalizeShortCode(input: string): string {
  return input.replace(/^[\x09-\x0d ]+|[\x09-\x0d ]+$/g, '')
    .replace(/[a-z]/g, (letter: string) => letter.toUpperCase());
}
export function validShortCode(code: string): boolean {
  return code.length === 5 && /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]+$/.test(code);
}
export function admissionCandidate(): Promise<string> { return identity(official + '#device-admission-v2'); }
export async function admitShortOfficial(s: Instance, rawCode: string): Promise<Session> {
  if (!supportsShortAdmission(s)) { throw new Error(localized($r('app.string.ui_the_official_service_is_not_accepting_five_character_invitation_codes'))); }
  const code = normalizeShortCode(rawCode);
  if (!validShortCode(code)) { throw new Error(localized($r('app.string.ui_enter_a_valid_five_character_device_invitation_code'))); }
  // Keep the candidate across retries, including when a successful response is lost.
  const token = await admissionCandidate();
  const body: Record<string, string> = { 'code': code };
  await redeemAttested(s, token, JSON.stringify(body));
  const bytes = new Uint8Array(32);
  for (let i = 0; i < bytes.length; i++) { bytes[i] = parseInt(token.slice(i * 2, i * 2 + 2), 16); }
  await saveAdmission(s, bytes);
  return new Session(s, token, '');
}
export async function admitOfficial(s:Instance, code:string):Promise<Session> {
  if (s.api !== official || s.auth !== 'device' || !s.harmonyAdmission || supportsShortAdmission(s)) {
    throw new Error(localized($r('app.string.ui_the_official_service_does_not_support_legacy_device_registration')));
  }
  if (!/^[a-f0-9]{32}$/.test(code)) { throw new Error(localized($r('app.string.ui_enter_a_valid_device_invitation_code'))); }
  const tag=await identity(s.api+'#harmony-device-v1',true);
  const encoder=new util.TextEncoder();
  const key=await cryptoFramework.createSymKeyGenerator('HMAC').convertKey({data:encoder.encodeInto(code)});
  const mac=cryptoFramework.createMac('SHA256');
  await mac.init(key);
  await mac.update({data:encoder.encodeInto('Twelve/harmony-admission/v1/'+tag)});
  const bytes=(await mac.doFinal()).data;
  const session=new Session(s,hex(bytes),'');
  const body:Record<string,string>={ 'code':code, 'harmonyDevice':tag };
  const result=await session.call<AdmissionResult>('/admission/harmony','POST',JSON.stringify(body));
  if(result.admitted!==true){throw new Error(localized($r('app.string.ui_the_service_did_not_confirm_harmonyos_device_registration')));}
  await saveAdmission(s, bytes);
  return session;
}
async function saveAdmission(s: Instance, bytes: Uint8Array): Promise<void> {
  const record:asset.AssetMap=new Map();
  record.set(asset.Tag.ALIAS,await deviceAlias(s.api)); record.set(asset.Tag.SECRET,bytes);
  record.set(asset.Tag.CONFLICT_RESOLUTION,asset.ConflictResolution.OVERWRITE);
  try{await asset.add(record);}catch{throw new Error(localized($r('app.string.ui_device_approved_but_the_credentials_could_not_be_saved_try')));}
}
export async function sendSMS(phone: string): Promise<void> {
  if (!/^\+[1-9][0-9]{6,14}$/.test(phone)) { throw new Error(localized($r('app.string.ui_enter_a_phone_number_with_country_code'))); }
  const body: Record<string,string> = { 'phoneNumber': phone };
  const result = await json<SMSResult>('https://api.example.com/api/auth/phone/send-code','POST','','',JSON.stringify(body));
  if (!result.success) { throw new Error(localized($r('app.string.ui_couldnt_send_verification_code'))); }
}
export async function login(s: Instance, password: string, phone: string, code: string): Promise<Session> {
  return loginWithConnection(s, await connectionPass(s,password), phone, code);
}
export async function connectionPass(s: Instance, password: string): Promise<string> {
  if (!s.password) { return ""; }
  const pw: Record<string,string> = { "password": password };
  return (await json<Ticket>(s.api + "/connection","POST","","",JSON.stringify(pw))).token;
}
export async function loginWithConnection(s: Instance, pass: string, phone: string, code: string): Promise<Session> {
  if (s.auth === 'device') { return new Session(s, await identity(s.api), pass); }
  const token=await credential(s,phone,code);
  const audience: Record<string,string> = { 'audience': s.api };
  const grant = await json<Grant>(s.authority + '/api/auth/friend-album/session','POST',token,'',JSON.stringify(audience));
  if (!/^fa1\.[a-f0-9]{64}$/.test(grant.token) || !/^[a-f0-9]{64}$/.test(grant.member) ||
    !(grant.expiresAt > Date.now()/1000)) { throw new Error(localized($r('app.string.ui_invalid_album_sign_in_credentials'))); }
  return new Session(s,grant.token,pass,grant.member);
}
async function credential(s:Instance,phone:string,code:string):Promise<string>{
  let token = code;
  if (s.auth === 'feedmebro-v1') {
    if (!/^\+[1-9][0-9]{6,14}$/.test(phone) || !/^\d{6}$/.test(code)) { throw new Error(localized($r('app.string.ui_check_your_phone_number_and_verification_code'))); }
    const sms: Record<string,string> = { 'phoneNumber': phone, 'code': code };
    token = (await json<Ticket>('https://api.example.com/api/auth/phone/verify','POST','','',JSON.stringify(sms))).token;
  } else if (!/^fac_[a-f0-9]{64}$/.test(code)) { throw new Error(localized($r('app.string.ui_invalid_personal_sign_in_code_format'))); }
  return token;
}
interface Proof {proof:string}
export async function adminProof(s:Instance,scope:string,phone:string,code:string):Promise<string>{
  if(s.auth==='device'){throw new Error(localized($r('app.string.ui_this_service_does_not_support_account_authentication')));}
  try {
    const token = await credential(s, phone, code);
    const input: Record<string, string> = { 'scope': scope, 'audience': s.api };
    return (await json<Proof>(s.authority + '/api/auth/friend-album/admin-proof', 'POST', token, '', JSON.stringify(input))).proof;
  } catch (error) {
    if (error instanceof Failure && error.status === 401) {
      throw new Error(s.auth === 'feedmebro-v1' ? localized($r('app.string.ui_account_verification_failed_check_your_phone_number_and_verification_code')) : localized($r('app.string.ui_account_verification_failed_check_your_personal_sign_in_code_and')));
    }
    throw error as Error;
  }
}
