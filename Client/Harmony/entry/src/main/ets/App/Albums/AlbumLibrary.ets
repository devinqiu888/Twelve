import { localized } from '../L10n';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AlbumKeyStore, protection } from "../CloudStorage/AlbumKeyStore";
import { concatenate, grantKeyPair, GrantKeyPair, unwrapGrant, utf8, wrapGrant } from "../CloudStorage/AlbumCipher";
import { cryptoFramework } from "@kit.CryptoArchitectureKit";
import { deviceInfo } from "@kit.BasicServicesKit";
import type { AlbumInstance } from "../Servers/Administration/AlbumInstanceView";
import { common } from '@kit.AbilityKit';
import { AlbumConnections } from '../Servers/AlbumConnections';
import { UploadEntry, sendOriginal } from './AlbumUploads';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { util } from '@kit.ArkTS';
import { AlbumService, Membership, StoragePolicy, DownloadPolicy, Invitation, ApplicationStatus } from './AlbumService';
import { Instance, official, inspect, officialInvitation, supportsShortAdmission } from '../Servers/AlbumServer';
import { admissionCandidate, admitShortOfficial, connectionPass, login, loginWithConnection, sendSMS } from '../Servers/AlbumAccountService';
import { Album, Item, Session, maySave, supported, Failure } from '../CloudStorage/TwelveAPI';
import { stage, publish, publishMoving, discardStaged, Staged } from '../CloudStorage/AlbumFileTransfer';
import { AlbumMediaCache } from '../Media/AlbumMediaCache';

interface AlbumProtection {version:number;keyID:string|null;}
interface KeyReply {envelope:string|null;}
interface DeviceRequest {key:Uint8Array; challenge:Uint8Array;}

export enum AlbumDestructiveAction { DeletePhoto, Dissolve, Leave }

interface PendingDeletion { key: string; started: number; condition: string; }

