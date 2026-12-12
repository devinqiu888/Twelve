import { localized } from '../L10n';
import { adminProof } from '../Servers/AlbumAccountService';
import { Album, Session } from '../CloudStorage/TwelveAPI';

interface InstancePolicy { canCreate: boolean }
interface Expiry {expires?: number; mode?: string}
export interface StoragePolicy {quotaMiB:number; photoMiB:number; videoMiB:number; liveMiB:number; ceilingMiB:number; storedBytes:number; reservedBytes:number}
export interface DownloadPolicy {albumLimit:number;memberLimit:number;activeItems:number;activeMembers:number}
interface Limits {albumLimit: number; memberLimit: number}
interface ShareLink { url: string }
export interface Invitation { title: string; mode: string; status: string }
export interface ApplicationStatus {id:string; title:string; status:string}
export interface Applicant { id: string; name: string; created?:number; note?: string; access?:string;assistant?:number }
export interface Membership { isOwner?:boolean; offeredTo?:string; mode:string; expires?:number; requests:Applicant[]; members:Applicant[] }
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export class AlbumService {
  private session: Session;
  constructor(session: Session) {this.session=session;}
  private post<T>(path: string, body: Record<string,string>): Promise<T> {
    return this.session.call<T>(path,'POST',JSON.stringify(body));
  }
  storage(a:Album,changes?:StoragePolicy):Promise<StoragePolicy>{return this.session.call<StoragePolicy>('/'+a.id+'/storage',changes?'PATCH':'GET',changes?JSON.stringify(changes):'');}
  downloads(a:Album,changes?:Limits):Promise<DownloadPolicy>{return this.session.call<DownloadPolicy>('/'+a.id+'/download-settings',changes?'PATCH':'GET',changes?JSON.stringify(changes):'');}
  async applications():Promise<ApplicationStatus[]> {
    const rows=await this.session.call<ApplicationStatus[]>('/applications');
    if(!Array.isArray(rows)){throw new Error(localized($r('app.string.ui_invalid_request_list')));}
    return rows.filter((r:ApplicationStatus)=>['pending','denied','removed'].includes(r.status));
  }
  async mayCreate(): Promise<boolean> {
    const p=await this.session.call<InstancePolicy>('/instance');
    if(typeof p.canCreate!=='boolean') {throw new Error(localized($r('app.string.ui_couldnt_verify_permission_to_create_an_album')));}
    return p.canCreate;
  }
  async create(id: string,title: string,mode: string,keyID?:string): Promise<Album> {
    if(!title.trim()||title.length>120||(mode!=='approval' && mode!=='link')) {throw new Error(localized($r('app.string.ui_check_the_album_name_and_how_members_join')));}
    if(mode==='approval' && !Array.isArray(await this.session.call<Object[]>('/applications'))) {throw new Error(localized($r('app.string.ui_this_service_does_not_support_join_requests')));}
    const fields:Record<string,string>={"id":id,"title":title,"joinMode":mode};
    if(keyID){fields["keyID"]=keyID;}
    const a=await this.post<Album>("",fields);
    if(a.id!==id || (a.keyID??null)!==(keyID??null) || a.title!==title) {throw new Error(localized($r('app.string.ui_couldnt_confirm_the_new_album_go_back_and_refresh_the')));}
    return a;
  }
  async configure(a:Album,mode:string,days:number,total:number,per:number):Promise<string>{
    let warning='';
    if(days>0) try {
      const path='/'+a.id+'/members';
      const result=await this.post<Expiry>(path,{'action':'expiry','days':String(days)});
      if(!(Number(result.expires)>0)){throw new Error();}
      if(mode==='link' && (await this.post<Expiry>(path,{'action':'mode','mode':mode})).mode!==mode){throw new Error();}
    }catch{warning=localized($r('app.string.ui_couldnt_verify_the_invitation_settings_check_them_before_sharing_the'));}
    if(total>0) try{
      const body:Limits={albumLimit:total,memberLimit:per};
      const result=await this.session.call<Limits>('/'+a.id+'/download-settings','PATCH',JSON.stringify(body));
      if(result.albumLimit!==total||result.memberLimit!==per){throw new Error();}
    }catch{warning+=localized($r('app.string.ui_couldnt_verify_the_simultaneous_download_limit_2'));}
    return warning?localized($r('app.string.ui_album_already_created'))+warning:'';
  }
  code(link: string): string {
    const base=this.session.instance.invites.replace(/\/$/,'')+'/';
    const id=link.trim().slice(base.length);
    if(link.trim()!==base+id || !uuid.test(id)) {throw new Error(localized($r('app.string.ui_paste_the_https_album_invitation_link_for_this_service_a')));}
    return id;
  }
  qr(link:string):string{
    this.code(link);
    const prefix=link.slice(0,link.lastIndexOf('/'));
    const inferred=(prefix.endsWith('/a')?prefix.slice(0,-2):link.split('/').slice(0,3).join('/'))+'/friend-albums';
    return inferred===this.session.instance.api?link:'friendalbum://join?url='+encodeURIComponent(link)+'&server='+encodeURIComponent(this.session.instance.api);
  }
  async share(a: Album,reset:boolean=false): Promise<string> {
    const result=await this.session.call<ShareLink>('/'+a.id+'/invite',reset?'POST':'GET'); this.code(result.url); return result.url;
  }
  preview(code: string): Promise<Invitation> {return this.post<Invitation>('/invitation',{'invitation':code});}
  apply(code: string,name: string,note: string): Promise<Invitation> {
    if(!name.trim() || name.length>40 || note.length>200) {throw new Error(localized($r('app.string.ui_check_the_length_of_your_name_and_message')));}
    return this.post<Invitation>('/applications',{'invitation':code,'name':name.trim(),'note':note.trim()});
  }
  async joined(code: string): Promise<Album> {
    const a=await this.post<Album>('/join',{'invitation':code});
    if(!uuid.test(a.id)||typeof a.title!=='string') {throw new Error(localized($r('app.string.ui_invalid_album_response')));} return a;
  }
  async authority(a:Album,operation:string,id:string,phone:string,code:string):Promise<void>{
    const proof=await adminProof(this.session.instance,[a.id,operation,id].join(':'),phone,code);
    await this.post<Object>('/'+a.id+'/authority',{'action':operation,'id':id,'proof':proof});
  }
  async membership(a: Album,fields?:Record<string,string>): Promise<Membership> {
    const path='/'+a.id+'/members';
    const result=fields ? await this.post<Membership>(path,fields) : await this.session.call<Membership>(path);
    if(!Array.isArray(result.requests)||!Array.isArray(result.members)) {throw new Error(localized($r('app.string.ui_couldnt_load_member_settings')));} return result;
  }
}
