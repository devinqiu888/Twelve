import { localized } from '../L10n';
import { AlbumLibrary } from '../Albums/AlbumLibrary';

@Component
export struct NASPasswordView {
  @ObjectLink vm: AlbumLibrary;
  @State password: string = '';

  build() {
    Column({ space: 12 }) {
      Text(localized($r('app.string.ui_verify_service_connection_password'))).fontSize(30).fontWeight(FontWeight.Bold)
      Text(this.vm.serviceLabel ?? '')
      TextInput({ placeholder: localized($r('app.string.ui_service_connection_password')), text: this.password }).id('connectionPass')
        .type(InputType.Password).enabled(!this.vm.busy).onChange((value: string) => { this.password = value; })
      Text(localized($r('app.string.ui_use_the_connection_password_provided_by_the_nas_operator_it'))).fontColor($r('app.color.muted'))
      Button(localized($r('app.string.ui_verify_and_connect'))).width('100%').enabled(!this.vm.busy && this.password.length > 0)
        .onClick(() => { this.vm.unlockNAS(this.password); })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
