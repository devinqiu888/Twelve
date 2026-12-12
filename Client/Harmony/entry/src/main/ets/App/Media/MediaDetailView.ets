import { localized } from '../L10n';
import { deviceInfo } from '@kit.BasicServicesKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { fileUri } from '@kit.CoreFileKit';
import { MovingPhotoView, MovingPhotoViewController, photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { AlbumDestructiveAction, AlbumLibrary } from '../Albums/AlbumLibrary';

import { Item, maySave, supported } from '../CloudStorage/TwelveAPI';
import { discardStaged, publish, publishMoving, Staged } from '../CloudStorage/AlbumFileTransfer';
import { common } from '@kit.AbilityKit';
import { Postcard, cards } from '../Samples/TwelveSample';
import { saveOriginal } from './MediaFiles';

export async function showOriginalShare(ctx: common.UIAbilityContext, staged: Staged): Promise<void> {
  const item = staged.item;
  const data = new systemShare.SharedData({
    utd: item.kind === 'video' ? 'general.video' : 'general.image',
    uri: fileUri.getUriFromPath(staged.path),
    title: item.components.original.filename
  });
  if (staged.pairedPath) {
    data.addRecord({utd: 'general.video', uri: fileUri.getUriFromPath(staged.pairedPath),
      title: item.components.paired?.filename});
  }
  await new systemShare.ShareController(data).show(ctx, {
    selectionMode: staged.pairedPath ? systemShare.SelectionMode.BATCH : systemShare.SelectionMode.SINGLE
  });
}

@Component
export struct MediaDetailView {
  @Require @Prop card: Postcard;
  @Prop @Watch('activeChanged') active: boolean = false;
  private video: VideoController = new VideoController();
  @State status: string = '';
  @State saving: boolean = false;
  private activeChanged(): void { if (!this.active && this.card.video) { this.video.pause(); } }
  aboutToDisappear(): void { if (this.card.video) { this.video.pause(); } }
  build() {
    Stack() {
      if (this.card.video && this.active) {
        Video({src:$rawfile("twelve-harbor-film.mp4"), previewUri:this.card.cover, controller:this.video})
          .controls(true).autoPlay(false).objectFit(ImageFit.Contain).width('100%').height('100%')
      } else {
        Image(this.card.cover).objectFit(ImageFit.Contain).width('100%').height('100%').accessibilityText(this.card.title)
      }
      if (this.active) {
        Column({space: 8}) {
          SaveButton().enabled(!this.saving).onClick(async (_event: ClickEvent, result: SaveButtonOnClickResult) => {
            if (result !== SaveButtonOnClickResult.SUCCESS || this.saving) { return; }
            this.saving = true;
            try {
              await saveOriginal(this.getUIContext().getHostContext() as common.UIAbilityContext, this.card);
              this.status = localized($r('app.string.ui_saved_to_system_gallery'));
            } catch { this.status = localized($r('app.string.ui_couldnt_save_check_available_storage_and_try_again')); }
            finally { this.saving = false; }
          })
          if (this.status) { Text(this.status).fontColor(Color.White) }
        }.padding(12).position({bottom:0,left:0,right:0})
      }
    }.width('100%').height('100%')
  }
}

export function albumActionTitle(action: AlbumDestructiveAction): string {
  switch (action) {
    case AlbumDestructiveAction.DeletePhoto: return localized($r('app.string.ui_delete_photo_from_album'));
    case AlbumDestructiveAction.Dissolve: return localized($r('app.string.ui_delete_album'));
    case AlbumDestructiveAction.Leave: return localized($r('app.string.ui_leave_album'));
  }
}

export function confirmPhotoDeletion(ui: UIContext, vm: AlbumLibrary, ids: string[], fromSelection: boolean): void {
  const album = vm.album;
  const photos = vm.deletablePhotos(ids);
  if (!album || vm.busy || vm.running || !photos.length) { return; }
  const count = photos.length;
  const target = fromSelection ? localized($r('app.string.ui_these')) + count + localized($r('app.string.ui_photos')) : localized($r('app.string.ui_open_quote')) + photos[0].components.original.filename + localized($r('app.string.ui_close_quote'));
  const targets = photos.map((photo: Item) => photo.id);
  ui.showAlertDialog({
    title: fromSelection ? localized($r('app.string.ui_delete_selected_photos')) : albumActionTitle(AlbumDestructiveAction.DeletePhoto),
    message: localized($r('app.string.ui_all_members_of')) + album.title + localized($r('app.string.ui_will_lose_access_to')) + target + localized($r('app.string.ui_period')),
    primaryButton: { value: localized($r('app.string.ui_cancel')), action: () => {} },
    secondaryButton: { value: fromSelection ? localized($r('app.string.ui_delete_2')) + count + localized($r('app.string.ui_photos')) : localized($r('app.string.ui_delete_photo')),
      fontColor: $r('app.color.error'), action: () => { vm.deletePhotos(album.id, targets, fromSelection); } }
  });
}

@Component
export struct PhotoDeletionFeedback {
  @ObjectLink vm: AlbumLibrary;
  build() {
    if (this.vm.photoDeletionError) {
      Column({space:6}) {
        Text(localized($r('app.string.ui_couldnt_delete_photos'))).fontWeight(FontWeight.Medium).width('100%')
        Text(this.vm.photoDeletionError).fontColor($r('app.color.error')).width('100%')
        Row({space:8}) {
          Button(localized($r('app.string.ui_close'))).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => { this.vm.clearPhotoDeletionError(); })
          Blank()
          if (this.vm.photoDeletionRetry.length) {
            Button(localized($r('app.string.ui_retry_remaining')) + this.vm.photoDeletionRetry.length + localized($r('app.string.ui_photos'))).enabled(!this.vm.busy)
              .onClick(() => {
                const album = this.vm.album;
                if (album) { this.vm.deletePhotos(album.id, this.vm.photoDeletionRetry, false); }
              })
          }
        }.width('100%')
      }.width('100%').padding(12).backgroundColor($r('app.color.panel'))
    }
  }
}