@Observed
export class AlbumLibrary {
  private connections:AlbumConnections=new AlbumConnections();
  restoring:boolean=true; restoreFailure:string='';
  async restore():Promise<void>{
    this.restoring=true;this.restoreFailure='';this.session=null;
    try{
      if(await this.connections.active()){await this.officialHome();}
    }catch(e){
      if(e instanceof Failure && (e.status===401||e.code==='ADMISSION_REQUIRED'||e.code==='CONNECTION_REQUIRED')){this.error(e as Error);}
      else{this.restoreFailure=localized($r('app.string.ui_couldnt_restore_the_album_check_your_connection_and_try_again'));}
    }finally{this.restoring=false;}
  }
  async signOut():Promise<void>{
    await this.act(async()=>{
      if(!this.instance || this.instance.auth==='device'){return;}
      this.reset();this.session=null;this.albums=[];this.applications=[];this.canCreate=null;this.page='login';
    });
  }
  async disconnect():Promise<void>{
    await this.act(async()=>{
      if(this.instance?.api===official || this.restoreFailure){await this.connections.record(false);}
      this.reset();this.instance=null;this.session=null;this.albums=[];this.applications=[];this.canCreate=null;this.page='login';this.restoreFailure='';
    });
  }
  serviceDetails: AlbumInstance | null = null;
  openServiceManagement(): void {
    if (!this.busy && this.page === "service-options" && this.instance?.api !== official) {
      this.serviceDetails = null;
      this.notice = "";
      this.page = "service-management";
    }
  }
  async manageInstance(code: string = "", name: string = "", policy: string = "", limit: number = 0): Promise<void> {
    await this.act(async () => {
      const session = this.session;
      if (!session || this.page !== "service-management" || session.instance.api === official) { return; }
      if (code) {
        if (!this.serviceDetails?.claimable || !/^[a-f0-9]{32}$/i.test(code)) { return; }
        this.serviceDetails = await session.call<AlbumInstance>("/instance/claim", "POST", JSON.stringify({code: code}));
      } else if (policy) {
        if (!this.serviceDetails?.isAdmin || !name.trim() || !["members","admin"].includes(policy) ||
          !Number.isInteger(limit) || limit < 1 || limit > 1048576) { return; }
        this.serviceDetails = await session.call<AlbumInstance>("/instance", "PATCH",
          JSON.stringify({name: name.trim(), createPolicy: policy, defaultAlbumMiB: limit}));
        this.notice = localized($r('app.string.ui_service_settings_saved'));
      } else {
        this.serviceDetails = await session.call<AlbumInstance>("/instance");
      }
      this.canCreate = this.serviceDetails.canCreate;
    });
  }
  instance: Instance | null = null;
  get serviceLabel(): string | undefined {
    return this.instance?.api === official ? localized($r('app.string.ui_twelve_official_service')) : this.instance?.name;
  }
  private nasPass: string = "";
  private session: Session | null = null;
  private previews: AlbumMediaCache = new AlbumMediaCache();
  page: string = 'login'; notice: string = ''; busy: boolean = false; running: boolean = false;
  albums: Album[] = []; album: Album | null = null; items: Item[] = [];
  selected: string[] = []; saved: string[] = []; errors: Map<string,string> = new Map();
  bytes: number = 0; size: number = 0; total: number = 0; done: number = 0; current: string = '';
  stopped: boolean = false;
  applications:ApplicationStatus[]=[];
  canCreate: boolean | null = null;
  invitation: Invitation | null = null;
  link: string=''; membership:Membership|null=null;
  private draftId: string=''; private inviteCode: string='';
  private author(): AlbumService {return new AlbumService(this.session!);}
  form(target: string): void {
    if(this.busy || this.running || this.page!=='albums' || (target!=='create' && target!=='join') || (target==='create' && this.canCreate!==true)) {return;}
    this.draftId=util.generateRandomUUID(); this.inviteCode=''; this.invitation=null; this.notice=''; this.page=target;
  }
  private async show(a: Album): Promise<void> {
    this.reset(); this.album=a; this.albums=[a].concat(this.albums.filter((old: Album)=>old.id!==a.id)); this.page='items';
    this.items=await this.session!.items(a);
  }
  async create(title: string,mode: string,days:number,total:number,per:number,encrypted:boolean=false): Promise<void> {
    await this.act(async()=>{
      if(this.page!=='create'||this.canCreate!==true){throw new Error(localized($r('app.string.ui_your_account_cannot_create_albums')));}
      if(!title.trim() || ![0,1,7,30].includes(days) || !Number.isInteger(total) || total<0 || total>128 ||
        (total>0 && (!Number.isInteger(per)||per<1||per>total))){throw new Error(localized($r('app.string.ui_check_album_creation_settings')));}
      const session=this.session!;
      const keys=new AlbumKeyStore(session.instance.api);
      if(encrypted && (session.instance.api!==official || deviceInfo.sdkApiVersion<22)){throw new Error(localized($r('app.string.ui_this_service_or_system_version_cannot_create_encrypted_albums')));}
      const keyID=encrypted?await keys.prepare(this.draftId):null;
      await keys.verify(this.draftId,keyID);
      const a=await this.author().create(this.draftId,title.trim(),days>0?"approval":mode,keyID??undefined);
      const msg=await this.author().configure(a,mode,days,total,per); await this.show(a); this.notice=msg;
    });
  }
  async scanInvite(raw:string):Promise<void>{
    if (officialInvitation(raw)) { await this.preview(raw); return; }
    let url=raw;
    if(raw.startsWith('friendalbum://join?')){
      const m=/^friendalbum:\/\/join\?url=([^&]+)&server=([^&]+)$/.exec(raw);
      try{if(!m || decodeURIComponent(m[2])!==this.instance?.api){throw new Error();}url=decodeURIComponent(m[1]);}
      catch{this.notice=localized($r('app.string.ui_switch_to_the_service_that_issued_this_invitation_first'));return;}
    }
    await this.preview(url);
  }
  fromHome:boolean=false;
  isPanel():boolean{return ['share','members','authority','storage','limits','encryption','create','join','admit','service-options','service-management'].includes(this.page);}
  homeBehind():boolean{return this.page==='albums' || this.page==='service-options' || this.page==="service-management" || this.page==='create' || this.page==='join' || (this.fromHome && this.isPanel());}
  closePanel():void{
    if(this.busy||!this.isPanel()){return;}
    this.cancelAction();
    if(this.page==='admit'){this.disconnect();return;}
    if(this.page==='authority' && this.operation==='accept'){this.page='items';return;}
    if(['storage','limits','authority','encryption'].includes(this.page)){this.page='members';}
    this.back();
  }
  async homeReview(a:Album):Promise<void>{
    if(this.busy||this.running||this.page!=='albums'||(a.shared!==false && a.assistant!==true)){return;}
    this.reset();this.album=a;this.fromHome=true;await this.review();
  }
  async preview(url:string): Promise<void> {
    await this.act(async()=>{
      if (officialInvitation(url)) { await this.enterOfficialInvitation(url.trim()); }
      else { await this.previewInvitation(url); }
    });
  }
  private async previewInvitation(url: string): Promise<void> {
    const code = this.author().code(url);
    this.invitation = await this.author().preview(code);
    this.inviteCode = code;
    if (this.invitation.status === 'joined') { await this.show(await this.author().joined(code)); }
  }
  private async enterOfficialInvitation(uri: string): Promise<void> {
    AppStorage.setOrCreate('pendingAlbumInvitation', uri);
    if (this.instance?.api !== official || !this.session || this.page === 'opening' || this.page === 'login') {
      await this.officialHome();
    } else if (this.page !== 'official-admit') {
      await this.resumeOfficialInvitation();
    }
  }
  private async resumeOfficialInvitation(): Promise<void> {
    const uri = AppStorage.get<string>('pendingAlbumInvitation') ?? '';
    if (this.instance?.api !== official || !officialInvitation(uri)) { return; }
    const wrapper = /^friendalbum:\/\/join\?url=([^&]+)&server=([^&]+)$/.exec(uri);
    const url = wrapper ? decodeURIComponent(wrapper[1]) : uri;
    if (this.page === 'items') { this.reset(); }
    this.page = 'join';
    this.invitation = null;
    this.inviteCode = '';
    await this.previewInvitation(url);
    if (AppStorage.get<string>('pendingAlbumInvitation') === uri) {
      AppStorage.setOrCreate('pendingAlbumInvitation', '');
    }
  }
  async applyInvite(name:string,note:string): Promise<void> {
    await this.act(async()=>{
      if(!this.invitation || this.invitation.status!=='new' || (this.invitation.mode!=='approval' && this.invitation.mode!=='link')){return;}
      this.invitation=await this.author().apply(this.inviteCode,name,note);
      if(this.invitation.status==='joined'){await this.show(await this.author().joined(this.inviteCode));} else {this.applications=await this.author().applications();}
    });
  }
  mediaGeneration:number=0;
  encryptionStatus: string = "";
  hasAlbumKey: boolean = false;
  keyRequestCode: string = "";
  private keyAttempt: number = 0;
  private base64: util.Base64Helper = new util.Base64Helper();

