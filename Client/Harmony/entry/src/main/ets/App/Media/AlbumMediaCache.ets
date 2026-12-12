import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { Album, Item, Session } from '../CloudStorage/TwelveAPI';
import { newPath, fetchPart, discard } from '../CloudStorage/AlbumFileTransfer';

export class AlbumMediaCache {
  private paths: Map<string,string> = new Map();
  private generation: number = 0;
  clear(): void { this.generation++; this.paths.forEach((p: string) => discard(p)); this.paths.clear(); }
  async thumbnail(ctx: common.UIAbilityContext,s: Session,a: Album,i: Item): Promise<string> {
    const t = i.components.thumbnail;
    if (!t || !(t.size > 0 && t.size <= 262144 + (t.keyID ? 48 : 0)) || !/^[a-f0-9]{64}$/.test(t.sha256)) { return ''; }
    const gen = this.generation; const key = a.id + i.id + t.sha256;
    const old = this.paths.get(key); if (old) { this.paths.delete(key);this.paths.set(key,old);return fileUri.getUriFromPath(old); }
    const path = newPath(ctx,'jpg');
    try {
      await fetchPart(s,a,i,'thumbnail',t,path,(_n: number) => {});
      if (gen !== this.generation) { discard(path); return ''; }
      const existing=this.paths.get(key);if(existing){discard(path);return fileUri.getUriFromPath(existing);}
      if(this.paths.size>=64){const first=Array.from(this.paths.keys())[0];const oldest=this.paths.get(first);this.paths.delete(first);if(oldest){discard(oldest);}}
      this.paths.set(key,path); return fileUri.getUriFromPath(path);
    } catch { discard(path); return ''; }
  }
}
