import { localized } from '../L10n';
import { transport } from '../CloudStorage/TwelveAPI';
import { rcp } from '@kit.RemoteCommunicationKit';

export const official = 'https://twelve.example.com/friend-albums';
export interface Capabilities { dissolveAlbum?: boolean; deletePhoto?: boolean; leaveAlbum?: boolean; }
export interface Instance { api: string; files: string; invites: string; name: string; auth: string; authority: string; password: boolean; harmonyAdmission?: boolean; harmonyAdmissionProof?: string; harmonyAdmissionInstance?: string; deviceAdmissionPolicy?: string; deviceAdmissionCode?: string; capabilities?: Capabilities; }
interface Directory {
  harmonyAdmission?: number;
  harmonyAdmissionProof?: string;
  harmonyAdmissionInstance?: string;
  deviceAdmissionPolicy?: string;
  deviceAdmissionCode?: string;
  capabilities?: Capabilities;
  authentication?: string;
  authenticationBaseURL?: string;
  connectionPassword?: number;
  service: string;
  version: number;
  name: string;
  storage: string;
  transferBaseURL: string;
  invitationBaseURL: string;
}
export function supportsShortAdmission(instance: Instance | null): boolean {
  return instance?.api === official && instance.auth === 'device' && !instance.password &&
    instance.harmonyAdmissionProof === 'huks-sysintegrity-v1' && !!instance.harmonyAdmissionInstance &&
    instance.deviceAdmissionCode === 'short-v2' && instance.deviceAdmissionPolicy === 'short-only';
}
export function officialInvitation(raw: string): boolean {
  const url = raw.trim();
  const prefix = official.slice(0, -'/friend-albums'.length) + '/a/';
  if (url.startsWith(prefix)) { return /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(url.slice(prefix.length)); }
  const match = /^friendalbum:\/\/join\?url=([^&]+)&server=([^&]+)$/.exec(url);
  if (!match) { return false; }
  try {
    const link = decodeURIComponent(match[1]);
    return decodeURIComponent(match[2]) === official && link.startsWith(prefix) && officialInvitation(link);
  } catch { return false; }
}
function endpoint(text: string, defaultPath: string = ''): string {
  const input = text.trim();
  const parts = /^https:\/\/([a-z0-9.-]+|\[[0-9a-f:]+\])(:[0-9]+)?(\/[a-z0-9/_.~-]*)?$/i.exec(input);
  if (parts === null) { throw new Error(localized($r('app.string.ui_an_https_address_is_required'))); }
  const host = parts[1].toLowerCase().replace(/\.+$/, '');
  const path = parts[3] || '';
  if (!host || /(^|\.)icloud\.com(\.cn)?$/.test(host) || path.includes('//') ||
    path.split('/').some((p: string) => p === '.' || p === '..')) { throw new Error(localized($r('app.string.ui_invalid_address'))); }
  return 'https://' + host + (parts[2] || '') + (path.replace(/\/$/, '') || defaultPath);
}
async function getInfo(session: rcp.Session, base: string, service: string, candidate: string = ''): Promise<Directory> {
  const url = base + '/server-info';
  const headers: rcp.RequestHeaders = { 'Cache-Control': 'no-cache' };
  if (base === official && service === 'friend-album' && candidate) {
    headers['Authorization'] = 'Bearer ' + candidate;
    headers['Twelve-Harmony-Proof'] = 'sysintegrity-v1';
  }
  const response = base === official ?
    await session.fetch(new rcp.Request(url, 'GET', headers)) : await session.get(url);
  if (response.statusCode !== 200 || !response.body || response.body.byteLength > 16384) {
    throw new Error(localized($r('app.string.ui_service_did_not_respond')));
  }
  const doc = response.toJSON() as Directory;
  if (doc.service !== service || doc.version !== 1) { throw new Error(localized($r('app.string.ui_incompatible_service'))); }
  return doc;
}
export async function inspect(input: string, candidate: string = ''): Promise<Instance> {
  const api = endpoint(input, '/friend-albums');
  const session = transport(api);
  try {
    const info = await getInfo(session, api, 'friend-album', candidate);
    if (!info.name.trim() || info.name.length > 80 || !info.storage.trim() || info.storage.length > 80) {
      throw new Error(localized($r('app.string.ui_incomplete_service_information')));
    }
    const transfer = endpoint(info.transferBaseURL);
    const invite = endpoint(info.invitationBaseURL);
    await getInfo(session, transfer, 'friend-album-transfer');
    const auth = info.authentication ?? 'device';
    if (auth !== 'device' && auth !== 'album-account-v1') { throw new Error(localized($r('app.string.ui_unsupported_sign_in_method'))); }
    const authority = auth === 'album-account-v1' ? endpoint(info.authenticationBaseURL ?? '') : '';
    if (authority && authority.substring(8).includes('/')) { throw new Error(localized($r('app.string.ui_the_account_service_must_use_an_https_origin'))); }
    const hostedDevice = api === official && auth === 'device';
    return {
      api: api, files: transfer, invites: invite, name: info.name, auth: auth, authority: authority,
      password: info.connectionPassword === 1, capabilities: info.capabilities,
      harmonyAdmissionProof: hostedDevice ? info.harmonyAdmissionProof : undefined,
      harmonyAdmissionInstance: hostedDevice ? info.harmonyAdmissionInstance : undefined,
      harmonyAdmission: hostedDevice && info.harmonyAdmission === 1,
      deviceAdmissionCode: hostedDevice ? info.deviceAdmissionCode : undefined,
      deviceAdmissionPolicy: hostedDevice ? info.deviceAdmissionPolicy : undefined
    };
  } finally { session.close(); }
}
