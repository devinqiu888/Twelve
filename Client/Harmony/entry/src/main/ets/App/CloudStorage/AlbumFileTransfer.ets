import { localized } from '../L10n';
import { AlbumKeyStore } from "./AlbumKeyStore";
import { transformMedia } from "./AlbumCipher";
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, hash } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { Album, Item, Part, Session, transport, maySave, supported, Failure } from './TwelveAPI';

interface Ticket { token: string; }
interface Problem { code?: string; }
export interface Staged { item: Item; path: string; pairedPath?:string; }
export function discard(path: string): void { try { fs.unlinkSync(path); } catch {} }
export function discardStaged(p:Staged):void {discard(p.path);if(p.pairedPath){discard(p.pairedPath);}}
export async function publishMoving(ctx:common.UIAbilityContext,p:Staged):Promise<void>{
  if(!p.pairedPath){throw new Error(localized($r('app.string.ui_missing_live_photo_video')));}
  const name=p.item.components.original.filename, dot=name.lastIndexOf('.');
  const helper=photoAccessHelper.getPhotoAccessHelper(ctx);
  try{
    const change=photoAccessHelper.MediaAssetChangeRequest.createAssetRequest(ctx,photoAccessHelper.PhotoType.IMAGE,name.slice(dot+1).toLowerCase(),{title:name.slice(0,dot),subtype:photoAccessHelper.PhotoSubtype.MOVING_PHOTO});
    change.addResource(photoAccessHelper.ResourceType.IMAGE_RESOURCE,fileUri.getUriFromPath(p.path));
    change.addResource(photoAccessHelper.ResourceType.VIDEO_RESOURCE,fileUri.getUriFromPath(p.pairedPath));
    await helper.applyChanges(change);
  }finally{await helper.release();}
}
export function newPath(context: common.UIAbilityContext, ext: string): string {
  return context.cacheDir + '/twelve-' + util.generateRandomUUID() + '.' + ext;
}
async function fetchVerifiedPart(s: Session, a: Album, i: Item, component: string, part: Part, path: string,
  progress: (n: number) => void,waiting:(v:boolean)=>void=()=>{}): Promise<void> {
  const base = '/' + a.id + '/' + i.id;
  let renewed = false;
  for (let attempt = 0; attempt < 5; attempt++) {
    const ticket = await s.call<Ticket>('/' + a.id + '/items/' + i.id + '/' + component,'POST');
    if (!ticket.token) { throw new Error(localized($r('app.string.ui_missing_download_ticket'))); }
    const url = s.instance.files + base + '/files/' + component;
    const net = transport(url, true);
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE);
      let n = 0; let last = 0; let overflow = false; let response: rcp.Response;
      try {
        const req = new rcp.Request(url,'GET',{ 'authorization': 'Bearer ' + ticket.token });
        req.destination = (chunk: ArrayBuffer): void => {
          if (overflow) { return; }
          n += chunk.byteLength;
          if (n > Math.max(part.size,8192)) { overflow = true; net.cancel(req); return; }
          let written = 0;
          while (written < chunk.byteLength) {
            const count = fs.writeSync(file.fd, written === 0 ? chunk : chunk.slice(written));
            if (count <= 0) { throw new Error(localized($r('app.string.ui_couldnt_finish_writing_temporary_file'))); }
            written += count;
          }
          if (Date.now() - last > 100) { progress(Math.min(n,part.size)); last = Date.now(); }
        };
        response = await net.fetch(req);
      } finally { fs.closeSync(file); }
      if (response.statusCode !== 200) {
        let code = '';
        if (n <= 8192) { try { code = (JSON.parse(fs.readTextSync(path)) as Problem).code ?? ''; } catch {} }
        if (response.statusCode === 401 && code === 'TRANSFER_UNAUTHORIZED' && !renewed) { renewed = true; continue; }
        if (response.statusCode === 429 && code === 'DOWNLOAD_BUSY' && attempt < 4) {
          waiting(true);const delay = Math.min(30,Math.max(1,Number(response.headers['retry-after']) || 2));
          await new Promise<void>((done: () => void) => setTimeout(done,delay*1000));waiting(false); continue;
        }
        throw new Failure(response.statusCode,code,0);
      }
      if (overflow || n !== part.size || fs.statSync(path).size !== part.size ||
        (await hash.hash(path,'sha256')).toLowerCase() !== part.sha256) { throw new Error(localized($r('app.string.ui_the_original_failed_size_or_sha_256_verification_and_was'))); }
      progress(n); return;
    } finally { net.close(); }
  }
  throw new Error(localized($r('app.string.ui_the_download_service_is_busy_try_again_later')));
}
export async function fetchPart(s: Session, a: Album, i: Item, component: string, part: Part, path: string,
  progress: (n: number) => void, waiting: (v: boolean) => void = () => {}): Promise<void> {
  const keys = new AlbumKeyStore(s.instance.api);
  await keys.verify(a.id, a.keyID ?? null);
  if (!part.keyID) {
    await fetchVerifiedPart(s,a,i,component,part,path,progress,waiting);
    return;
  }
  if (part.keyID !== a.keyID) { throw new Error(localized($r('app.string.ui_the_media_key_does_not_match_the_album'))); }
  const key = await keys.key(a.id,part.keyID);
  if (!key) { throw new Error(localized($r('app.string.ui_the_album_owner_needs_to_authorize_this_device'))); }
  const sealed = path + ".sealed";
  try {
    await fetchVerifiedPart(s,a,i,component,part,sealed,progress,waiting);
    await transformMedia(sealed,path,part.size,key,await keys.mediaContext(a.id,i.id,component),true);
  } catch (e) {
    discard(path);
    throw e as Error;
  } finally { key.fill(0); discard(sealed); }
}
export async function stage(context: common.UIAbilityContext, s: Session, a: Album, i: Item,
  progress: (n: number) => void,waiting:(v:boolean)=>void=()=>{}): Promise<Staged> {
  if (!maySave(a) || !supported(i)) { throw new Error(localized($r('app.string.ui_saving_this_item_is_not_allowed'))); }
  const p = i.components.original;
  const ext = p.filename.split('.').pop()?.toLowerCase() ?? '';
  const valid = i.kind === 'video' ? ['mp4','mov','m4v','3gp','mkv','webm'] : ['jpg','jpeg','png','heic','heif','webp','gif','bmp','dng'];
  if (!valid.includes(ext) || /[\/\\\x00-\x1f]/.test(p.filename) || p.filename.startsWith('.')) { throw new Error(localized($r('app.string.ui_unsupported_original_file_name_or_format'))); }
  const path = newPath(context,ext);
  const staged:Staged={item:i,path:path};
  try {
    await fetchPart(s,a,i,'original',p,path,progress,waiting);
    if(i.kind==='livePhoto' && i.components.paired){
      const pair=i.components.paired, suffix=pair.filename.split('.').pop()?.toLowerCase()??'';
      if(!['mp4','mov','m4v'].includes(suffix)){throw new Error(localized($r('app.string.ui_unsupported_live_photo_video_format')));}
      staged.pairedPath=newPath(context,suffix);
      await fetchPart(s,a,i,'paired',pair,staged.pairedPath,(n:number)=>progress(p.size+n),waiting);
    }
    return staged;
  } catch (e) { discardStaged(staged); throw e as Error; }
}
export async function publish(context: common.UIAbilityContext, batch: Staged[],
  result: (id: string, error: string) => void): Promise<void> {
  const uris = batch.map((p: Staged) => fileUri.getUriFromPath(p.path));
  const configs: photoAccessHelper.PhotoCreationConfig[] = batch.map((p: Staged): photoAccessHelper.PhotoCreationConfig => {
    const name = p.item.components.original.filename; const dot = name.lastIndexOf('.');
    return { title: name.substring(0,dot), fileNameExtension: name.substring(dot+1).toLowerCase(),
      photoType: p.item.kind === 'video' ? photoAccessHelper.PhotoType.VIDEO : photoAccessHelper.PhotoType.IMAGE };
  });
  const helper = photoAccessHelper.getPhotoAccessHelper(context);
  try {
    const dst = await helper.showAssetsCreationDialog(uris,configs);
    for (let j = 0; j < batch.length; j++) {
      const p = batch[j];
      if (!dst[j] || !dst[j].startsWith('file://')) { result(p.item.id, dst.length ? localized($r('app.string.ui_the_gallery_does_not_support_saving_this_format')) : localized($r('app.string.ui_permission_to_save_to_the_gallery_was_not_granted'))); continue; }
      try {
        const out = await fs.open(dst[j],fs.OpenMode.WRITE_ONLY);
        try {
          const src = await fs.open(p.path,fs.OpenMode.READ_ONLY);
          try {
            const buffer=new ArrayBuffer(65536); let written=0;
            while (true) {
              const count=await fs.read(src.fd,buffer); if (!count) { break; }
              let pos=0;
              while (pos<count) {
                const n=await fs.write(out.fd,buffer.slice(pos,count));
                if (!(n>0)) { throw new Error(localized($r('app.string.ui_couldnt_finish_saving_to_gallery'))); } pos+=n; written+=n;
              }
            }
            if (written!==(await fs.stat(src.fd)).size) { throw new Error(localized($r('app.string.ui_couldnt_finish_saving_to_gallery'))); }
          } finally { await fs.close(src); }
        } finally { await fs.close(out); }
        result(p.item.id,'');
      } catch { result(p.item.id,localized($r('app.string.ui_couldnt_write_to_the_system_gallery'))); }
    }
  } finally { await helper.release(); }
}