@CustomDialog
export struct AlbumActionConfirmation {
  controller: CustomDialogController;
  action: AlbumDestructiveAction = AlbumDestructiveAction.DeletePhoto;
  albumName: string = '';
  cancel: () => void = () => {};
  submit: () => Promise<string> = async () => '';
  @State submitting: boolean = false;
  @State failure: string = '';

  private async perform(): Promise<void> {
    if (this.submitting) { return; }
    this.submitting = true;
    try { this.failure = await this.submit(); }
    finally { this.submitting = false; }
  }

  private consequence(): string {
    switch (this.action) {
      case AlbumDestructiveAction.DeletePhoto:
        return localized($r('app.string.ui_all_members_of')) + this.albumName + localized($r('app.string.ui_will_lose_access_to_this_photo'));
      case AlbumDestructiveAction.Dissolve:
        return localized($r('app.string.ui_delete_3')) + this.albumName + localized($r('app.string.ui_permanently_everyone_including_you_will_lose_access'));
      case AlbumDestructiveAction.Leave:
        return localized($r('app.string.ui_leave')) + this.albumName + localized($r('app.string.ui_other_members_will_keep_access'));
    }
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text(albumActionTitle(this.action)).fontSize(22).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        Button(localized($r('app.string.ui_cancel'))).id('cancelAlbumAction').buttonStyle(ButtonStyleMode.TEXTUAL).height(48).enabled(!this.submitting).onClick(() => { this.cancel(); })
      }.width('100%')
      Column({ space: 14 }) {
        Text(this.consequence()).fontSize(16).fontColor($r('app.color.ink')).width('100%')
        Button(this.failure ? localized($r('app.string.ui_retry')) : albumActionTitle(this.action)).id('submitAlbumAction').enabled(!this.submitting)
          .onClick(() => { this.perform(); })
          .fontColor($r('app.color.error')).width('100%').constraintSize({ minHeight: 48 })
        if (this.submitting) { LoadingProgress().width(24).height(24) }
        if (this.failure) { Text(this.failure).fontColor($r('app.color.error')).width('100%') }
      }.padding(16).width('100%').borderRadius(16).backgroundColor($r('app.color.panel'))
    }.width('100%').padding(16).borderRadius(20).backgroundColor($r('app.color.paper'))
  }
}

