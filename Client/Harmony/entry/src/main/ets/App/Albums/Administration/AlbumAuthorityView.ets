import { localized } from '../../L10n';
import { AlbumLibrary } from '../AlbumLibrary';

@Component
export struct AlbumAuthorityView {
  @ObjectLink vm: AlbumLibrary;
  @State phone: string = '';
  @State code: string = '';

  private validPhone(): boolean {
    return /^\+[1-9][0-9]{6,14}$/.test(this.phone.trim());
  }

  private canSubmit(): boolean {
    return this.vm.instance?.auth === 'feedmebro-v1'
      ? this.validPhone() && /^\d{6}$/.test(this.code.trim())
      : /^fac_[a-f0-9]{64}$/.test(this.code.trim());
  }

  build() {
    Column({ space: 16 }) {
      Text(this.vm.album?.title ?? '').fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      if (this.vm.targetName) {
        Text(localized($r('app.string.ui_member_2')) + this.vm.targetName).fontColor($r('app.color.muted'))
      }
      if (this.vm.instance?.auth === 'feedmebro-v1') {
        TextInput({ placeholder: localized($r('app.string.ui_phone_number_with_country_code_3')), text: this.phone }).type(InputType.PhoneNumber)
          .enabled(!this.vm.busy).onChange((value: string) => { this.phone = value; })
        Button(localized($r('app.string.ui_send_verification_code'))).buttonStyle(ButtonStyleMode.TEXTUAL).fontColor($r('app.color.accent'))
          .enabled(!this.vm.busy && this.validPhone()).onClick(() => { this.vm.sms(this.phone.trim()); })
      }
      TextInput({ placeholder: this.vm.instance?.auth === 'feedmebro-v1' ? localized($r('app.string.ui_six_digit_code')) : localized($r('app.string.ui_personal_sign_in_code')), text: this.code })
        .id('authorityCode').type(InputType.Password).showPasswordIcon(true).backgroundColor($r('app.color.panel'))
        .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted')).enabled(!this.vm.busy)
        .onChange((value: string) => { this.code = value; })
      Button(localized($r('app.string.ui_verify_and_confirm'))).width('100%').constraintSize({ minHeight: 48 })
        .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
        .enabled(!this.vm.busy && this.canSubmit()).onClick(() => { this.vm.authorize(this.phone, this.code); })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12 })
  }
}
