import { localized } from '../../L10n';
import { AlbumLibrary } from '../AlbumLibrary';
import { AlbumShareView } from './AlbumShareView';
import { AlbumMembersView } from './AlbumMembersView';

@Component
export struct AlbumInvitationView {
  @ObjectLink vm: AlbumLibrary;
  @State url: string='';
  build(){
    Column({space:10}){
      if(this.vm.page==='share'){
        AlbumShareView({vm:this.vm})
      }else if(this.vm.page==='members'){
        AlbumMembersView({vm:this.vm})
      }else{
        Text(localized($r('app.string.ui_join_with_a_link'))).fontSize(28)
        if(!this.vm.invitation){
          TextInput({placeholder:localized($r('app.string.ui_album_invitation_link')),text:this.url}).id('joinUrl').enabled(!this.vm.busy).onChange((v:string)=>{this.url=v;})
          Button(localized($r('app.string.ui_view_invitation'))).enabled(!!this.url.trim()&&!this.vm.busy).onClick(()=>{this.vm.scanInvite(this.url.trim());})
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@CustomDialog
struct InvitationPrompt {
  controller: CustomDialogController;
  @ObjectLink vm: AlbumLibrary;
  @State name: string = '';
  @State note: string = '';

  private canJoin(): boolean {
    return this.vm.invitation?.status === 'new' &&
      (this.vm.invitation.mode === 'approval' || this.vm.invitation.mode === 'link');
  }

  build() {
    Column({ space: 12 }) {
      Text(this.canJoin() ? (this.vm.invitation?.mode === 'approval' ? localized($r('app.string.ui_request_to_join_album')) : localized($r('app.string.ui_join_album'))) : localized($r('app.string.ui_album_invitation')))
        .fontSize(20).fontWeight(FontWeight.Bold)
      Text(this.vm.invitation?.title ?? '').fontSize(17)
      Text(this.vm.serviceLabel ?? '').fontColor($r('app.color.muted'))
      if (this.canJoin()) {
        TextInput({ placeholder: localized($r('app.string.ui_your_name')), text: this.name }).id('joinName').maxLength(40)
          .enabled(!this.vm.busy).onChange((value: string) => { this.name = value; })
        if (this.vm.invitation?.mode === 'approval') {
          TextInput({ placeholder: localized($r('app.string.ui_message_to_the_administrator_optional')), text: this.note }).maxLength(200)
            .enabled(!this.vm.busy).onChange((value: string) => { this.note = value; })
        }
      } else {
        Text(this.vm.invitation?.status === 'pending' ? localized($r('app.string.ui_waiting_for_administrator_approval')) :
          this.vm.invitation?.status === 'denied' ? localized($r('app.string.ui_request_declined')) :
          this.vm.invitation?.status === 'removed' ? localized($r('app.string.ui_removed_from_album')) : localized($r('app.string.ui_the_administrator_has_paused_invitations')))
      }
      if (this.vm.notice) { Text(this.vm.notice).fontColor($r('app.color.error')) }
      Row({ space: 12 }) {
        Button(this.canJoin() ? localized($r('app.string.ui_cancel')) : localized($r('app.string.ui_close'))).buttonStyle(ButtonStyleMode.TEXTUAL)
          .enabled(!this.vm.busy).onClick(() => { this.vm.closePanel(); })
        if (this.canJoin()) {
          Button(this.vm.invitation?.mode === 'approval' ? localized($r('app.string.ui_request_to_join')) : localized($r('app.string.ui_join')))
            .enabled(!this.vm.busy && !!this.name.trim())
            .onClick(() => { this.vm.applyInvite(this.name.trim(), this.note.trim()); })
        }
      }
    }.padding(20).width('100%').backgroundColor($r('app.color.panel'))
  }
}

@Component
export struct AlbumInvitationPrompt {
  @ObjectLink vm: AlbumLibrary;
  private prompt: CustomDialogController = new CustomDialogController({
    builder: InvitationPrompt({ vm: this.vm }),
    autoCancel: false,
    alignment: DialogAlignment.Center,
    onWillDismiss: () => { if (!this.vm.busy) { this.vm.closePanel(); } }
  });
  aboutToAppear(): void { this.prompt.open(); }
  aboutToDisappear(): void { this.prompt.close(); }
  build() { Column().width(0).height(0) }
}