@Component
export struct MemberMediaDetail {
  @ObjectLink vm:AlbumLibrary;
  @Require @Prop item:Item;
  @Prop cover:string='';
  @State private original:string='';
  @State private motion:photoAccessHelper.MovingPhoto|null=null;
  @State private busy:boolean=false;
  @State private confirmSave:boolean=false;
  private openAlbumAction(): void {
    this.pause();
    confirmPhotoDeletion(this.getUIContext(), this.vm, [this.item.id], false);
  }
  @State private errorText:string='';
  @State private bytes:number=0;
  @State private zoom:number=1;
  @State private dx:number=0;
  @State private dy:number=0;
  private boxW:number=0;
  private boxH:number=0;
  private aspect:number=0;
  private startZoom:number=1;
  private startX:number=0;
  private startY:number=0;
  isPresented:()=>boolean=()=>false;
  lockPaging:(locked:boolean)=>void=()=>{};
  private visible():boolean{return this.isPresented();}
  @State private playbackCount:number=0;
  private staged:Staged|null=null;
  private shared:boolean=false;
  private video:VideoController=new VideoController();
  private moving:MovingPhotoViewController=new MovingPhotoViewController();
  private ctx():common.UIAbilityContext{return this.getUIContext().getHostContext() as common.UIAbilityContext;}
  private canRead():boolean{return !!this.vm.album && maySave(this.vm.album) && supported(this.item);}
  private saved():void{
    this.vm.detailSaved(this.item);
    if(this.visible()){
      try { this.getUIContext().getPromptAction().showToast({message:localized($r('app.string.ui_saved_to_system_gallery')),duration:2500}); }
      catch { /* The gallery write already completed. */ }
    }
  }
  private kind():string{return this.item.kind==='video'?localized($r('app.string.ui_video')):this.item.kind==='livePhoto'?localized($r('app.string.ui_live_photo')):localized($r('app.string.ui_photo'));}
  private holdingLive: boolean = false;
  private beginLivePress(): void {
    if (this.item.kind !== 'livePhoto' || !this.visible() || !this.canRead()) { return; }
    this.holdingLive = true;
    if (this.motion) { this.moving.startPlayback(); }
    else { this.act('open'); }
  }
  private endLivePress(): void {
    this.holdingLive = false;
    if (this.motion) { this.moving.stopPlayback(); }
  }
  aboutToDisappear():void{
    this.holdingLive=false;this.pause();
    const p=this.staged;this.staged=null;
    if(p){if(this.shared){setTimeout(()=>discardStaged(p),300000);}else{discardStaged(p);}}
  }
  private pause():void{if(this.motion){this.moving.stopPlayback();}if(this.original && this.item.kind==='video'){this.video.pause();}}
  private async act(action:string):Promise<void>{
    if(this.busy || !this.canRead()){return;}this.busy=true;this.errorText='';this.bytes=0;
    try{
      let p=this.staged;
      if(!p){
        p=await this.vm.detailOriginal(this.ctx(),this.item,(n:number)=>{if(this.visible()){this.bytes=n;}});
        if(!this.visible()){discardStaged(p);return;}this.staged=p;
      }
      if(!this.canRead()){return;}
      const uri=fileUri.getUriFromPath(p.path);
      if(action==="share" || action==="save"){await this.vm.authorizeOriginal(this.item);}
      if(!this.visible()){return;}
      if(action==='share'){
        this.pause();
        this.shared=true;await showOriginalShare(this.ctx(),p);
      }else if(action==='save'){
        this.pause();
        if(p.pairedPath){this.confirmSave=true;this.lockPaging(true);}else{
          await publish(this.ctx(),[p],(_id:string,msg:string)=>{if(msg){throw new Error(msg);}this.saved();});
        }
      }else{
        this.original=uri;
        if(p.pairedPath){const live=await photoAccessHelper.MediaAssetManager.loadMovingPhoto(this.ctx(),uri,fileUri.getUriFromPath(p.pairedPath));if(this.visible()){this.motion=live;}}
      }
    }catch(e){if(this.visible()){this.errorText=(e as Error).message || localized($r('app.string.ui_couldnt_read_original_try_again'));}}finally{if(this.visible()){this.busy=false;}}
  }
  private async acceptSave():Promise<void>{
    const p=this.staged;if(!p || !this.canRead() || this.busy){return;}
    this.confirmSave=false;this.busy=true;
    try{await this.vm.authorizeOriginal(this.item);if(!this.visible()){return;}await publishMoving(this.ctx(),p);this.saved();}catch{this.errorText=localized($r('app.string.ui_the_system_gallery_could_not_save_this_live_photo'));}finally{this.busy=false;}
  }
  private info():void{
    this.pause();const p=this.item.components.original,q=this.item.components.paired;
    this.getUIContext().showAlertDialog({title:localized($r('app.string.ui_item_information')),message:p.filename+'\n'+this.kind()+' · '+this.fileSize(p.size)+(q?localized($r('app.string.ui_paired_video_2'))+q.filename+' · '+this.fileSize(q.size):'')+'\n'+new Date(this.item.added).toLocaleString(),confirm:{value:localized($r('app.string.ui_done_2')),action:()=>{}}});
  }
  private fileSize(n:number):string{return n<1024?n+' B':n<1048576?(n/1024).toFixed(1)+' KB':(n/1048576).toFixed(1)+' MB';}
  private clampPan(x:number,y:number):void{
    const w=this.aspect?Math.min(this.boxW,this.boxH*this.aspect):this.boxW,h=this.aspect?w/this.aspect:this.boxH;
    const bx=Math.max(0,(w*this.zoom-this.boxW)/2),by=Math.max(0,(h*this.zoom-this.boxH)/2);
    this.dx=Math.max(-bx,Math.min(x,bx));this.dy=Math.max(-by,Math.min(y,by));
  }
  private options():MenuElement[]{
    const options: MenuElement[] = this.canRead() ? [
      {value:localized($r('app.string.ui_share_original')),symbolIcon:new SymbolGlyphModifier($r('sys.symbol.share')),action:()=>{this.act('share');}},
      {value:this.vm.saved.includes(this.item.id)?localized($r('app.string.ui_saved_to_photos')):localized($r('app.string.ui_save_to_photos')),enabled:!this.vm.saved.includes(this.item.id),symbolIcon:new SymbolGlyphModifier(this.vm.saved.includes(this.item.id)?$r('sys.symbol.checkmark'):$r('sys.symbol.square_and_arrow_down')),action:()=>{this.act('save');}},
      {value:localized($r('app.string.ui_info')),symbolIcon:new SymbolGlyphModifier($r('sys.symbol.info_circle')),action:()=>{this.info();}}
    ] : [];
    if(this.vm.photoAction(this.item) !== null){
      options.push({value:albumActionTitle(AlbumDestructiveAction.DeletePhoto),
        symbolIcon:new SymbolGlyphModifier($r('sys.symbol.trash')),action:()=>{this.openAlbumAction();}});
    }
    return options;
  }
  @Builder
  actions() {
    if (this.busy) {
      Progress({value:this.bytes,total:this.item.components.original.size+(this.item.components.paired?.size??0),type:ProgressType.Ring})
        .width(40).height(40).accessibilityText(localized($r('app.string.ui_loading_original')))
    } else if (this.canRead() || this.vm.photoAction(this.item) !== null) {
      Button({type:ButtonType.Circle}){
        SymbolGlyph($r('sys.symbol.more')).fontSize(23).fontColor([Color.White]).accessibilityLevel('no')
      }.width(48).height(48).backgroundColor('#66000000').accessibilityGroup(true)
        .accessibilityText(localized($r('app.string.ui_more_actions'))).accessibilityDescription(localized($r('app.string.ui_more_actions'))).id('mediaMoreActions')
        .bindMenu(this.options(),{onAppear:()=>{this.pause();}})
    }
  }
  build(){
    Stack(){
      Stack(){
        if(this.item.kind==='video' && this.original){
          Video({src:this.original,controller:this.video}).autoPlay(true).controls(true).objectFit(ImageFit.Contain).width('100%').height('100%').onError(()=>{this.original='';this.errorText=localized($r('app.string.ui_the_system_cannot_play_this_video'));})
        }else{
          Stack(){
            if(this.motion){
              if(deviceInfo.sdkApiVersion>=20){
              MovingPhotoView({movingPhoto:this.motion,controller:this.moving}).objectFit(ImageFit.Contain).width('100%').height('100%')
                .onStart(()=>{this.playbackCount++;}).onPrepared(()=>{if(this.holdingLive && this.visible()){this.moving.startPlayback();}})
                .onError(()=>{this.motion=null;this.errorText=localized($r('app.string.ui_the_system_cannot_play_this_live_photo'));}).id('liveViewport').accessibilityText(localized($r('app.string.ui_live_photo_touch_and_hold_to_play'))).accessibilityDescription(localized($r('app.string.ui_playback_count'))+this.playbackCount)
              }else{
                MovingPhotoView({movingPhoto:this.motion,controller:this.moving}).objectFit(ImageFit.Contain).width('100%').height('100%')
                  .onStart(()=>{this.playbackCount++;}).onError(()=>{this.motion=null;this.errorText=localized($r('app.string.ui_the_system_cannot_play_this_live_photo'));}).accessibilityText(localized($r('app.string.ui_live_photo_touch_and_hold_to_play')))
              }
            }else if(this.original || this.cover){
              Image(this.original || this.cover).autoResize(true).objectFit(ImageFit.Contain).width('100%').height('100%')
                .onComplete((e)=>{if(e && e.height>0){this.aspect=e.width/e.height;this.clampPan(this.dx,this.dy);}})
                .accessibilityText(this.item.components.original.filename)
            }
          }.width('100%').height('100%').scale({x:this.zoom,y:this.zoom}).translate({x:this.dx,y:this.dy})
        }
      }.height('100%').width('100%').clip(true).onAreaChange((_old:Area,a:Area)=>{this.boxW=Number(a.width);this.boxH=Number(a.height);this.clampPan(this.dx,this.dy);})
        .onGestureJudgeBegin((gesture: GestureInfo) => {
          if (gesture.tag === 'livePress' && this.item.kind !== 'livePhoto' ||
            gesture.tag === 'mediaPan' && this.zoom <= 1 ||
            gesture.tag === 'mediaPinch' && this.item.kind === 'video') { return GestureJudgeResult.REJECT; }
          return GestureJudgeResult.CONTINUE;
        })
        .parallelGesture(GestureGroup(GestureMode.Parallel,
          LongPressGesture({duration:320}).tag('livePress')
            .onAction(()=>{this.beginLivePress();}).onActionEnd(()=>{this.endLivePress();})
            .onActionCancel(()=>{this.endLivePress();}),
          PinchGesture().tag('mediaPinch')
            .onActionStart(()=>{this.startZoom=this.zoom;this.lockPaging(true);})
            .onActionEnd(()=>{this.lockPaging(this.zoom>1 || this.confirmSave);})
            .onActionCancel(()=>{this.lockPaging(this.zoom>1 || this.confirmSave);})
            .onActionUpdate((e:GestureEvent)=>{
              if(this.item.kind!=='video'){
                this.zoom=Math.min(4,Math.max(1,this.startZoom*e.scale));
                this.clampPan(this.dx,this.dy);
                if(this.zoom>1 && !this.original && this.canRead()){this.act('open');}
              }
            }),
          PanGesture().tag('mediaPan')
            .onActionStart(()=>{this.startX=this.dx;this.startY=this.dy;})
            .onActionUpdate((e:GestureEvent)=>{
              if(this.zoom>1){this.clampPan(this.startX+e.offsetX,this.startY+e.offsetY);}
            })
        ))
      Row(){ this.actions() }.position({left:12,top:8})
      Column(){
        if(this.confirmSave){
          Row({space:12}){
            SaveButton().id('liveSystemSave').onClick((_e:ClickEvent,r:SaveButtonOnClickResult)=>{
              if(r===SaveButtonOnClickResult.SUCCESS){this.acceptSave();}else{this.confirmSave=false;}
              this.lockPaging(this.zoom>1);
            })
            Button(localized($r('app.string.ui_cancel'))).onClick(()=>{this.confirmSave=false;this.lockPaging(this.zoom>1);})
          }.padding(8)
        }else if(!this.busy && this.canRead() && (!this.original || (this.item.kind==='livePhoto' && !this.motion))){
          Button(this.item.kind==='video'?localized($r('app.string.ui_play_original_video')):this.item.kind==='livePhoto'?localized($r('app.string.ui_play_live_photo')):localized($r('app.string.ui_view_original_photo')))
            .margin(8).onClick(()=>{this.act('open');})
        }else if(!this.canRead()){
          Text(localized($r('app.string.ui_preview_only_2'))).fontColor(Color.White).backgroundColor('#66000000').padding(8)
        }
        PhotoDeletionFeedback({vm:this.vm})
        if(this.errorText){Text(this.errorText).fontColor(Color.White).backgroundColor('#99000000').padding(8)}
      }.width('100%').position({bottom:0,left:0})
    }.width('100%').height('100%')
  }
}

