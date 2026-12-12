import { localized } from '../../L10n';
import { official } from '../../Servers/AlbumServer';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { AlbumLibrary } from '../AlbumLibrary';

export async function shareInvitation(context: common.UIAbilityContext, link: string): Promise<void> {
  const data = new systemShare.SharedData({ utd: 'general.hyperlink', content: link,
    title: localized($r('app.string.ui_twelve_album_invitation')) });
  await new systemShare.ShareController(data).show(context, {});
}

@Component
export struct AlbumShareView {
  @ObjectLink vm:AlbumLibrary;
  @State shareError:string='';
  @State copied:boolean=false;
  private async copy():Promise<void>{
    try{await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,this.vm.link));this.copied=true;}
    catch{this.shareError=localized($r('app.string.ui_couldnt_copy_the_link_use_the_share_menu'));}
  }
  private async share(): Promise<void> {
    try {
      await shareInvitation(this.getUIContext().getHostContext() as common.UIAbilityContext, this.vm.link);
    } catch {this.shareError=localized($r('app.string.ui_sharing_did_not_finish_try_again'));}
  }
  build(){
    Column({space:16}){
      Text(this.vm.album?.title??'').fontSize(23).fontWeight(FontWeight.Bold)
      if(this.vm.link){
        QRCode(this.vm.qr()).size({width:192,height:192}).color(Color.Black).backgroundColor(Color.White)
          .padding(12).accessibilityText(localized($r('app.string.ui_album_invitation_qr_code'))).id('inviteQR')
        Text(localized($r('app.string.ui_scan_with_your_camera_to_open_the_album_invitation'))).fontSize(14).fontColor($r('app.color.muted'))
        if(this.vm.instance?.api!==official){Text(this.vm.link).copyOption(CopyOptions.LocalDevice)}
        Button(this.copied?localized($r('app.string.ui_link_copied')):localized($r('app.string.ui_copy_invitation_link'))).onClick(()=>{this.copy();})
        Button(localized($r('app.string.ui_share_2'))).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(()=>{this.share();})
      }else if(!this.vm.busy){Button(localized($r('app.string.ui_get_invitation_again'))).onClick(()=>{this.vm.inviteLink();})}
      if(this.shareError){Text(this.shareError)}
    }.width('100%')
  }
}
