import { localized } from '../../L10n';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileUri } from '@kit.CoreFileKit';
import { MovingPhotoView, MovingPhotoViewController, photoAccessHelper } from '@kit.MediaLibraryKit';
import { common } from '@kit.AbilityKit';
import { confirmPhotoDeletion, showOriginalShare } from '../../Media/MediaDetailView';
import { AlbumLibrary } from '../AlbumLibrary';
import { Item, maySave, supported } from '../../CloudStorage/TwelveAPI';
import { discardStaged, Staged } from '../../CloudStorage/AlbumFileTransfer';
import { cards, Postcard } from '../../Samples/TwelveSample';

@Component
export struct AlbumRemoteSelectionGrid {
  @Prop selecting: boolean = false;
  @Prop selected: number[] = [];
  open: (index: number) => void = (_index: number) => {};
  build() {
    GridRow({ columns: 2, gutter: 8 }) {
      ForEach(cards, (card: Postcard, index: number) => {
        GridCol() {
          Column({ space: 4 }) {
            Image(card.cover).objectFit(ImageFit.Cover).width('100%').aspectRatio(1)
            if(this.selecting){Text(this.selected.includes(index)?localized($r('app.string.ui_selected_2')):localized($r('app.string.ui_not_selected')))}
            Text(card.video ? localized($r('app.string.ui_video_2')) + card.title : card.title).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 12 })
          .accessibilityGroup(true).accessibilityText(card.title+(this.selecting?(this.selected.includes(index)?localized($r('app.string.ui_selected_3')):localized($r('app.string.ui_not_selected_2'))):"")).onClick(() => { this.open(index); })
        }
      }, (card: Postcard) => card.file)
    }.width('100%')
  }
}

@Component
struct MemberThumbnail {
  @ObjectLink vm:AlbumLibrary;
  @Require @Prop @Watch('load') item:Item;
  open:(i:Item,cover:string)=>void=()=>{};
  @State cover:string='';
  private ticket:number=0;
  private load():void {
    const t=++this.ticket;
    this.endLive();
    this.menuOpen=false;
    this.cover='';
    this.vm.thumbnail(this.getUIContext().getHostContext() as common.UIAbilityContext,this.item)
      .then((uri:string)=>{if(this.ticket===t){this.cover=uri;}}).catch(()=>{});
  }
  aboutToAppear():void {this.load();}
  aboutToDisappear():void {this.ticket++;this.endLive();}
  private selectable():boolean {
    return this.vm.canSelectItem(this.item);
  }
  private label():string {
    return (this.item.kind==='video'?localized($r('app.string.ui_video')):this.item.kind==='livePhoto'?localized($r('app.string.ui_live_photo')):localized($r('app.string.ui_photo')))+localized($r('app.string.ui_comma'))+this.item.components.original.filename;
  }
  @State private menuOpen: boolean = false;
  private sharing: boolean = false;

  @State private live: photoAccessHelper.MovingPhoto | null = null;
  private liveController: MovingPhotoViewController = new MovingPhotoViewController();
  private pressGeneration: number = 0;
  private liveFiles: Staged | undefined;

  private endLive(): void {
    this.pressGeneration++;
    if (this.live) { this.liveController.stopPlayback(); this.live = null; }
    if (this.liveFiles) { discardStaged(this.liveFiles); this.liveFiles = undefined; }
  }

  private async playLive(): Promise<void> {
    const generation = ++this.pressGeneration;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let files: Staged | undefined;
    try {
      files = await this.vm.detailOriginal(ctx, this.item, () => {});
      if (generation !== this.pressGeneration || !files.pairedPath || !this.canShare()) { return; }
      const live = await photoAccessHelper.MediaAssetManager.loadMovingPhoto(ctx,
        fileUri.getUriFromPath(files.path), fileUri.getUriFromPath(files.pairedPath));
      if (generation !== this.pressGeneration || !this.canShare()) { return; }
      this.liveFiles = files;
      files = undefined;
      this.live = live;
    } catch (error) {
      if (generation === this.pressGeneration) {
        this.getUIContext().getPromptAction().showToast({message:(error as Error).message || localized($r('app.string.ui_couldnt_play_live_photo'))});
      }
    } finally { if (files) { discardStaged(files); } }
  }

  private canShare(): boolean {
    return !!this.vm.album && maySave(this.vm.album) && supported(this.item);
  }
  private async share(): Promise<void> {
    if (this.sharing || !this.canShare() || this.vm.busy || this.vm.running) { return; }
    const item = this.item;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let staged: Staged | undefined;
    let handedOff = false;
    this.sharing = true;
    try {
      staged = await this.vm.detailOriginal(ctx, item, () => {});
      await this.vm.authorizeOriginal(item);
      handedOff = true;
      await showOriginalShare(ctx, staged);
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({message:(error as Error).message || localized($r('app.string.ui_couldnt_share_original'))});
    } finally {
      if (staged) {
        const files = staged;
        if (handedOff) { setTimeout(() => discardStaged(files), 300000); }
        else { discardStaged(files); }
      }
      this.sharing = false;
    }
  }

