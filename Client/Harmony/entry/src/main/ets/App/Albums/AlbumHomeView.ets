import { localized } from '../L10n';
import { common } from '@kit.AbilityKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { ApplicationStatus } from './AlbumService';
import { AlbumLibrary } from './AlbumLibrary';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { AlbumCoverView, AlbumPrints } from './AlbumCoverView';
import { Album } from '../CloudStorage/TwelveAPI';
@Component
export struct AlbumHomeView {
  @ObjectLink vm: AlbumLibrary;
  @State refreshing: boolean = false;
  private async scan():Promise<void>{
    if(this.vm.busy || this.vm.page!=='albums'){return;}
    try{
      const r=await scanBarcode.startScanForResult(this.getUIContext().getHostContext() as common.UIAbilityContext,{scanTypes:[scanCore.ScanType.QR_CODE]});
      if(this.vm.page==='albums'){this.vm.form('join');await this.vm.scanInvite(r.originalValue);}
    }catch{if(this.vm.page==='albums'){this.vm.notice=localized($r('app.string.ui_no_invitation_found_you_can_still_join_with_a_link'));}}
  }
  private addOptions():MenuElement[] {
    const result:MenuElement[]=[];
    if(this.vm.canCreate===true){result.push({value:localized($r('app.string.ui_create_album')),symbolIcon:new SymbolGlyphModifier($r('sys.symbol.plus_square_on_square')),action:()=>{this.vm.form('create');}});}
    result.push({value:localized($r('app.string.ui_join_with_a_link')),symbolIcon:new SymbolGlyphModifier($r('sys.symbol.link')),action:()=>{this.vm.form('join');}});
    result.push({value:localized($r('app.string.ui_scan_to_join')),symbolIcon:new SymbolGlyphModifier($r('sys.symbol.barcode_viewfinder')),action:()=>{this.scan();}});
    return result;
  }
  @Builder
  homeToolbar() {
    Row() {
      Row() {
        Button({type:ButtonType.Normal}) {
          Text(this.vm.serviceLabel ?? localized($r('app.string.ui_album_service'))).fontSize(15).fontColor($r('app.color.accent'))
            .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
        }.padding({right:8}).height(48).backgroundColor(Color.Transparent)
          .accessibilityText(localized($r('app.string.ui_service_settings')) + ' ' + (this.vm.serviceLabel ?? ''))
          .id(localized($r('app.string.ui_service_settings'))).enabled(!this.vm.busy)
          .onClick(() => { this.vm.page = 'service-options'; })
      }.layoutWeight(1)
      Row() {
        Button({type:ButtonType.Circle}) {
          SymbolGlyph($r('sys.symbol.plus')).fontSize(22).fontColor([$r('app.color.accent')])
            .accessibilityLevel('no')
        }.width(48).height(48).backgroundColor(Color.Transparent).accessibilityGroup(true)
          .accessibilityText(localized($r('app.string.ui_add_album'))).id(localized($r('app.string.ui_add_album'))).enabled(!this.vm.busy).bindMenu(this.addOptions())
      }.justifyContent(FlexAlign.End)
    }.height(48).width('100%').constraintSize({maxWidth:760}).padding({left:20,right:20})
  }

  build() {
    Column() {
      this.homeToolbar()
      Refresh({ refreshing: $$this.refreshing }) {
      Scroll() {
        Column({space:22}) {
          Column({space:5}) {
            Text(localized($r('app.string.ui_my_albums'))).fontSize(34).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            if (this.vm.albums.length > 0) {
              Text(localized($r('app.string.ui_total'))+this.vm.albums.length+localized($r('app.string.ui_albums'))).fontSize(15).fontColor($r('app.color.muted'))
            }
          }.alignItems(HorizontalAlign.Start)
          ForEach(this.vm.applications, (r:ApplicationStatus) => {
            Row({space:8}) {
              Text(r.title).fontSize(15).fontColor($r('app.color.ink')).layoutWeight(1)
              Text(r.status==='pending'?localized($r('app.string.ui_waiting_for_administrator_approval')):r.status==='denied'?localized($r('app.string.ui_request_declined')):localized($r('app.string.ui_removed_from_album')))
                .fontSize(15).fontColor($r('app.color.muted'))
            }.width('100%')
          }, (r:ApplicationStatus) => r.id)
          if (this.vm.albums.length === 0 && !this.vm.busy && !this.vm.notice) {
            Column({space:14}) {
              AlbumPrints()
              Text(localized($r('app.string.ui_your_albums_will_appear_here'))).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
              Text(localized($r('app.string.ui_create_your_first_album_or_join_one_a_friend_has'))).fontSize(15).fontColor($r('app.color.muted'))
                .textAlign(TextAlign.Center)
              if (this.vm.canCreate === true) {
                Button(localized($r('app.string.ui_create_album'))).id('emptyCreate').height(44).onClick(() => { this.vm.form('create'); })
              }
              Button(localized($r('app.string.ui_join_with_a_link'))).buttonStyle(ButtonStyleMode.TEXTUAL).height(44)
                .onClick(() => { this.vm.form('join'); })
            }.width('100%')
          }
          GridRow({columns:{xs:2,sm:2,md:3,lg:4},gutter:{x:14,y:22}}){
            ForEach(this.vm.albums,(a:Album)=>{
              GridCol(){
                Column(){
                  AlbumCoverView({vm:this.vm,album:a})
                  if((a.pendingCount??0)>0 && (a.shared===false || a.assistant===true)){
                    Button(String(a.pendingCount)+localized($r('app.string.ui_pending_requests_2'))).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(()=>{this.vm.homeReview(a);})
                  }
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
            },(a:Album)=>a.id)
          }.width('100%')
          if (this.vm.busy) {
            LoadingProgress().height(32).width(32)
          }
          if (this.vm.notice) {
            Text(this.vm.notice).id('homeNotice')
            Button(localized($r('app.string.ui_reload_album_2'))).buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.vm.busy)
              .onClick(() => { this.vm.refresh(); })
          }
        }.width('100%').constraintSize({maxWidth:760})
          .padding({left:20,right:20,bottom:28}).alignItems(HorizontalAlign.Start)
      }.align(Alignment.Top).width('100%').height('100%')
      }.layoutWeight(1).onRefreshing(async () => {
        try { await this.vm.refresh(); } finally { this.refreshing = false; }
      })
    }.width('100%').height('100%')
  }
}
