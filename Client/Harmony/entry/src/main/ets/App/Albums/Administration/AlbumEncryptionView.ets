import { localized } from '../../L10n';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { AlbumLibrary } from '../AlbumLibrary';

@Component
export struct AlbumEncryptionView {
  @ObjectLink vm: AlbumLibrary;
  aboutToAppear(): void { this.vm.refreshEncryption(); }
  aboutToDisappear(): void { this.vm.cancelKeyRequest(); }

  private async scanDevice(): Promise<void> {
    try {
      const result = await scanBarcode.startScanForResult(this.getUIContext().getHostContext() as common.UIAbilityContext,
        {scanTypes: [scanCore.ScanType.QR_CODE], enableAlbum: true});
      if (this.vm.page !== 'encryption') { return; }
      const code = result.originalValue.trim();
      if (!this.vm.validKeyRequest(code)) { this.vm.notice = localized($r('app.string.ui_this_qr_code_does_not_match_the_album_or_key')); return; }
      this.getUIContext().showAlertDialog({
        title: localized($r('app.string.ui_authorize_the_device_in_front_of_you')), message: localized($r('app.string.ui_this_device_will_be_able_to_decrypt_photos_it_has')),
        primaryButton: {value: localized($r('app.string.ui_cancel')), action: () => {}},
        secondaryButton: {value: localized($r('app.string.ui_authorize')), action: () => { this.vm.approveKeyRequest(code); }}
      });
    } catch {
      if (this.vm.page === 'encryption') { this.vm.notice = localized($r('app.string.ui_no_device_code_found_scan_again')); }
    }
  }

  private statusLabel(): string {
    switch (this.vm.encryptionStatus) {
      case 'enabled': return localized($r('app.string.ui_end_to_end_encryption_is_on'));
      case 'disabled': return localized($r('app.string.ui_end_to_end_encryption_is_off'));
      case 'legacy': return localized($r('app.string.ui_this_service_does_not_provide_an_album_encryption_status_endpoint'));
      default: return this.vm.busy ? localized($r('app.string.ui_checking_encryption_status')) : localized($r('app.string.ui_couldnt_read_encryption_status'));
    }
  }

  @Styles
  primaryAction() {
    .width('100%').constraintSize({ minHeight: 48 }).backgroundColor($r('app.color.accent'))
  }

  build() {
    Column({ space: 12 }) {
      Text(this.vm.album?.title ?? '').fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Text(this.statusLabel()).fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      if (this.vm.encryptionStatus === 'enabled') {
        if (this.vm.hasAlbumKey) {
          Text(localized($r('app.string.ui_this_device_is_authorized')))
        } else {
          Text(localized($r('app.string.ui_show_the_album_owner_your_device_code_in_person')))
        }
        if (deviceInfo.sdkApiVersion < 22) {
          Text(localized($r('app.string.ui_this_system_version_cannot_send_or_receive_device_authorization_codes')))
        } else if (this.vm.hasAlbumKey && this.vm.album?.shared === false) {
          Button(localized($r('app.string.ui_scan_to_authorize_a_device'))).primaryAction().fontColor($r('app.color.on_accent')).enabled(!this.vm.busy).onClick(() => { this.scanDevice(); })
        } else if (!this.vm.hasAlbumKey) {
          if (this.vm.keyRequestCode) {
            QRCode(this.vm.keyRequestCode).width(220).height(220).color(Color.Black).backgroundColor(Color.White)
              .accessibilityText(localized($r('app.string.ui_album_device_authorization_qr_code')))
            Button(localized($r('app.string.ui_stop_waiting'))).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => { this.vm.cancelKeyRequest(); })
          } else {
            Button(localized($r('app.string.ui_show_device_code'))).primaryAction().fontColor($r('app.color.on_accent')).enabled(!this.vm.busy).onClick(() => { this.vm.requestAlbumKey(); })
          }
        }
      } else if (this.vm.encryptionStatus === 'disabled') {
        Text(localized($r('app.string.ui_only_future_uploads_will_be_encrypted_existing_files_stay_as')))
        if (this.vm.album?.shared === false && deviceInfo.sdkApiVersion >= 22) {
          Button(localized($r('app.string.ui_encrypt_future_uploads'))).primaryAction().fontColor($r('app.color.on_accent')).enabled(!this.vm.busy).onClick(() => {
            this.getUIContext().showAlertDialog({
              title: localized($r('app.string.ui_encryption_cannot_be_turned_off_once_enabled')), message: localized($r('app.string.ui_if_all_devices_with_keys_are_lost_encrypted_photos_cannot')),
              primaryButton: {value: localized($r('app.string.ui_cancel')), action: () => {}},
              secondaryButton: {value: localized($r('app.string.ui_turn_on_encryption')), action: () => { this.vm.enableEncryption(); }}
            });
          })
        }
      }
      Button(localized($r('app.string.ui_check_encryption_status_again'))).buttonStyle(ButtonStyleMode.TEXTUAL).fontColor($r('app.color.accent'))
        .enabled(!this.vm.busy && !this.vm.keyRequestCode).onClick(() => { this.vm.refreshEncryption(); })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12 })
  }
}