  openEncryption(): void {
    if (this.busy || !this.album || this.page !== "members") { return; }
    this.encryptionStatus="";
    this.hasAlbumKey=false;
    this.notice="";
    this.page="encryption";
  }
  private async readEncryption(session: Session, album: Album): Promise<void> {
    if (session.instance.api !== official) { this.encryptionStatus="legacy"; return; }
    const id = await protection(session, album);
    if (id && album.keyID !== id) {
      album.keyID=id;
      this.albums.forEach((row:Album)=>{if(row.id===album.id){row.keyID=id;}});
      this.albums=this.albums.slice();
      this.previews.clear();this.mediaGeneration++;
    }
    const key = id ? await new AlbumKeyStore(session.instance.api).key(album.id,id) : null;
    this.hasAlbumKey=!!key;
    key?.fill(0);
    this.encryptionStatus=id?"enabled":"disabled";
  }
  async refreshEncryption(): Promise<void> {
    await this.act(async () => {
      if (!this.album || !this.session || this.page !== "encryption") { return; }
      this.encryptionStatus="";
      this.hasAlbumKey=false;
      await this.readEncryption(this.session,this.album);
    });
  }
  async enableEncryption(): Promise<void> {
    await this.act(async () => {
      const a=this.album,s=this.session;
      if (!a || a.shared!==false || !s || s.instance.api!==official || this.page!=="encryption" ||
        this.encryptionStatus!=="disabled" || deviceInfo.sdkApiVersion<22) { return; }
      const keys=new AlbumKeyStore(s.instance.api);
      const id=await keys.prepare(a.id);
      const result=await s.call<AlbumProtection>("/"+a.id+"/encryption","POST",JSON.stringify({keyID:id}));
      if(result.version!==1 || result.keyID!==id){throw new Error(localized($r('app.string.ui_the_service_did_not_confirm_the_encryption_status_reload_it')));}
      await keys.verify(a.id,id);
      await this.readEncryption(s,a);
    });
  }
  cancelKeyRequest(): void { this.keyAttempt++;this.keyRequestCode=""; }
  private decodeKeyPart(value:string):Uint8Array {
    const bytes=this.base64.decodeSync(value);
    if(bytes.length!==32 || this.base64.encodeToStringSync(bytes)!==value){throw new Error(localized($r('app.string.ui_invalid_device_code_format')));}
    return bytes;
  }
  private parseKeyRequest(code:string):DeviceRequest {
    const a=this.album;
    const match=/^twelve-key:\/\/request\/([a-f0-9-]+)\/([a-f0-9]{64})\?pk=([^#&]+)#([^#]+)$/.exec(code);
    if(!match||!a||match[1]!==a.id||match[2]!==a.keyID){throw new Error(localized($r('app.string.ui_this_device_code_does_not_match_the_album_or_key')));}
    return {key:this.decodeKeyPart(decodeURIComponent(match[3])),challenge:this.decodeKeyPart(decodeURIComponent(match[4]))};
  }
  validKeyRequest(code:string):boolean {
    try{this.parseKeyRequest(code);return true;}catch{return false;}
  }
  async approveKeyRequest(code:string):Promise<void>{
    await this.act(async()=>{
      const a=this.album,s=this.session,id=a?.keyID;
      if(!a || a.shared!==false || !id || !s || s.instance.api!==official || this.page!=="encryption" || deviceInfo.sdkApiVersion<22){return;}
      if(await protection(s,a)!==id){throw new Error(localized($r('app.string.ui_encryption_state_has_changed')));}
      const recipient=this.parseKeyRequest(code);
      const keys=new AlbumKeyStore(s.instance.api);
      const key=await keys.key(a.id,id);
      if(!key){throw new Error(localized($r('app.string.ui_this_device_has_no_album_key_yet')));}
      try{
        const info=concatenate([utf8(await keys.grantContext(a.id,id)),recipient.challenge]);
        const envelope=await wrapGrant(key,recipient.key,info);
        const body:Record<string,string>={"publicKey":this.base64.encodeToStringSync(recipient.key),"envelope":this.base64.encodeToStringSync(envelope)};
        await s.call<Object>("/"+a.id+"/key-approval","POST",JSON.stringify(body));
        this.notice=localized($r('app.string.ui_device_authorized'));
      } finally {key.fill(0);}
    });
  }
  async requestAlbumKey():Promise<void>{
    const a=this.album,s=this.session,id=a?.keyID;
    if(this.busy || !a || !id || !s || s.instance.api!==official || this.page!=="encryption" ||
      this.hasAlbumKey || this.keyRequestCode || deviceInfo.sdkApiVersion<22){return;}
    const attempt=++this.keyAttempt;
    let pair:GrantKeyPair|null=null;
    this.busy=true;
    this.notice="";
    try{
      if(await protection(s,a)!==id){throw new Error(localized($r('app.string.ui_album_encryption_state_has_changed')));}
      pair=await grantKeyPair();
      const challenge=(await cryptoFramework.createRandom().generateRandom(32)).data;
      const pub=this.base64.encodeToStringSync(pair.publicKey);
      const body:Record<string,string>={"publicKey":pub};
      await s.call<Object>("/"+a.id+"/key-request","POST",JSON.stringify(body));
      if(attempt!==this.keyAttempt || this.page!=="encryption"){return;}
      this.keyRequestCode="twelve-key://request/"+a.id+"/"+id+"?pk="+encodeURIComponent(pub)+"#"+encodeURIComponent(this.base64.encodeToStringSync(challenge));
      this.busy=false;
      const keys=new AlbumKeyStore(s.instance.api);
      const info=concatenate([utf8(await keys.grantContext(a.id,id)),challenge]);
      const deadline=Date.now()+300000;
      while(attempt===this.keyAttempt && this.page==="encryption" && Date.now()<deadline){
        await new Promise<void>((resolve:()=>void)=>setTimeout(resolve,2000));
        if(attempt!==this.keyAttempt || this.page!=="encryption"){return;}
        const result=await s.call<KeyReply>("/"+a.id+"/key-request");
        if(result.envelope){
          const secret=await unwrapGrant(this.base64.decodeSync(result.envelope),pair,info,id);
          try{
            if(attempt!==this.keyAttempt || this.page!=="encryption"){return;}
            if(await protection(s,a)!==id || attempt!==this.keyAttempt){return;}
            await keys.install(a.id,id,secret);
            if(attempt!==this.keyAttempt){return;}
            this.previews.clear();this.mediaGeneration++;
            this.hasAlbumKey=true;
            this.notice=localized($r('app.string.ui_this_device_is_authorized'));
            return;
          }finally{secret.fill(0);}
        }
      }
      if(attempt===this.keyAttempt){this.notice=localized($r('app.string.ui_this_device_code_has_expired_generate_a_new_one'));}
    }catch(e){if(attempt===this.keyAttempt){this.error(e as Error);}}
    finally{
      pair?.privateKey.fill(0);
      if(attempt===this.keyAttempt){this.keyRequestCode="";this.busy=false;}
    }
  }
  confirmingAction: AlbumDestructiveAction | null = null;
  private confirmingTag: string = '';
  private staleLeaveTag: string = '';
  private submittingAction: boolean = false;
  private closeConfirmation: (() => void) | null = null;
  managementRevision: number = 0;
  private mediaRoleChanged: (() => void) | null = null;

  watchMediaRole(change: () => void): void { this.mediaRoleChanged = change; }
  unwatchMediaRole(change: () => void): void {
    if (this.mediaRoleChanged === change) { this.mediaRoleChanged = null; }
  }

  private listedAlbum(): Album | undefined {
    return this.albums.find((row: Album) => row.id === this.album?.id);
  }
  serverMembership(): boolean | undefined { return this.listedAlbum()?.shared; }
  albumAction(): AlbumDestructiveAction | null {
    const shared = this.serverMembership();
    const capabilities = this.instance?.capabilities;
    if (shared === false && capabilities?.dissolveAlbum === true) { return AlbumDestructiveAction.Dissolve; }
    if (shared === true && capabilities?.leaveAlbum === true && this.leaveTag()) { return AlbumDestructiveAction.Leave; }
    return null;
  }
  private leaveTag(): string {
    const tag = this.listedAlbum()?.membershipETag;
    return typeof tag === 'string' && tag !== this.staleLeaveTag && /^"[\x21\x23-\x7e\x80-\xff]*"$(?![\s\S])/.test(tag) ? tag : '';
  }
  photoAction(item: Item): AlbumDestructiveAction | null {
    if (this.instance?.capabilities?.deletePhoto === true && typeof this.serverMembership() === 'boolean' &&
        this.listedAlbum()?.canDeletePhotos === true && ['photo', 'livePhoto'].includes(item.kind)) { return AlbumDestructiveAction.DeletePhoto; }
    return null;
  }
  confirmAlbumAction(close: () => void): void {
    if (!this.busy && this.page === 'members' && this.albumAction() !== null) {
      this.closeConfirmation = close;
      this.confirmingAction = this.albumAction();
      this.confirmingTag = this.confirmingAction === AlbumDestructiveAction.Leave ? this.leaveTag() : '';
    }
  }
  cancelAction(): void {
    if (this.submittingAction) { return; }
    const close = this.closeConfirmation;
    this.closeConfirmation = null;
    this.confirmingAction = null;
    this.confirmingTag = '';
    close?.();
  }
  private async deletionSlot(session: Session, album: Album, state: string, photo: string): Promise<asset.AssetMap> {
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: new util.TextEncoder().encodeInto(JSON.stringify(
      ['twelve.deletion.v1', session.instance.api, session.member, album.id, state, photo])) });
    const slot: asset.AssetMap = new Map();
    slot.set(asset.Tag.ALIAS, (await md.digest()).data);
    return slot;
  }
  private async pendingDeletion(slot: asset.AssetMap): Promise<PendingDeletion | null> {
    const query: asset.AssetMap = new Map(slot);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const rows = await asset.query(query);
      return rows.length ? JSON.parse(new util.TextDecoder().decodeWithStream(
        rows[0].get(asset.Tag.SECRET) as Uint8Array)) as PendingDeletion : null;
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) { return null; }
      throw e as Error;
    }
  }
  private async forgetDeletion(slot: asset.AssetMap): Promise<void> {
    try { await asset.remove(slot); }
    catch (e) { if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) { throw e as Error; } }
  }
  // A retry keeps the persisted key until its receipt or a terminal response.
  private async executeDeletion(session: Session, album: Album, state: string, photo: string, tag: string): Promise<boolean> {
    const slot = await this.deletionSlot(session, album, state, photo);
    let operation = await this.pendingDeletion(slot);
    if (operation?.condition === tag && Date.now() - operation.started >= 7 * 86400000) {
      await this.forgetDeletion(slot);
      return false;
    }
    if (!operation || operation.condition !== tag) {
      operation = { key: util.generateRandomUUID(), started: Date.now(), condition: tag };
      const entry: asset.AssetMap = new Map(slot);
      entry.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(JSON.stringify(operation)));
      entry.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      await asset.add(entry);
    }
    try {
      await session.delete(album, state, operation.key, photo, tag);
    } catch (e) {
      if (!this.deletionRetryable(e as Error)) { await this.forgetDeletion(slot).catch(() => {}); }
      throw e as Error;
    }
    await this.forgetDeletion(slot).catch(() => {});
    return true;
  }
  private deletionRetryable(error: Error): boolean {
    return !(error instanceof Failure) || error.status >= 500 || error.status === 408 || error.status === 429;
  }
  async submitAction(): Promise<string> {
    const action = this.confirmingAction;
    const album = this.listedAlbum();
    const session = this.session;
    const tag = this.confirmingTag;
    if (!session || !album || action === null || this.busy || this.running) { return ''; }
    if (this.albumAction() !== action || (action === AlbumDestructiveAction.Leave && tag !== this.leaveTag())) {
      this.cancelAction();
      this.notice = localized($r('app.string.ui_your_permissions_or_membership_have_changed_please_confirm_again'));
      return '';
    }
    this.busy = true;
    this.submittingAction = true;
    this.notice = '';
    try {
      const completed = await this.executeDeletion(session, album,
        action === AlbumDestructiveAction.Dissolve ? 'dissolved' : 'left', '', tag);
      this.submittingAction = false;
      this.cancelAction();
      if (completed) { this.updateAlbumRoles(this.albums.filter((row: Album) => row.id !== album.id)); }
      await this.reconcileDeletion(session);
      if (!completed) { this.notice = localized($r('app.string.ui_this_confirmation_expired_confirm_again')); }
      return '';
    } catch (e) {
      const error = e as Error;
      if (this.deletionRetryable(error)) { return this.displayError(error); }
      this.submittingAction = false;
      this.cancelAction();
      if (e instanceof Failure && e.status === 412) { this.staleLeaveTag = tag; }
      await this.reconcileDeletion(session);
      this.error(error);
      if (e instanceof Failure && e.status === 412) { this.notice = localized($r('app.string.ui_membership_changed_confirm_again')); }
      return '';
    } finally {
      this.busy = false;
      this.submittingAction = false;
    }
  }

  photoDeletionError: string = '';
  photoDeletionRetry: string[] = [];

  deletablePhotos(ids: string[]): Item[] {
    const selected = new Set<string>(ids);
    return this.items.filter((item: Item) => selected.has(item.id) && this.photoAction(item) !== null);
  }
  clearPhotoDeletionError(): void {
    this.photoDeletionError = '';
    this.photoDeletionRetry = [];
  }
  async deletePhotos(albumID: string, ids: string[], fromSelection: boolean): Promise<void> {
    const session = this.session;
    const album = this.listedAlbum();
    if (!session || !album || album.id !== albumID || this.page !== 'items' || this.busy || this.running) { return; }
    const photos = this.deletablePhotos(ids);
    if (!ids.length || photos.length !== ids.length) {
      this.clearPhotoDeletionError();
      this.photoDeletionError = localized($r('app.string.ui_the_photo_or_delete_permissions_changed_confirm_again'));
      return;
    }

    this.busy = true;
    this.clearPhotoDeletionError();
    const removed = new Set<string>();
    const retry: string[] = [];
    let message = '';
    let needsConfirmation = false;
    try {
      for (const photo of photos) {
        try {
          if (await this.executeDeletion(session, album, 'deleted', photo.id, '')) {
            removed.add(photo.id);
          } else {
            message ||= localized($r('app.string.ui_this_confirmation_has_expired'));
            needsConfirmation = true;
          }
        } catch (e) {
          if (e instanceof Failure && e.code === 'PHOTO_NOT_FOUND') {
            removed.add(photo.id);
            continue;
          }
          const error = e as Error;
          message ||= this.displayError(error);
          if (this.deletionRetryable(error)) { retry.push(photo.id); }
          else { needsConfirmation = true; }
          if (e instanceof Failure && (e.status === 401 || e.status === 403)) { break; }
        }
      }
      if (fromSelection) {
        this.selected = photos.filter((photo: Item) => !removed.has(photo.id)).map((photo: Item) => photo.id);
      }
      this.updateMedia(this.items.filter((item: Item) => !removed.has(item.id)));
      await this.reconcileDeletion(session);
      if (this.album?.id !== albumID || !message) { return; }
      this.photoDeletionRetry = this.deletablePhotos(retry).map((photo: Item) => photo.id);
      this.photoDeletionError = message + (needsConfirmation ? localized($r('app.string.ui_confirm_again_to_retry_deletion_3')) : '');
    } finally {
      this.busy = false;
    }
  }
  private async reconcileDeletion(session: Session): Promise<void> {
    try {
      this.updateAlbumRoles(await session.albums());
      if (this.album) { this.updateMedia(await session.items(this.album)); }
    } catch (e) { this.error(e as Error); }
  }
  private updateMedia(rows: Item[]): void {
    const ids = new Set<string>(rows.map((i: Item) => i.id));
    const removed = this.items.filter((item: Item) => !ids.has(item.id));
    if (removed.length) {
      this.mediaRoleChanged?.();
      this.previews.clear();
      this.mediaGeneration++;
      this.saved = this.saved.filter((id: string) => ids.has(id));
      removed.forEach((item: Item) => this.errors.delete(item.id));
    }
    this.manifestNeedsRefresh = false;
    this.items = rows;
    this.selected = this.selected.filter((id: string) => ids.has(id));
  }
  private clearManagement(): void {
    this.managementRevision++;
    this.membership = null;
    this.storage = null;
    this.limits = null;
    this.operation = '';
    this.targetID = '';
    this.targetName = '';
  }
  private updateAlbumRoles(rows: Album[]): void {
    const previous = this.album;
    this.albums = rows;
    if (!previous) { return; }
    const current = this.listedAlbum();
    if (!current) {
      this.mediaRoleChanged?.();
      this.reset();
      this.page = 'albums';
      return;
    }
    this.album = current;
    if (current.membershipETag !== this.staleLeaveTag) { this.staleLeaveTag = ''; }
    if (this.confirmingAction === AlbumDestructiveAction.Leave && this.confirmingTag !== this.leaveTag()) {
      this.cancelAction();
      this.notice = localized($r('app.string.ui_your_permissions_or_membership_have_changed_please_confirm_again'));
    }
    if (maySave(previous) && !maySave(current)) {
      this.mediaRoleChanged?.();
      this.selecting = false;
      this.selected = [];
      this.errors = new Map();
      this.cancelMoving();
    }
    if ((!previous.access || previous.access === 'contribute') && current.access &&
        current.access !== 'contribute') { this.queue = []; this.uploadStatus = ''; }
    if (previous.shared !== current.shared || previous.assistant !== current.assistant) {
      this.cancelAction();
      if (previous.shared === false && current.shared !== false) { this.mediaRoleChanged?.(); }
      this.clearManagement();
      if (['storage', 'limits', 'authority'].includes(this.page)) { this.page = 'members'; }
    }
  }
  private readingAlbumRole: boolean = false;
  private manifestNeedsRefresh: boolean = false;
  async refreshAlbumRole(): Promise<void> {
    const session = this.session;
    const album = this.album;
    if (!session || !album || this.busy || this.running || this.readingAlbumRole) { return; }
    this.readingAlbumRole = true;
    try {
      const rows = await session.albums();
      if (session !== this.session || album !== this.album || this.busy || this.running) { return; }
      const revision = this.managementRevision;
      this.updateAlbumRoles(rows);
      const current = this.album;
      if (current && current.revision !== album.revision) { this.manifestNeedsRefresh = true; }
      if (current && this.manifestNeedsRefresh) {
        const manifest = await session.items(current);
        if (session !== this.session || current !== this.album || this.busy || this.running) { return; }
        this.updateMedia(manifest);
      }
      if (revision !== this.managementRevision && this.page === 'members' && this.canManage()) {
        await this.review();
      }
    } catch (e) {
      if (session === this.session && album === this.album && !this.busy && !this.running &&
          e instanceof Failure && (e.status === 401 || e.code === 'ADMISSION_REQUIRED' ||
          e.code === 'CONNECTION_REQUIRED')) { this.error(e as Error); }
    } finally { this.readingAlbumRole = false; }
  }
  canManage():boolean{return this.album?.shared===false || this.album?.assistant===true;}
  async cover(ctx:common.UIAbilityContext,a:Album):Promise<string>{
    const s=this.session;if(!s || !this.albums.some((row:Album)=>row.id===a.id)){return '';}
    const generation = this.mediaGeneration;
    try {
      const item = await s.cover(a);
      const current = this.albums.find((row: Album) => row.id === a.id);
      return item && s === this.session && current && current.revision === a.revision &&
        generation === this.mediaGeneration ? await this.previews.thumbnail(ctx, s, a, item) : '';
    } catch { return ''; }
  }
  qr():string{return this.link?this.author().qr(this.link):'';}
  storage:StoragePolicy|null=null;limits:DownloadPolicy|null=null;
  async resource(target:string,storage?:StoragePolicy,total?:number,per?:number):Promise<void>{
    await this.act(async()=>{
      if(!this.membership?.isOwner || !this.album || !['storage','limits'].includes(target)){return;}
      this.page=target;
      if(target==='storage'){this.storage=await this.author().storage(this.album,storage);}
      else{this.limits=await this.author().downloads(this.album,total!==undefined && per!==undefined?{albumLimit:total,memberLimit:per}:undefined);}
      if(storage || total!==undefined){this.notice=localized($r('app.string.ui_settings_saved'));}
    });
  }
  operation:string='';targetID:string='';targetName:string='';
  authorityForm(op:string,id:string,name:string):void{
    if(this.busy || !this.album || this.instance?.auth==='device'){return;}
    if(op==='accept'?this.album.handoffID!==id:!this.membership?.isOwner){return;}
    this.operation=op;this.targetID=id;this.targetName=name;this.notice='';this.page='authority';
  }
  async authorize(phone:string,code:string):Promise<void>{
    await this.act(async()=>{
      const a=this.album;if(!a || this.page!=='authority'){return;}
      await this.author().authority(a,this.operation,this.targetID,phone.trim(),code.trim());
      this.membership=null;this.page='items';
      this.updateAlbumRoles(await this.session!.albums());
      if(!this.album){this.reset();this.page='albums';return;}
      if(this.canManage()){this.page='members';this.membership=await this.author().membership(this.album);}
      this.notice=localized($r('app.string.ui_administrator_settings_updated'));
    });
  }
  async resetInvite():Promise<void>{await this.act(async()=>{
    if(!this.membership?.isOwner || !this.album){return;}await this.author().share(this.album,true);this.notice=localized($r('app.string.ui_new_invitation_link_created'));
  });}
  async inviteLink(share?: (link: string) => Promise<void>): Promise<void> {
    await this.act(async () => {
      const album = this.album;
      if (!album) { return; }
      if (!share) { this.page = 'share'; this.link = ''; }
      const link = await this.author().share(album);
      if (share) { await share(link); } else { this.link = link; }
    });
  }
  async review(fields?:Record<string,string>): Promise<void> {
    await this.act(async () => {
      if (!this.album || !this.session) { return; }
      const wasOwner = this.serverMembership() === false;
      this.updateAlbumRoles(await this.session.albums());
      if (fields && (!this.canManage() || (wasOwner && this.serverMembership() !== false))) { return; }
      if (!this.album || (this.serverMembership() === undefined && !this.canManage())) { return; }
      this.page = 'members';
      this.membership = null;
      if (this.canManage()) {
        const membership = await this.author().membership(this.album, fields);
        if (membership.isOwner !== (this.album.shared === false)) {
          this.updateAlbumRoles(await this.session.albums());
          return;
        }
        this.membership = membership;
      }
    });
  }
  private async officialHome():Promise<void>{
    const s = await this.discoverOfficial();
    if (this.instance && this.instance.api !== official) { this.reset(); }
    this.connect(s);
    this.page='opening';this.session=await login(s,'','','');await this.list();
    await this.resumeOfficialInvitation();
  }
  private async discoverOfficial(forAdmission: boolean = false): Promise<Instance> {
    let instance: Instance;
    try { instance = await inspect(official, forAdmission ? await admissionCandidate() : ''); }
    catch { throw new Error(localized($r('app.string.ui_couldnt_connect_to_the_twelve_official_service_try_again'))); }
    if (instance.auth !== 'device' || instance.password) {
      throw new Error(localized($r('app.string.ui_official_device_registration_is_temporarily_unavailable_try_again_later')));
    }
    return instance;
  }
  officialCodeRequired: boolean = false;
  beginOfficialAdmission(): void {
    if (!this.busy && !this.running) {
      this.notice = '';
      this.officialCodeRequired = false;
      this.page = 'official-admit';
    }
  }
  async connectOfficial(code?: string): Promise<string> {
    if (this.busy || this.running || this.page !== 'official-admit') { return ''; }
    this.busy = true;
    try {
      const instance = await this.discoverOfficial(code !== undefined);
      if (code !== undefined && !supportsShortAdmission(instance)) {
        return localized($r('app.string.ui_the_official_service_is_not_accepting_five_character_invitations_yet'));
      }
      const session = code === undefined ? await login(instance, '', '', '') : await admitShortOfficial(instance, code);
      if (this.instance?.api !== official) { this.reset(); }
      this.instance = instance;
      this.session = session;
      await this.list();
      await this.resumeOfficialInvitation();
      return '';
    } catch (e) {
      const error = e as Error;
      if (code === undefined && error instanceof Failure && error.code === 'ADMISSION_REQUIRED') {
        this.officialCodeRequired = true;
      }
      const message = error instanceof Failure && error.code === 'ADMISSION_REQUIRED' ?
        (code === undefined ? localized($r('app.string.ui_this_device_needs_a_five_character_invitation_code_to_join')) : localized($r('app.string.ui_the_device_invitation_code_is_invalid_expired_or_already_used'))) :
        code !== undefined && error instanceof Failure && error.status === 404 ?
          localized($r('app.string.ui_the_official_service_is_not_accepting_five_character_invitations_yet')) : this.displayError(error, true);
      if (this.page !== 'official-admit') { this.error(error); }
      return message;
    } finally { this.busy = false; }
  }
  connect(s: Instance): void { this.nasPass="";this.session=null;this.canCreate=null;this.albums=[];this.applications=[]; this.instance = s; this.page = s.password ? "password" : "login"; this.notice = ''; }
  selecting:boolean=false;
  changeSelection():void {if(!this.busy && !this.running){this.selecting=!this.selecting;this.selected=[];}}
  private reset(): void { this.clearPhotoDeletionError(); this.staleLeaveTag='';this.manifestNeedsRefresh=false;this.cancelAction();this.clearManagement();this.link='';this.cancelKeyRequest();this.cancelMoving(); this.fromHome=false;this.selecting=false; this.queue=[]; this.uploadStatus=''; this.previews.clear(); this.items=[]; this.selected=[]; this.saved=[]; this.errors=new Map(); this.album=null; }
  back(): void {
    if (this.confirmingAction !== null) { this.cancelAction(); return; }
    if (this.busy || this.running) { return; }
    if (this.page==='items' && this.selecting) { this.changeSelection(); return; }
    this.notice='';
    if(this.page==="encryption"){this.cancelKeyRequest();}
    if (this.page === 'service-options' || this.page === 'service-management') {
      this.serviceDetails = null; this.page = 'albums'; return;
    }
    if (this.page==="login" && this.instance?.password) { this.nasPass="";this.page="password";return; }
    if (this.page==='create'||this.page==='join'){this.page='albums';this.invitation=null;this.inviteCode='';}
    else if(this.page==='authority'){this.page=this.operation==='accept'?'items':'members';}
    else if(this.page==='storage'||this.page==='limits'||this.page==='encryption'){this.page='members';this.storage=null;this.limits=null;}
    else if(this.page==='members'||this.page==='share'){this.link='';this.membership=null;this.storage=null;this.limits=null;if(this.fromHome){this.reset();this.page='albums';this.refresh();}else{this.page='items';}}
    else if (this.page==='items') { this.reset(); this.page='albums'; }
    else { this.reset(); this.instance=null; this.session=null; this.albums=[]; this.applications=[]; this.page='login'; }
  }
  private displayError(e: Error, hosted: boolean = this.instance?.api === official): string {
    return hosted && !(e instanceof Failure) && /https?:|[a-z0-9-]+\.[a-z]{2,}/i.test(e.message||'') ? localized($r('app.string.ui_couldnt_complete_the_action_try_again')) : e.message || localized($r('app.string.ui_unexpected_service_response_try_again'));
  }
  private error(e: Error): void {
    this.notice=this.displayError(e);
    if (e instanceof Failure) {
      if(e.code==='CREATE_FORBIDDEN'){this.canCreate=false; this.page='albums';}
      if (e.code==='ADMISSION_REQUIRED') {
        this.reset();this.albums=[];this.applications=[];this.canCreate=null;
        this.officialCodeRequired = this.instance?.api === official;
        this.page = this.officialCodeRequired ? 'official-admit' : 'admit';
        this.notice = '';
      }
      else if (e.status===401 || e.code==='CONNECTION_REQUIRED') {
        this.reset(); this.session=null; this.albums=[];this.applications=[];this.canCreate=null;
        if(e.code==='CONNECTION_REQUIRED'){this.nasPass='';}
        this.page = this.instance?.api === official ? 'official-admit' :
          this.instance?.password && !this.nasPass ? 'password' : 'login';
      }
    }
  }
  private async act(fn: () => Promise<void>): Promise<void> {
    if (this.busy || this.running) { return; }
    this.busy=true; this.notice='';
    try { await fn(); } catch(e) { this.error(e as Error); } finally { this.busy=false; }
  }
  async sms(phone: string): Promise<void> { await this.act(async () => { await sendSMS(phone); this.notice=localized($r('app.string.ui_verification_code_sent')); }); }
  async signIn(phone: string,code: string): Promise<void> {
    await this.act(async () => {
      const instance = this.instance;
      if (!instance || this.page !== "login" || (instance.password && !this.nasPass)) { return; }
      this.applications=[];
      this.session=await loginWithConnection(instance,this.nasPass,phone.trim(),code.trim());
      await this.list();
    });
  }
  async unlockNAS(password: string): Promise<void> {
    await this.act(async () => {
      const instance = this.instance;
      if (!instance?.password || this.page !== "password") { return; }
      this.nasPass = await connectionPass(instance, password);
      if (instance.auth === "device") {
        this.session = await loginWithConnection(instance, this.nasPass, "", "");
        await this.list();
      } else {
        this.page = "login";
      }
    });
  }
  async admit(code: string): Promise<void> {
    await this.act(async () => {
      const instance = this.instance;
      if (this.page !== 'admit' || !instance || !this.session) { return; }
      if (instance.api === official) { return; }
      try {
        const body: Record<string,string> = { 'code': code.trim() };
        await this.session.call<Object>('/admission', 'POST', JSON.stringify(body));
      } catch(e) {
        if(e instanceof Failure && e.code==='ADMISSION_REQUIRED'){throw new Error(localized($r('app.string.ui_the_device_invitation_code_is_invalid_expired_or_already_used')));}
        throw e as Error;
      }
      try{await this.list();}catch(e){throw new Error(localized($r('app.string.ui_device_approved_but_the_album_could_not_be_loaded'))+this.displayError(e as Error));}
    });
  }
  private async list(): Promise<void> { this.albums=await this.session!.albums(); this.page='albums';
    if(this.instance && this.instance.api!==official){
      try { await this.connections.remember(this.instance.api); } catch {}
    }
    if(this.instance?.api===official){await this.connections.record(true);} this.canCreate=null; this.canCreate=await this.author().mayCreate();
    try {this.applications=await this.author().applications();} catch(e) {if(!(e instanceof Failure)||e.status!==404){throw e as Error;} this.applications=[];}
  }
  async refreshMedia():Promise<void>{
    await this.act(async()=>{
      const a=this.album;if(!a || !this.session){return;}
      this.updateAlbumRoles(await this.session.albums());
      if (!this.album) { return; }
      const rows=await this.session.items(this.album);
      if (this.album?.id === a.id) { this.updateMedia(rows); }
    });
  }
  async refresh(): Promise<void> { await this.act(async () => { await this.list(); }); }
  async open(a: Album): Promise<void> {
    if (this.busy || !this.session) { return; }
    this.reset();
    this.album = a;
    this.page = 'items';
    await this.refreshMedia();
  }
  async detailOriginal(ctx:common.UIAbilityContext,i:Item,progress:(n:number)=>void):Promise<Staged>{
    const a=this.album,s=this.session;
    if(!s || !a || !this.items.some((row:Item)=>row.id===i.id)){throw new Error(localized($r('app.string.ui_album_closed')));}
    const p=await stage(ctx,s,a,i,progress);
    if(s!==this.session || this.album?.id!==a.id || !this.album || !maySave(this.album) ||
      !this.items.some((row:Item)=>row.id===i.id)){discardStaged(p);throw new Error(localized($r('app.string.ui_album_permissions_changed')));}
    return p;
  }
  async authorizeOriginal(item:Item):Promise<void>{
    const a=this.album,s=this.session;
    if(!a || !s || !maySave(a) || !this.items.some((row:Item)=>row.id===item.id)){throw new Error(localized($r('app.string.ui_album_permissions_changed')));}
    const base="/"+a.id+"/items/"+item.id+"/";
    await s.call<Object>(base+"original","POST");
    if(item.kind==="livePhoto"){await s.call<Object>(base+"paired","POST");}
    if(this.session!==s || this.album?.id!==a.id || !this.album || !maySave(this.album) ||
      !this.items.some((row:Item)=>row.id===item.id)){
      throw new Error(localized($r('app.string.ui_album_permissions_changed')));
    }
  }
  pendingMoving:Staged|null=null;
  private confirmMoving:((msg:string)=>void)|null=null;
  private waitForMoving(p:Staged):Promise<string>{
    return new Promise<string>((done)=>{this.confirmMoving=done;this.pendingMoving=p;});
  }
  cancelMoving():void{if(this.confirmMoving){this.confirmMoving(localized($r('app.string.ui_permission_to_save_live_photos_was_not_granted')));}this.confirmMoving=null;this.pendingMoving=null;}
  async saveMoving(ctx:common.UIAbilityContext):Promise<void>{
    const p=this.pendingMoving,done=this.confirmMoving;
    if(!p || !done){return;}
    this.pendingMoving=null;this.confirmMoving=null;
    try{await this.authorizeOriginal(p.item);await publishMoving(ctx,p);done('');}catch(e){done(this.displayError(e as Error));}
  }
  async thumbnail(ctx: common.UIAbilityContext,i: Item): Promise<string> {
    return this.session && this.album ? this.previews.thumbnail(ctx,this.session,this.album,i) : '';
  }
  uploading:boolean=false;uploadStopping:boolean=false;uploadCount:number=0;uploadDone:number=0;
  uploadBytes:number=0;uploadSize:number=0;downloadIndex:number=0;waiting:boolean=false;
  queue:UploadEntry[]=[]; uploadStatus:string='';
  async upload(ctx:common.UIAbilityContext,pick:boolean):Promise<void>{
    await this.act(async()=>{
      const a=this.album;
      if(!a || (a.access && a.access!=='contribute')){throw new Error(localized($r('app.string.ui_uploads_are_disabled_for_this_album')));}
      if(pick){
        if(this.queue.length){return;}
        const result=await new photoAccessHelper.PhotoViewPicker().select({MIMEType:photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE,maxSelectNumber:20,isOriginalSupported:true});
        this.queue=result.photoUris.map((uri:string):UploadEntry=>({uri:uri,id:util.generateRandomUUID(),original:result.isOriginalPhoto}));
        if(!this.queue.length){return;}
      }
      this.uploading=true;this.uploadStopping=false;this.uploadCount=this.queue.length;this.uploadDone=0;this.uploadStatus='';
      try{
        while(this.queue.length && !this.uploadStopping){
          this.uploadSize=0;this.uploadBytes=0;
          await sendOriginal(ctx,this.session!,a,this.queue[0],(n:number,total:number)=>{this.uploadSize=total;this.uploadBytes=n;});
          this.queue=this.queue.slice(1);this.uploadDone++;
        }
        this.uploadStatus=this.queue.length?localized($r('app.string.ui_remaining_uploads_stopped')):localized($r('app.string.ui_upload_complete'));this.items=await this.session!.items(a);
      }finally{this.uploading=false;if(this.queue.length&&!this.uploadStopping){this.uploadStatus=localized($r('app.string.ui_still_waiting_for'))+this.queue.length+localized($r('app.string.ui_upload_confirmations'));}}
    });
  }
  discardUploads():void{if(!this.busy){this.queue=[];this.uploadStatus='';}}
  toggle(id: string): void { if (!this.running) { this.selected=this.selected.includes(id) ? this.selected.filter((v: string)=>v!==id) : this.selected.concat(id); } }
  canSaveItem(item: Item): boolean {
    return !!this.album && maySave(this.album) && supported(item) && !this.saved.includes(item.id);
  }
  canSelectItem(item: Item): boolean { return this.canSaveItem(item) || this.photoAction(item) !== null; }
  private selectable():string[]{return this.items.filter((item: Item)=>this.canSelectItem(item)).map((item: Item)=>item.id);}
  allSelected():boolean{const ids=this.selectable();return ids.length>0 && ids.every((id:string)=>this.selected.includes(id));}
  all():void{this.selected=this.allSelected()?[]:this.selectable();}
  detailSaved(i:Item):void {if(this.items.some((row:Item)=>row.id===i.id) && !this.saved.includes(i.id)){this.saved=this.saved.concat(i.id);this.selected=this.selected.filter((id:string)=>id!==i.id);}}
  failures(): string[] { return Array.from(this.errors.keys()); }
  private mark(id: string,msg: string): void {
    const next=new Map(this.errors);
    if (msg) { next.set(id,msg); } else {
      next.delete(id); this.saved=this.saved.concat(id); this.selected=this.selected.filter((v: string)=>v!==id); this.done++;
    }
    this.errors=next;
  }
  async download(ctx: common.UIAbilityContext,ids: string[]): Promise<void> {
    const a=this.album; const s=this.session;
    if (!a || !s || !maySave(a) || this.busy || this.running) { return; }
    const queue=this.items.filter((i: Item)=>ids.includes(i.id) && supported(i) && !this.saved.includes(i.id));
    if (!queue.length) { return; }
    this.running=true; this.stopped=false;this.waiting=false;this.downloadIndex=0; this.done=0; this.total=queue.length; this.notice='';
    try {
      for (let offset=0; offset<queue.length && !this.stopped; offset+=20) {
        const batch: Staged[]=[];
        try {
          for (const i of queue.slice(offset,offset+20)) {
            if (this.stopped) { break; }
            this.current=i.components.original.filename;this.waiting=false;this.bytes=0;this.size=0;
            try { batch.push(await stage(ctx,s,a,i,(n: number)=>{this.size=i.components.original.size+(i.components.paired?.size??0);this.bytes=n;},(v:boolean)=>{this.waiting=v;if(v){this.size=0;}})); }
            catch(e) { this.mark(i.id,this.displayError(e as Error)); }
            this.downloadIndex++;this.size=0;this.bytes=0;
          }
          if (batch.length && !this.stopped) {
            this.current=localized($r('app.string.ui_waiting_for_gallery_confirmation')); this.size=0; this.bytes=0;
            try {
              const still:Staged[]=[];
              for(const p of batch){
                if(p.pairedPath || this.stopped){continue;}
                try{await this.authorizeOriginal(p.item);still.push(p);}
                catch(e){this.mark(p.item.id,this.displayError(e as Error));}
              }
              if(still.length && !this.stopped){await publish(ctx,still,(id:string,msg:string)=>this.mark(id,msg));}
              for(const p of batch){
                if(this.stopped || s!==this.session || a.id!==this.album?.id){break;}
                if(p.pairedPath){this.current=p.item.components.original.filename;this.mark(p.item.id,await this.waitForMoving(p));}
              }
            }
            catch { for (const p of batch) { if (!this.saved.includes(p.item.id)) { this.mark(p.item.id,localized($r('app.string.ui_the_gallery_did_not_finish_saving_try_again'))); } } }
          }
        } finally { for (const p of batch) { discardStaged(p); } }
      }
      this.notice=this.stopped ? localized($r('app.string.ui_stopped_previously_saved_originals_are_safe')) : localized($r('app.string.ui_saved_this_time'))+this.done+' / '+this.total+localized($r('app.string.ui_items'));
    } finally { this.running=false; this.current=''; }
  }
}
