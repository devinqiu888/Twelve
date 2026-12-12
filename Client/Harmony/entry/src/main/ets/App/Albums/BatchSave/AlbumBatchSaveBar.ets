import { localized } from '../../L10n';
import { common } from '@kit.AbilityKit';
import { AlbumLibrary } from '../AlbumLibrary';
@Component
export struct AlbumBatchSaveBar {
  @ObjectLink vm: AlbumLibrary;
  build() {
    Column({space:8}) {
        if (this.vm.errors.size) {
          Button(localized($r('app.string.ui_retry_failed_items'))+this.vm.errors.size+localized($r('app.string.ui_close_paren'))).id('retryFailed').buttonStyle(ButtonStyleMode.NORMAL)
            .onClick(()=>{this.vm.download(this.getUIContext().getHostContext() as common.UIAbilityContext,this.vm.failures());})
        }
    }.width('100%').padding({left:12,right:12,top:4,bottom:4}).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.panel')).borderRadius(16)
  }
}