class MediaPages implements IDataSource {
  private items: Item[];
  constructor(items: Item[]) { this.items = items; }
  totalCount(): number { return this.items.length; }
  getData(index: number): Item { return this.items[index]; }
  registerDataChangeListener(_listener: DataChangeListener): void {}
  unregisterDataChangeListener(_listener: DataChangeListener): void {}
}

@Component
struct MemberMediaPage {
  @ObjectLink vm: AlbumLibrary;
  @Require @Prop item: Item;
  @Prop active: boolean = false;
  initialCover: string = '';
  isPresented: () => boolean = () => false;
  lockPaging: (locked: boolean) => void = () => {};
  @State private cover: string = '';
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.cover = this.initialCover;
    if (!this.cover) {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.vm.thumbnail(ctx, this.item).then((uri: string) => {
        if (this.mounted) { this.cover = uri; }
      }).catch(() => {});
    }
  }
  aboutToDisappear(): void { this.mounted = false; }
  build() {
    Stack() {
      if (this.active) {
        MemberMediaDetail({vm:this.vm, item:this.item, cover:this.cover,
          isPresented:this.isPresented, lockPaging:this.lockPaging})
      } else if (this.cover) {
        Image(this.cover).objectFit(ImageFit.Contain).width('100%').height('100%').accessibilityLevel('no')
      }
    }.width('100%').height('100%')
  }
}

