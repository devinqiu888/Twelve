import { localized } from '../L10n';
import { shareInvitation } from './Membership/AlbumShareView';
import { official } from '../Servers/AlbumServer';
import { TransferProgressRing } from '../Media/TransferProgressRing';
import { common } from '@kit.AbilityKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { AlbumLibrary } from './AlbumLibrary';
import { MemberSelectionGrid } from './BatchSave/AlbumRemoteSelectionGrid';
import { confirmPhotoDeletion, PhotoDeletionFeedback } from '../Media/MediaDetailView';
import { Item, maySave } from '../CloudStorage/TwelveAPI';
import { AlbumBatchSaveBar } from './BatchSave/AlbumBatchSaveBar';

@Component
export struct AlbumAction {
  @Require @Prop glyph:Resource;
  @Require @Prop label:string;
  @Prop active:boolean=true;
  action:()=>void=()=>{};
  build(){
    Button({type:ButtonType.Circle}){
      SymbolGlyph(this.glyph).fontSize(23).fontColor([$r('app.color.accent')]).accessibilityLevel('no')
    }.width(48).height(48).backgroundColor(Color.Transparent).accessibilityGroup(true).accessibilityText(this.label).accessibilityDescription(this.label).id(this.label)
      .enabled(this.active).onClick(this.action)
  }
}
@Component
export struct AlbumView {
  private canUpload():boolean {const a=this.vm.album;return !!a && (!a.access || a.access==='contribute');}
  @ObjectLink vm: AlbumLibrary;
  openMedia:(item:Item,cover:string)=>void=()=>{};
  closeMedia:()=>void=()=>{};
  @State refreshing: boolean = false;
  private options(): MenuElement[] {
    const menu:MenuElement[]=[];
    menu.push({ value: localized($r('app.string.ui_share_album')), symbolIcon: new SymbolGlyphModifier($r('sys.symbol.share')),
      action: () => { this.vm.inviteLink((link: string) =>
        shareInvitation(this.getUIContext().getHostContext() as common.UIAbilityContext, link)); } });
    menu.push({ value: localized($r('app.string.ui_album_invitation_qr_code')),
      symbolIcon: new SymbolGlyphModifier($r('sys.symbol.barcode_viewfinder')), action: () => { this.vm.inviteLink(); } });
    if(this.vm.album?.handoffID && this.vm.instance?.auth!=='device'){
      menu.push({value:localized($r('app.string.ui_accept_ownership')),action:()=>{this.vm.authorityForm('accept',this.vm.album!.handoffID!,'');}});
    }
    if(this.vm.albumAction() !== null || this.vm.canManage() || this.vm.instance?.api === official){
      menu.push({value:localized($r('app.string.ui_album_settings_2')),symbolIcon:new SymbolGlyphModifier($r('sys.symbol.gearshape')),action:()=>{this.vm.review();}});
    }
    return menu;
  }
  build() {
    Column() {
      Row() {
        if(this.vm.selecting && !this.vm.running && !this.vm.uploading){AlbumAction({glyph:$r('sys.symbol.checkmark_square_on_square'),label:this.vm.allSelected()?localized($r('app.string.ui_deselect_all')):localized($r('app.string.ui_select_all')),action:()=>{this.vm.all();}})}else if(this.vm.uploading||this.vm.running){Blank().width(48)}else{AlbumAction({glyph:this.vm.selecting?$r('sys.symbol.xmark'):$r('sys.symbol.chevron_left'),label:this.vm.selecting?localized($r('app.string.ui_finish_selection')):localized($r('app.string.ui_back_to_member_albums')),active:!this.vm.busy&&!this.vm.running,action:()=>{if(this.vm.selecting){this.vm.changeSelection();}else{this.vm.back();}}})}
        if(this.vm.uploading||this.vm.running){Row(){TransferProgressRing({vm:this.vm})}.layoutWeight(1).justifyContent(FlexAlign.Center)}else{
        Text(this.vm.selecting?localized($r('app.string.ui_selected'))+this.vm.selected.length+localized($r('app.string.ui_items')):(this.vm.album?.title ?? '')).id('albumHeading').layoutWeight(1)
          .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).fontSize(20).fontWeight(FontWeight.Medium)}
        if(this.vm.uploading||this.vm.running){
          AlbumAction({glyph:$r('sys.symbol.xmark'),label:this.vm.uploading?localized($r('app.string.ui_stop_remaining_uploads')):localized($r('app.string.ui_stop_remaining_downloads')),active:this.vm.uploading?!this.vm.uploadStopping:!this.vm.stopped,
            action:()=>{if(this.vm.uploading){this.vm.uploadStopping=true;}else{this.vm.stopped=true;this.vm.cancelMoving();}}})
        }else if(this.vm.selecting){
          AlbumAction({glyph:$r('sys.symbol.xmark'),label:localized($r('app.string.ui_finish_selection')),action:()=>{this.vm.changeSelection();}})
          if (this.vm.album && maySave(this.vm.album)) {
            AlbumAction({glyph:$r('sys.symbol.square_and_arrow_down'),label:localized($r('app.string.ui_save_selected'))+this.vm.selected.length+localized($r('app.string.ui_close_paren')),
              active:!this.vm.busy && this.vm.items.some((item: Item) => this.vm.selected.includes(item.id) && this.vm.canSaveItem(item)),
              action:()=>{this.vm.download(this.getUIContext().getHostContext() as common.UIAbilityContext,this.vm.selected);}})
          }
          if (this.vm.items.some((item: Item) => this.vm.photoAction(item) !== null)) {
            AlbumAction({glyph:$r('sys.symbol.trash'),label:localized($r('app.string.ui_delete_selected_photos')),
              active:!this.vm.busy && this.vm.deletablePhotos(this.vm.selected).length > 0,
              action:()=>{confirmPhotoDeletion(this.getUIContext(),this.vm,this.vm.selected,true);}})
          }
        }else{
          if(this.vm.album && (maySave(this.vm.album) || this.vm.items.some((item: Item) => this.vm.photoAction(item) !== null))){
            AlbumAction({glyph:$r('sys.symbol.checkmark_circle'),label:localized($r('app.string.ui_select_photos_and_videos')),
              active:!this.vm.busy&&this.vm.items.length>0,action:()=>{this.vm.changeSelection();}})
          }
          if(this.canUpload()){
            AlbumAction({glyph:$r('sys.symbol.plus'),label:localized($r('app.string.ui_add_originals')),active:!this.vm.busy&&!this.vm.running&&!this.vm.queue.length,action:()=>{this.vm.upload(this.getUIContext().getHostContext() as common.UIAbilityContext,true);}})
          }
          Button({type:ButtonType.Circle}){
            SymbolGlyph($r('sys.symbol.more')).fontSize(23).fontColor([$r('app.color.accent')]).accessibilityLevel('no')
          }.width(48).height(48).backgroundColor(Color.Transparent).accessibilityGroup(true).accessibilityText(localized($r('app.string.ui_more_actions'))).accessibilityDescription(localized($r('app.string.ui_more_actions')))
            .id(localized($r('app.string.ui_more_actions'))).enabled(!this.vm.busy&&!this.vm.running).bindMenu(this.options())
        }
      }.height(56).width('100%').padding({left:4,right:4})
      if(this.canUpload() && !this.vm.uploading && !this.vm.busy && this.vm.queue.length){Row({space:8}){
        Button(localized($r('app.string.ui_retry_remaining_uploads'))).enabled(!this.vm.busy).onClick(()=>{this.vm.upload(this.getUIContext().getHostContext() as common.UIAbilityContext,false);})
        Button(localized($r('app.string.ui_cancel_remaining_uploads'))).enabled(!this.vm.busy).onClick(()=>{this.vm.discardUploads();})
      }}
      if(this.vm.pendingMoving){
        Row({space:10}){
          Text(localized($r('app.string.ui_save_live_photo_to_gallery')))
          SaveButton().onClick((_e:ClickEvent,r:SaveButtonOnClickResult)=>{
            if(r===SaveButtonOnClickResult.SUCCESS){this.vm.saveMoving(this.getUIContext().getHostContext() as common.UIAbilityContext);}else{this.vm.cancelMoving();}
          })
          Button(localized($r('app.string.ui_cancel'))).onClick(()=>{this.vm.cancelMoving();})
        }.padding(8)
      }
      // Photo picker QA insertion point.
      if(this.vm.uploadStatus){Text(this.vm.uploadStatus).id("uploadStatus")}
      if(this.vm.album && maySave(this.vm.album) && !this.vm.running && this.vm.errors.size>0){AlbumBatchSaveBar({vm:this.vm})}
      if(!this.vm.items.length && this.vm.busy && !this.vm.uploading){
        LoadingProgress().width(32).height(32).margin(16)
      }
      if(!this.vm.items.length && !this.vm.busy){
        Refresh({ refreshing: $$this.refreshing }) {
        Scroll() {
        Column({space:10}){
          if(this.vm.notice){
            Button(localized($r('app.string.ui_reload_photos'))).onClick(() => { this.vm.refreshMedia(); })
          } else {
          SymbolGlyph($r('sys.symbol.picture_on_square')).fontSize(54).fontColor([$r('app.color.muted')]).accessibilityLevel('no')
          Text(localized($r('app.string.ui_no_photos_yet'))).fontSize(22).fontWeight(FontWeight.Bold)
          Text(this.canUpload()?localized($r('app.string.ui_tap_the_plus_button_in_the_top_right_to_add')):localized($r('app.string.ui_photos_and_videos_will_appear_here_when_friends_upload_them'))).textAlign(TextAlign.Center).fontColor($r('app.color.muted'))
          }
        }.padding({top:64,left:16,right:16}).width('100%')
        }.align(Alignment.Top).height('100%')
        }.layoutWeight(1).onRefreshing(async () => {
          try { await this.vm.refreshMedia(); } finally { this.refreshing = false; }
        })
      }
      if(!this.vm.running && !this.vm.uploading && this.vm.errors.size>0){Text(Array.from(this.vm.errors.values())[0]).fontColor($r('app.color.error'))}
      PhotoDeletionFeedback({vm:this.vm})
      if(this.vm.notice){Text(this.vm.notice).id('memberNotice')}
      if(this.vm.items.length){MemberSelectionGrid({vm:this.vm,openMedia:this.openMedia,closeMedia:this.closeMedia}).margin({top:8}).layoutWeight(1)}
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.paper'))
  }
}
