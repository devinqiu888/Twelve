import { localized } from '../L10n';
import { rcp } from '@kit.RemoteCommunicationKit';
import type { Instance } from '../Servers/AlbumServer';

export interface Album { id: string; title: string; shared?: boolean; assistant?: boolean; handoffID?:string; pendingCount?:number; mediaVersion?:string; access?: string; keyID?: string; revision?: number; canDeletePhotos?: boolean; membershipETag?: string; }
export interface Part { filename: string; size: number; sha256: string; keyID?: string; }
interface Parts { original: Part; thumbnail?: Part; paired?: Part; }
export interface Item { id: string; kind: string; components: Parts; added: number; }
interface Page { items: Item[]; after?: string; }
interface DeletionReceipt { albumID: string; revision: number; state: string; photoID?: string; memberID?: string; }
interface Problem { code?: string; }
export class Failure extends Error {
  status: number; code: string; delay: number;
  constructor(status: number, code: string, delay: number) {
    super(code === 'CREATE_FORBIDDEN' ? localized($r('app.string.ui_only_administrators_can_create_albums_on_this_service')) : code === 'CREATE_LIMIT' ? localized($r('app.string.ui_album_creation_limit_reached')) :
      code === 'INVITATION_NOT_FOUND' ? localized($r('app.string.ui_this_invitation_has_expired_contact_the_album_administrator')) : code === 'CONNECTION_DENIED' ? localized($r('app.string.ui_incorrect_service_connection_password')) : code === 'ADMISSION_REQUIRED' ? localized($r('app.string.ui_this_device_needs_an_invitation_code')) :
      code === 'HARMONY_DEVICE_BOUND' ? localized($r('app.string.ui_this_device_is_already_registered_use_the_original_invitation_code')) : code === 'INSTANCE_FULL' ? localized($r('app.string.ui_the_service_is_temporarily_unable_to_accept_new_devices')) :
      code === 'ATTESTATION_REJECTED' ? localized($r('app.string.ui_device_verification_failed_or_the_challenge_expired_try_again')) :
      status === 429 && code === 'SLOW_DOWN' ? localized($r('app.string.ui_too_many_attempts_try_again_in')) + Math.max(1, delay) + localized($r('app.string.ui_seconds')) :
      status === 503 && code === 'ADMISSION_UNAVAILABLE' ? localized($r('app.string.ui_couldnt_verify_the_five_character_invitation_code_try_again')) :
      status === 401 ? localized($r('app.string.ui_sign_in_or_ticket_expired')) : status === 403 ? localized($r('app.string.ui_insufficient_member_permissions')) : localized($r('app.string.ui_request_failed')) + status + localized($r('app.string.ui_close_paren')));
    this.status = status; this.code = code; this.delay = delay;
  }
}
export function transport(url: string, mediaDownload: boolean = false): rcp.Session {
  if (!url.startsWith('https://')) { throw new Error(localized($r('app.string.ui_an_https_service_is_required'))); }
  return rcp.createSession({ requestConfiguration: { transfer: {
    autoRedirect: false, timeout: mediaDownload ? { connectMs: 12000, transferMs: 3600000, inactivityMs: 120000 } : { connectMs: 12000, transferMs: 120000 }
  } } });
}
export async function json<T>(url: string, method: string = 'GET', token: string = '', pass: string = '', body: string = '', headers: rcp.RequestHeaders = {}, expectedStatus?: number): Promise<T> {
  if (token) { headers['authorization'] = 'Bearer ' + token; }
  if (pass) { headers['X-Twelve-Connection'] = pass; }
  if (body) { headers['content-type'] = 'application/json'; }
  const s = transport(url);
  try {
    const response = await s.fetch(new rcp.Request(url, method, headers, body || undefined));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      let code = ''; try { code = (response.toJSON() as Problem).code ?? ''; } catch {}
      throw new Failure(response.statusCode, code, Number(response.headers['retry-after']) || 2);
    }
    if (expectedStatus !== undefined && response.statusCode !== expectedStatus) { throw new Error(localized($r('app.string.ui_invalid_service_response'))); }
    if (method === 'DELETE' && response.statusCode !== 200) { throw new Error(localized($r('app.string.ui_invalid_confirmation_try_again'))); }
    if (!response.body || response.body.byteLength > 4*1024*1024) { throw new Error(localized($r('app.string.ui_invalid_service_response'))); }
    return response.toJSON() as T;
  } finally { s.close(); }
}
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export function maySave(a: Album): boolean { return !a.access || a.access === 'contribute' || a.access === 'download'; }
export function supported(i: Item): boolean { const pair=i.components.paired;
  return (i.kind === 'photo' || i.kind === 'video' || (i.kind==='livePhoto' && !!pair && pair.keyID===i.components.original.keyID && Number.isSafeInteger(pair.size) && pair.size>0 && pair.size<=1073790976 && /^[0-9a-f]{64}$/.test(pair.sha256))); }
