import { localized } from '../L10n';
import { AlbumLibrary } from '../Albums/AlbumLibrary';

@Component
export struct AlbumAccountLoginView {
  @ObjectLink vm: AlbumLibrary;
  @State phone: string = '';
  @State code: string = '';

  @Builder
  fieldLabel(label: string) {
    Text(label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted'))
  }
  build() {
    Column({space:12}) {
      Text(this.vm.page==='admit' ? localized($r('app.string.ui_verify_device_invitation_code')) : localized($r('app.string.ui_sign_in_to_a_self_hosted_account'))).fontSize(30).fontWeight(FontWeight.Bold)
      Text(this.vm.serviceLabel ?? '')
      if (this.vm.page==='admit') {
        Text(localized($r('app.string.ui_enter_the_code_issued_for_this_device_device_invitation_codes')))
          .fontColor($r('app.color.muted'))
        this.fieldLabel(localized($r('app.string.ui_device_invitation_code')))
        TextInput({placeholder:localized($r('app.string.ui_device_invitation_code')),text:this.code}).id('deviceInvite').type(InputType.Password)
          .enabled(!this.vm.busy).onChange((v: string)=>{this.code=v;})
        Button(localized($r('app.string.ui_allow_this_device_to_join'))).width('100%').constraintSize({minHeight:52})
          .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
          .enabled(!this.vm.busy && !!this.code.trim()).onClick(() => { this.vm.admit(this.code); })
      } else {
        if (this.vm.instance?.auth==='feedmebro-v1') {
          this.fieldLabel(localized($r('app.string.ui_phone_number_with_country_code_3')))
          TextInput({placeholder:localized($r('app.string.ui_phone_number_with_country_code_3'))}).type(InputType.PhoneNumber).onChange((v: string)=>{this.phone=v;})
          Button(localized($r('app.string.ui_send_sms_code'))).buttonStyle(ButtonStyleMode.NORMAL).enabled(!this.vm.busy).onClick(()=>{this.vm.sms(this.phone);})
        }
        if (this.vm.instance?.auth!=='device') {
          this.fieldLabel(this.vm.instance?.auth==='feedmebro-v1' ? localized($r('app.string.ui_sms_verification_code')) : localized($r('app.string.ui_paste_account_sign_in_code')))
          TextInput({placeholder:this.vm.instance?.auth==='feedmebro-v1' ? localized($r('app.string.ui_sms_verification_code')) : localized($r('app.string.ui_personal_sign_in_code'))}).id('memberCode')
            .type(InputType.Password).onChange((v: string)=>{this.code=v;})
        }
        if(this.vm.instance?.auth==='album-account-v1'){Text(localized($r('app.string.ui_when_an_administrator_creates_your_self_hosted_account_they_privately'))).fontColor($r('app.color.muted'))}
        Button(localized($r('app.string.ui_sign_in_and_connect'))).id('signIn').width('100%').constraintSize({minHeight:48}).enabled(!this.vm.busy && (this.vm.instance?.auth!=='album-account-v1' || /^fac_[a-f0-9]{64}$/.test(this.code.trim()))).onClick(()=>{this.vm.signIn(this.phone,this.code);})
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
