import { localized } from '../L10n';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { knownDevice } from './AlbumAccountService';

import { official } from './AlbumServer';

// Only routing state is stored here. The per-service device identity stays in its original asset slot.
export class AlbumConnections {
  private recentKey(): asset.AssetMap {
    const key: asset.AssetMap = new Map();
    key.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto("twelve.recent.services.v1"));
    return key;
  }
  async recent(): Promise<string[]> {
    const key = this.recentKey();
    key.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const rows = await asset.query(key);
      if (!rows.length) { return []; }
      return JSON.parse(new util.TextDecoder().decodeWithStream(rows[0].get(asset.Tag.SECRET) as Uint8Array)) as string[];
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) { return []; }
      throw e as Error;
    }
  }
  async remember(address: string): Promise<void> {
    const key = this.recentKey();
    const addresses = [address].concat((await this.recent()).filter((value: string) => value !== address));
    const encoder = new util.TextEncoder();
    const bounded = addresses.slice(0, 5);
    while (encoder.encodeInto(JSON.stringify(bounded)).length > 1024) { bounded.pop(); }
    if (!bounded.length) { return; }
    key.set(asset.Tag.SECRET, encoder.encodeInto(JSON.stringify(bounded)));
    key.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    await asset.add(key);
  }
  private key():asset.AssetMap{
    const key:asset.AssetMap=new Map();key.set(asset.Tag.ALIAS,new util.TextEncoder().encodeInto('twelve.official.session.v1'));return key;
  }
  async active():Promise<boolean>{
    const q=this.key();q.set(asset.Tag.RETURN_TYPE,asset.ReturnType.ALL);
    try{
      const rows=await asset.query(q);
      if(rows.length){return new util.TextDecoder().decodeWithStream(rows[0].get(asset.Tag.SECRET) as Uint8Array)==='active';}
    }catch(e){if((e as BusinessError).code!==asset.ErrorCode.NOT_FOUND){throw new Error(localized($r('app.string.ui_couldnt_restore_official_device_identity')));}}
    return await knownDevice(official);
  }
  async record(active:boolean):Promise<void>{
    const q=this.key();q.set(asset.Tag.SECRET,new util.TextEncoder().encodeInto(active?'active':'off'));
    q.set(asset.Tag.CONFLICT_RESOLUTION,asset.ConflictResolution.OVERWRITE);await asset.add(q);
  }
}