export class Session {
  instance: Instance; token: string; pass: string; member: string;
  constructor(instance: Instance, token: string, pass: string, member: string = token) { this.member = member; this.instance = instance; this.token = token; this.pass = pass; }
  call<T>(path: string, method: string = 'GET', body: string = ''): Promise<T> {
    return json<T>(this.instance.api + path, method, this.token, this.pass, body);
  }
  async delete(album: Album, state: string, key: string, photo: string, condition: string): Promise<void> {
    if (!uuid.test(album.id) || (photo && !uuid.test(photo))) { throw new Error(localized($r('app.string.ui_invalid_deletion_target'))); }
    const headers: rcp.RequestHeaders = {};
    headers['Idempotency-Key'] = key;
    if (condition) { headers['If-Match'] = condition; }
    const suffix = photo ? '/photos/' + photo : condition ? '/members/me' : '';
    const receipt = await json<DeletionReceipt>(this.instance.api + '/' + album.id + suffix,
      'DELETE', this.token, this.pass, '', headers);
    if (receipt.albumID !== album.id || !Number.isSafeInteger(receipt.revision) || receipt.revision < 1 ||
      receipt.state !== state || receipt.photoID !== (photo || undefined) ||
      (condition ? typeof receipt.memberID !== 'string' || !receipt.memberID : receipt.memberID !== undefined)) {
      throw new Error(localized($r('app.string.ui_invalid_confirmation_try_again')));
    }
  }
  async albums(): Promise<Album[]> {
    const list = await this.call<Album[]>('');
    if (!Array.isArray(list) || list.some((a: Album) => !uuid.test(a.id) || typeof a.title !== 'string')) { throw new Error(localized($r('app.string.ui_invalid_album_manifest'))); }
    return list;
  }
  async cover(a:Album):Promise<Item|null>{
    let after='';const seen=new Set<string>();
    do{
      const page=await this.call<Page>('/'+a.id+'/items'+(after?'?after='+encodeURIComponent(after):''));
      const item=page.items.filter((i:Item)=>uuid.test(i.id) && !!i.components.thumbnail).sort((x:Item,y:Item)=>y.added-x.added)[0];
      if(item){return item;}after=page.after??'';if(after && seen.has(after)){throw new Error(localized($r('app.string.ui_repeated_pagination_cursor')));}seen.add(after);
    }while(after);return null;
  }
  async items(a: Album): Promise<Item[]> {
    let cursor = ''; const seen = new Set<string>(); const ids = new Set<string>(); const rows: Item[] = [];
    do {
      const page = await this.call<Page>('/' + a.id + '/items' + (cursor ? '?after=' + encodeURIComponent(cursor) : ''));
      for (const i of page.items) {
        const part = i.components.original;
        if (!uuid.test(i.id) || !Number.isSafeInteger(part.size) || part.size < 1 || !/^[0-9a-f]{64}$/.test(part.sha256)) { throw new Error(localized($r('app.string.ui_invalid_original_manifest'))); }
        if (!ids.has(i.id)) { ids.add(i.id); rows.push(i); }
      }
      cursor = page.after ?? '';
      if (cursor && seen.has(cursor)) { throw new Error(localized($r('app.string.ui_repeated_pagination_cursor'))); } seen.add(cursor);
    } while (cursor);
    return rows.sort((x: Item, y: Item) => y.added - x.added);
  }
}