@Component
export struct MemberMediaPager {
  @ObjectLink vm: AlbumLibrary;
  @Require @Prop initial: Item;
  initialCover: string = '';
  isOpen: () => boolean = () => true;
  @State private index: number = 0;
  @State private pagingLocked: boolean = false;
  private initialIndex: number = 0;
  private pages: MediaPages = new MediaPages([]);

  aboutToAppear(): void {
    this.pages = new MediaPages(this.vm.items.slice());
    this.initialIndex = Math.max(0, this.vm.items.findIndex((item: Item) => item.id === this.initial.id));
    this.index = this.initialIndex;
  }
  private presenting(index: number): boolean { return this.isOpen() && this.index === index; }

  build() {
    Swiper() {
      LazyForEach(this.pages, (item: Item, index: number) => {
        MemberMediaPage({vm:this.vm, item:item, active:this.index===index,
          initialCover:item.id===this.initial.id ? this.initialCover : '',
          isPresented:()=>this.presenting(index),
          lockPaging:(locked:boolean)=>{if(this.presenting(index)){this.pagingLocked=locked;}}})
      }, (item: Item) => item.id)
    }.index(this.initialIndex).loop(false).indicator(false).effectMode(EdgeEffect.None).cachedCount(1)
      .disableSwipe(this.pagingLocked).onChange((index: number) => {
        this.index = index;
        this.pagingLocked = false;
      }).width('100%').height('100%')
  }
}
