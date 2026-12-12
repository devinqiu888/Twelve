import { localized } from '../../L10n';
import { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';

@Component
export struct AlbumConnectionCodeView {
  @Prop address: string = '';
  @State error: string = '';

  private async share(): Promise<void> {
    try {
      const data = new systemShare.SharedData({ utd: 'general.hyperlink', content: this.address + '/connect', title: localized($r('app.string.ui_twelve_service_connection_code')) });
      await new systemShare.ShareController(data).show(this.getUIContext().getHostContext() as common.UIAbilityContext, {});
    } catch { this.error = localized($r('app.string.ui_sharing_did_not_finish_try_again')); }
  }
  build() {
    Column({ space: 12 }) {
      QRCode(this.address + '/connect').width(192).height(192).color(Color.Black).backgroundColor(Color.White)
        .accessibilityText(localized($r('app.string.ui_service_connection_code')))
      Text(this.address + '/connect').copyOption(CopyOptions.LocalDevice)
      Button(localized($r('app.string.ui_share_connection_link'))).onClick(() => { this.share(); })
      if (this.error) { Text(this.error) }
    }.width('100%')
  }
}
