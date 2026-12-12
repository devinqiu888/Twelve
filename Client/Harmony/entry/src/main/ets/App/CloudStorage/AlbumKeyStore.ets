import { localized } from '../L10n';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { fingerprint, utf8 } from './AlbumCipher';
import { Album, Session } from './TwelveAPI';

interface Protection { version: number; keyID: string | null; }
const keyPattern = /^[a-f0-9]{64}$/;

export class AlbumKeyStore {
  private api: string;
  constructor(api: string) { this.api = api; }

  private async scope(): Promise<string> {
    return this.api === 'https://cloudstorage-auth.example.com/friend-albums' ? 'installation' : fingerprint(utf8(this.api));
  }
  async mediaContext(album: string, item: string, part: string): Promise<string> {
    return 'media/' + await this.scope() + '/' + album + '/' + item + '/' + part;
  }
  async grantContext(album: string, id: string): Promise<string> {
    return 'Twelve/grant/v1/' + await this.scope() + '/' + album + '/' + id;
  }
  private async slot(album: string, suffix: string): Promise<asset.AssetMap> {
    const q: asset.AssetMap = new Map();
    q.set(asset.Tag.ALIAS, utf8('twelve-album-' + await fingerprint(utf8(this.api + '/' + album + '/' + suffix))));
    return q;
  }
  private async read(album: string, suffix: string): Promise<Uint8Array | null> {
    const q = await this.slot(album, suffix);
    q.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      return (await asset.query(q))[0]?.get(asset.Tag.SECRET) as Uint8Array ?? null;
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) { return null; }
      throw e as Error;
    }
  }
  private async put(album: string, suffix: string, data: Uint8Array): Promise<void> {
    const q = await this.slot(album, suffix);
    q.set(asset.Tag.SECRET, data);
    try { await asset.add(q); }
    catch (e) {
      const stored = await this.read(album, suffix);
      if (!stored || stored.length !== data.length || !stored.every((value: number, i: number) => value === data[i])) {
        throw e as Error;
      }
    }
  }
  async verify(album: string, id: string | null): Promise<void> {
    const pin = await this.read(album, 'pin');
    if (pin && new util.TextDecoder().decodeWithStream(pin) !== id) { throw new Error(localized($r('app.string.ui_encryption_state_changed_media_processing_stopped'))); }
    if (id && !keyPattern.test(id)) { throw new Error(localized($r('app.string.ui_invalid_album_key_identifier'))); }
    if (!pin && id) { await this.put(album, 'pin', utf8(id)); }
  }
  async key(album: string, id: string): Promise<Uint8Array | null> {
    await this.verify(album, id);
    const key = await this.read(album, id);
    if (key && (key.length !== 32 || await fingerprint(key) !== id)) { throw new Error(localized($r('app.string.ui_the_local_key_does_not_match_the_album'))); }
    return key;
  }
  async install(album: string, id: string, key: Uint8Array): Promise<void> {
    if (key.length !== 32 || await fingerprint(key) !== id) { throw new Error(localized($r('app.string.ui_the_authorized_key_does_not_match_the_album'))); }
    await this.verify(album, id);
    await this.put(album, id, key);
  }
  async prepare(album: string): Promise<string> {
    const pin = await this.read(album, 'pin');
    if (pin) {
      const id = new util.TextDecoder().decodeWithStream(pin);
      if (!await this.key(album, id)) { throw new Error(localized($r('app.string.ui_this_device_has_no_album_key_yet'))); }
      return id;
    }
    let candidate = await this.read(album, 'candidate');
    if (!candidate) {
      const generated = (await cryptoFramework.createRandom().generateRandom(32)).data;
      try { await this.put(album, 'candidate', generated); }
      catch (e) { if (!await this.read(album, 'candidate')) { throw e as Error; } }
      candidate = await this.read(album, 'candidate');
    }
    if (!candidate || candidate.length !== 32) { throw new Error(localized($r('app.string.ui_couldnt_save_new_album_key'))); }
    const id = await fingerprint(candidate);
    await this.put(album, id, candidate);
    candidate.fill(0);
    return id;
  }
}

export async function protection(session: Session, album: Album): Promise<string | null> {
  const value = await session.call<Protection>("/" + album.id + "/encryption");
  const id = value.keyID;
  if (value.version !== 1 || (id !== null && (typeof id !== "string" || !keyPattern.test(id)))) {
    throw new Error(localized($r('app.string.ui_couldnt_verify_service_encryption_status')));
  }
  if (album.keyID && album.keyID !== id) { throw new Error(localized($r('app.string.ui_encryption_state_changed_media_processing_stopped'))); }
  await new AlbumKeyStore(session.instance.api).verify(album.id, id);
  return id;
}
