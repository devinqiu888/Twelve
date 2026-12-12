import { localized } from '../L10n';
import { common } from '@kit.AbilityKit';
import { AlbumLibrary } from './AlbumLibrary';
import { Album } from '../CloudStorage/TwelveAPI';
import { cards } from '../Samples/TwelveSample';

@Component
export struct AlbumPrints {
  build() {
    Stack() {
      Image(cards[1].cover).width(150).height(128).objectFit(ImageFit.Cover).padding({ left: 6, right: 6, top: 6, bottom: 16 })
        .backgroundColor(Color.White).rotate({ angle: -13 }).translate({ x: -34, y: -8 })
      Image(cards[2].cover).width(150).height(128).objectFit(ImageFit.Cover).padding({ left: 6, right: 6, top: 6, bottom: 16 })
        .backgroundColor(Color.White).rotate({ angle: 7 }).translate({ x: 29, y: 8 })
    }.width('100%').height(205)
  }
}
@Component
export struct AlbumCoverView {
  @ObjectLink vm:AlbumLibrary;
  @Require @Prop @Watch('reload') album:Album;
  @State cover:string='';private ticket:number=0;
  aboutToAppear():void{this.reload();}
  aboutToDisappear():void{this.ticket++;}
  private async reload():Promise<void>{
    const ticket=++this.ticket;this.cover='';
    const result=await this.vm.cover(this.getUIContext().getHostContext() as common.UIAbilityContext,this.album);
    if(this.ticket===ticket){this.cover=result;}
  }
  build(){
    Button({type:ButtonType.Normal}){
      Column({space:10}){
        Stack(){
          if(this.cover){Image(this.cover).objectFit(ImageFit.Cover).height('100%').width('100%')}
          else{
            Image(this.album.shared?$r('app.media.album_landscape_dusk'):$r('app.media.album_landscape_day')).width('100%').height('100%').objectFit(ImageFit.Cover)
          }
        }.width('100%').aspectRatio(1).borderRadius(12).clip(true).backgroundColor($r('app.color.tonal')).accessibilityLevel('no')
        Column({space:4}) {
          Text(this.album.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            .maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
          Row({space:4}) {
            SymbolGlyph(this.album.shared ? $r('sys.symbol.person_2') : $r('sys.symbol.person'))
              .fontSize(13).fontColor([$r('app.color.muted')]).accessibilityLevel('no')
            Text(this.album.shared?localized($r('app.string.ui_shared_with_me')):localized($r('app.string.ui_owned_by_me'))).fontSize(13).fontColor($r('app.color.muted'))
          }
        }.alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.padding(0).width('100%').height('auto').borderRadius(0).backgroundColor(Color.Transparent).accessibilityGroup(true)
      .accessibilityText(this.album.title+localized($r('app.string.ui_comma'))+(this.album.shared?localized($r('app.string.ui_shared_with_me')):localized($r('app.string.ui_owned_by_me')))).id(this.album.title)
      .enabled(!this.vm.busy).onClick(()=>{this.vm.open(this.album);})
  }
}