  @Builder
  mediaMenu() {
    Menu() {
      if (!this.vm.selecting && this.canShare()) {
        MenuItem({content:localized($r('app.string.ui_share_original'))}).onClick(() => { this.share(); })
      }
      if (!this.vm.selecting && this.vm.canSaveItem(this.item)) {
        MenuItem({content:localized($r('app.string.ui_save_to_photos'))}).onClick(() => {
          this.vm.download(this.getUIContext().getHostContext() as common.UIAbilityContext, [this.item.id]);
        })
      }
      if (!this.vm.selecting && this.vm.photoAction(this.item) !== null) {
        MenuItem({content:localized($r('app.string.ui_delete_photo_from_album'))}).onClick(() => {
          confirmPhotoDeletion(this.getUIContext(), this.vm, [this.item.id], false);
        })
      }
    }
  }
  build(){
    Button({type:ButtonType.Normal}){
      Stack({alignContent:Alignment.Center}){
        if(this.cover){Image(this.cover).width('100%').height('100%').objectFit(ImageFit.Cover).accessibilityLevel('no')}
        else{SymbolGlyph($r('sys.symbol.picture')).fontSize(28).fontColor([$r('app.color.muted')])}
        if(this.live && deviceInfo.sdkApiVersion>=20){
          MovingPhotoView({movingPhoto:this.live,controller:this.liveController})
            .objectFit(ImageFit.Cover).width('100%').height('100%').hitTestBehavior(HitTestMode.None)
            .onPrepared(()=>{if(this.live && this.canShare()){this.liveController.startPlayback();}})
        }
        if(this.vm.album?.keyID && !this.item.components.original.keyID){
          Text(localized($r('app.string.ui_unencrypted'))).fontSize(12).fontColor(Color.White).backgroundColor('#B3000000').padding(2).position({left:3,top:3})
        }
        if(this.item.kind==='video'||this.item.kind==='livePhoto'){
          SymbolGlyph(this.item.kind==='video'?$r('sys.symbol.video_fill'):$r('sys.symbol.livephoto')).fontSize(16).fontColor([Color.White])
            .padding(3).backgroundColor('#99000000').borderRadius(4).position({right:4,bottom:4})
        }
        if(this.vm.selecting && this.selectable()){
          SymbolGlyph(this.vm.selected.includes(this.item.id)?$r('sys.symbol.checkmark_circle_fill'):$r('sys.symbol.circle')).fontSize(22)
            .fontColor([Color.White]).backgroundColor('#99000000').borderRadius(14).position({right:4,top:4})
        }
      }.width('100%').height('100%')
    }.width('100%').aspectRatio(1).padding(0).borderRadius(8).clip(true).backgroundColor($r('app.color.surface_high'))
      .accessibilityGroup(true).accessibilityText(this.label()).accessibilityDescription(this.label()).id('tile-'+this.item.id)
      .accessibilitySelected(this.vm.selected.includes(this.item.id))
      .enabled(!this.vm.running && !this.vm.busy && (!this.vm.selecting || this.selectable()))
      .bindContextMenu(this.menuOpen, this.mediaMenu, {onDisappear:()=>{this.menuOpen=false;}})
      .parallelGesture(LongPressGesture({duration:400}).onAction(()=>{
        if(this.vm.selecting || this.vm.busy || this.vm.running){return;}
        if(this.item.kind==='livePhoto' && this.canShare() && deviceInfo.sdkApiVersion>=20){this.playLive();return;}
        if((this.canShare() || this.vm.photoAction(this.item) !== null)){this.menuOpen=true;}
      }).onActionEnd(()=>{this.endLive();}).onActionCancel(()=>{this.endLive();}))
      .onClick(()=>{if(this.vm.selecting){this.vm.toggle(this.item.id);}else{this.open(this.item,this.cover);}})
  }
}

@Component
export struct MemberSelectionGrid {
  @ObjectLink vm:AlbumLibrary;
  @State columns:number=3;
  @State refreshing:boolean=false;
  openMedia:(item:Item,cover:string)=>void=()=>{};
  closeMedia:()=>void=()=>{};
  aboutToAppear():void {this.vm.watchMediaRole(this.closeMedia);}
  aboutToDisappear():void {
    this.vm.unwatchMediaRole(this.closeMedia);
    this.closeMedia();
  }
  build(){
    Stack() {
      ForEach([this.vm.mediaGeneration], (_generation: number) => {
        Refresh({refreshing:$$this.refreshing}){
          this.mediaGrid()
        }.onRefreshing(()=>{this.vm.refreshMedia().finally(()=>{this.refreshing=false;});}).width('100%').height('100%')
      }, (generation: number) => String(generation))
    }.width('100%').height('100%')
  }
  @Builder
  mediaGrid() {
    Grid(){
      Repeat<Item>(this.vm.items).each((row:RepeatItem<Item>)=>{
        GridItem(){
          MemberThumbnail({vm:this.vm,item:row.item,open:this.openMedia})
        }.aspectRatio(1)
      }).key((i:Item)=>i.id+':'+(i.components.thumbnail?.sha256??'')).virtualScroll()
    }.columnsTemplate('1fr '.repeat(this.columns).trim()).columnsGap(2).rowsGap(2).cachedCount(2)
      .width('100%').height('100%').onAreaChange((_old:Area,area:Area)=>{
        const n=Math.max(2,Math.floor(Number(area.width)/100));if(n!==this.columns){this.columns=n;}
      })
  }
}
