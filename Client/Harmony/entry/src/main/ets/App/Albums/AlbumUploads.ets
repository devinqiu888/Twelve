import { localized } from '../L10n';
import { AlbumKeyStore, protection } from "../CloudStorage/AlbumKeyStore";
import { transformMedia } from "../CloudStorage/AlbumCipher";
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, hash } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { dataSharePredicates } from '@kit.ArkData';
import { image } from '@kit.ImageKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { Album, Part, Session, transport, json } from '../CloudStorage/TwelveAPI';
import { discard, newPath } from '../CloudStorage/AlbumFileTransfer';
import { official } from '../Servers/AlbumServer';

export interface UploadEntry { uri:string; id:string; original:boolean }
interface Grant {ready:boolean; token:string}
interface Status {partSize:number; parts:Record<string,number[]>}
interface Draft {id:string; kind:string; components:Record<string,Part>}
interface Uploaded {ok:boolean}
export async function sendOriginal(ctx: common.UIAbilityContext,s:Session,a:Album,entry:UploadEntry,progress:(n:number,total:number)=>void):Promise<void>{
  if(a.access && a.access!=="contribute"){throw new Error(localized($r('app.string.ui_this_member_cannot_upload_originals')));}
  const keys = new AlbumKeyStore(s.instance.api);
  const id = s.instance.api===official ? await protection(s,a) : null;
  await keys.verify(a.id,id);
  if(a.keyID && a.keyID!==id){throw new Error(localized($r('app.string.ui_couldnt_verify_album_encryption')));}
  const key = id ? await keys.key(a.id,id) : null;
  if(id && !key){throw new Error(localized($r('app.string.ui_the_album_owner_needs_to_authorize_this_device')));}
  const sealedPaths:string[]=[];
  const helper=photoAccessHelper.getPhotoAccessHelper(ctx);
  let path=newPath(ctx,'original');const cover=newPath(ctx,'jpg'),movie=newPath(ctx,'mp4');
  try{
    const predicates=new dataSharePredicates.DataSharePredicates();predicates.equalTo(photoAccessHelper.PhotoKeys.URI,entry.uri);
    const assets=await helper.getAssets({predicates:predicates,fetchColumns:[photoAccessHelper.PhotoKeys.DISPLAY_NAME,photoAccessHelper.PhotoKeys.PHOTO_SUBTYPE]});
    let asset:photoAccessHelper.PhotoAsset;
    try{asset=await assets.getFirstObject();}finally{assets.close();}
    if(!asset){throw new Error(localized($r('app.string.ui_couldnt_read_the_selected_photo')));}
    const moving=asset.get(photoAccessHelper.PhotoKeys.PHOTO_SUBTYPE)===photoAccessHelper.PhotoSubtype.MOVING_PHOTO;
    const kind=moving?'livePhoto':asset.photoType===photoAccessHelper.PhotoType.VIDEO?'video':'photo';
    if(kind!=='video' && !entry.original){throw new Error(localized($r('app.string.ui_select_the_original_photo_to_upload')));}
    const name=asset.displayName;
    if(!name || name.length>255 || /[\/\\\x00-\x1f]/.test(name)){throw new Error(localized($r('app.string.ui_invalid_file_name')));}
    if(moving){
      path=newPath(ctx,name.split('.').pop()??'jpg');
      const live=await new Promise<photoAccessHelper.MovingPhoto>((resolve,reject)=>{
        photoAccessHelper.MediaAssetManager.requestMovingPhoto(ctx,asset,{deliveryMode:photoAccessHelper.DeliveryMode.HIGH_QUALITY_MODE},{
          onDataPrepared:(data:photoAccessHelper.MovingPhoto)=>{if(data){resolve(data);}else{reject(new Error(localized($r('app.string.ui_couldnt_read_the_original_live_photo'))));}}
        }).catch((e:Error)=>{reject(e);});
      });
      await live.requestContent(fileUri.getUriFromPath(path),fileUri.getUriFromPath(movie));
    }else{
    const source=await fs.open(entry.uri,fs.OpenMode.READ_ONLY);
    try{
      const stat=await fs.stat(source.fd);
      if(stat.size<=0 || stat.size>(kind==='video'?1024:100)*1048576){throw new Error(localized($r('app.string.ui_the_original_is_empty_or_exceeds_the_service_size_limit')));}
      await fs.copyFile(source.fd,path);
    }finally{await fs.close(source);}
    }
    const size=(await fs.stat(path)).size;
    if(size<1 || size>(kind==='video'?1024:100)*1048576){throw new Error(localized($r('app.string.ui_the_original_is_empty_or_exceeds_the_service_size_limit')));}
    const original:Part={filename:name,size:size,sha256:(await hash.hash(path,'sha256')).toLowerCase()};
    const parts:Record<string,Part>={'original':original}; const files:Record<string,string>={'original':path};
    if(moving){
      const bytes=(await fs.stat(movie)).size;
      if(bytes<1 || bytes>1073741824){throw new Error(localized($r('app.string.ui_live_photo_video_exceeds_the_size_limit')));}
      parts['paired']={filename:name.slice(0,name.lastIndexOf('.'))+'.mp4',size:bytes,sha256:(await hash.hash(movie,'sha256')).toLowerCase()};
      files['paired']=movie;
    }
    try{
      const map=await asset.getThumbnail({width:320,height:320});
      try{
        const pack=image.createImagePacker();
        try{
          const bytes=await pack.packing(map,{format:'image/jpeg',quality:75});
          if(bytes.byteLength>0 && bytes.byteLength<=262144){
            const out=await fs.open(cover,fs.OpenMode.CREATE|fs.OpenMode.TRUNC|fs.OpenMode.WRITE_ONLY);
            try{if(await fs.write(out.fd,bytes)!==bytes.byteLength){throw new Error();}}finally{await fs.close(out);}
            const p:Part={filename:'thumbnail.jpg',size:bytes.byteLength,sha256:(await hash.hash(cover,'sha256')).toLowerCase()};
            parts['thumbnail']=p;files['thumbnail']=cover;
          }
        }finally{await pack.release();}
      }finally{await map.release();}
    }catch{ /* A preview is optional. */ }
    if(key && id){
      for(const part of Object.keys(files)){
        const sealed=newPath(ctx,"sealed");
        sealedPaths.push(sealed);
        const size=await transformMedia(files[part],sealed,parts[part].size,key,await keys.mediaContext(a.id,entry.id,part),false);
        parts[part]={filename:parts[part].filename,size:size,sha256:(await hash.hash(sealed,"sha256")).toLowerCase(),keyID:id};
        files[part]=sealed;
      }
    }
    const draft:Draft={id:entry.id,kind:kind,components:parts};
    const grant=await s.call<Grant>('/'+a.id+'/uploads','POST',JSON.stringify(draft));
    if(grant.ready){return;} if(!grant.token){throw new Error(localized($r('app.string.ui_missing_upload_ticket')));}
    const base=s.instance.files+'/'+a.id+'/'+entry.id;
    const state=await json<Status>(base+'/status','GET',grant.token);
    if(!Number.isInteger(state.partSize)||state.partSize<1||state.partSize>32*1048576){throw new Error(localized($r('app.string.ui_invalid_chunk_size')));}
    const total=parts['original'].size+(parts['paired']?.size??0)+(parts['thumbnail']?.size??0);let done=0;progress(0,total);
    for(const key of Object.keys(files)){
      const file=await fs.open(files[key],fs.OpenMode.READ_ONLY);
      try{
        let num=1;
        for(let offset=0;offset<parts[key].size;offset+=state.partSize,num++){
          const length=Math.min(state.partSize,parts[key].size-offset);
          if(!(state.parts[key]??[]).includes(num)){
            const bytes=new ArrayBuffer(length);
            if(await fs.read(file.fd,bytes,{offset:offset,length:length})!==length){throw new Error(localized($r('app.string.ui_couldnt_read_the_complete_original')));}
            const url=base+'/'+key+'/parts/'+num;const net=transport(url);
            try{
              const req=new rcp.Request(url,'PUT',{'authorization':'Bearer '+grant.token,'content-type':'application/octet-stream'},bytes);
              const response=await net.fetch(req);
              if(response.statusCode<200||response.statusCode>=300){throw new Error(localized($r('app.string.ui_couldnt_upload_part_of_the_original'))+response.statusCode+localized($r('app.string.ui_close_paren')));}
            }finally{net.close();}
          }
          done+=length;progress(done,total);
        }
      }finally{await fs.close(file);}
    }
    await json<Uploaded>(base+'/complete','POST',grant.token);
  }finally{key?.fill(0);sealedPaths.forEach((file:string)=>discard(file));discard(path);discard(cover);discard(movie);await helper.release();}
}
