import { localized } from '../../L10n';
import { AlbumLibrary } from '../../Albums/AlbumLibrary';
import { AlbumConnectionCodeView } from './AlbumConnectionCodeView';

export interface InstanceSettings { createPolicy: string; defaultAlbumMiB: number; }
export interface InstanceUsage { storedBytes: number; reservedBytes: number; limitBytes?: number; albums: number; }
export interface AlbumInstance {
  name: string; isAdmin: boolean; claimable: boolean; canCreate: boolean;
  settings?: InstanceSettings; usage?: InstanceUsage;
}

@Component
export struct AlbumInstanceView {
  @ObjectLink vm: AlbumLibrary;
  @State name: string = '';
  @State quota: string = '';
  @State adminOnly: boolean = false;
  @State code: string = '';
  private paths: NavPathStack = new NavPathStack();
  @State loaded: boolean = false;

  private async read(): Promise<void> {
    await this.vm.manageInstance();
    const value = this.vm.serviceDetails;
    if (value && !this.vm.notice) {
      this.name = value.name;
      this.quota = String(value.settings?.defaultAlbumMiB ?? 5120);
      this.adminOnly = value.settings?.createPolicy === 'admin';
      this.loaded = true;
    }
  }
  private async claim(): Promise<void> {
    await this.vm.manageInstance(this.code.trim());
    if (!this.vm.notice) { this.code = ''; await this.read(); }
  }
  aboutToAppear(): void { this.read(); }

  @Builder
  connectionCode() {
    NavDestination() {
      if (this.vm.serviceDetails?.isAdmin) {
        AlbumConnectionCodeView({ address: this.vm.instance?.api ?? '' })
      }
    }.title(localized($r('app.string.ui_service_connection_code'))).backgroundColor($r('app.color.paper'))
  }

  @Builder
  closeAction() {
    Button(localized($r('app.string.ui_close'))).buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.vm.busy)
      .onClick(() => { this.vm.closePanel(); })
  }

  build() {
    Navigation(this.paths) {
      Scroll() {
    Column({ space: 12 }) {
      Text(this.vm.instance?.api ?? '')
      if (this.vm.serviceDetails?.isAdmin && this.loaded) {
        TextInput({ text: this.name, placeholder: localized($r('app.string.ui_service_name')) }).onChange((value: string) => { this.name = value; })
        Row({ space: 8 }) {
          Text(localized($r('app.string.ui_only_service_administrators_can_create_albums')))
          Toggle({ type: ToggleType.Switch, isOn: this.adminOnly }).onChange((value: boolean) => { this.adminOnly = value; })
        }
        TextInput({ text: this.quota, placeholder: localized($r('app.string.ui_new_album_capacity_mib')) }).type(InputType.Number)
          .onChange((value: string) => { this.quota = value; })
        Button(localized($r('app.string.ui_save_settings'))).enabled(!this.vm.busy && !!this.name.trim() &&
          Number.isInteger(Number(this.quota)) && Number(this.quota) >= 1 && Number(this.quota) <= 1048576)
          .onClick(() => { this.vm.manageInstance('', this.name, this.adminOnly ? 'admin' : 'members', Number(this.quota)); })
        if (this.vm.serviceDetails.usage) {
          Text(localized($r('app.string.ui_storage_usage'))).fontWeight(FontWeight.Bold)
          Text(localized($r('app.string.ui_albums_2')) + this.vm.serviceDetails.usage.albums)
          Text(localized($r('app.string.ui_saved_3')) + this.vm.serviceDetails.usage.storedBytes + ' B')
          Text(localized($r('app.string.ui_reserved')) + this.vm.serviceDetails.usage.reservedBytes + ' B')
        }
        Button(localized($r('app.string.ui_share_service_connection_code'))).onClick(() => { this.paths.pushPath({name:'connectionCode'}); })
      } else if (this.vm.serviceDetails?.claimable) {
        Text(localized($r('app.string.ui_claim_this_service'))).fontWeight(FontWeight.Bold)
        Text(localized($r('app.string.ui_check_the_service_address_and_signed_in_account_the_code')))
        TextInput({ text: this.code, placeholder: localized($r('app.string.ui_administrator_pairing_code')) }).type(InputType.Password)
          .onChange((value: string) => { this.code = value; })
        Button(localized($r('app.string.ui_link_this_service_to_the_current_account'))).enabled(!this.vm.busy && /^[a-f0-9]{32}$/i.test(this.code.trim()))
          .onClick(() => { this.claim(); })
      } else if (this.loaded) {
        Text(localized($r('app.string.ui_this_account_does_not_have_permission_to_manage_the_service')))
      }
      Button(localized($r('app.string.ui_reload'))).enabled(!this.vm.busy).onClick(() => { this.read(); })
      if (this.vm.notice) { Text(this.vm.notice) }
    }.width('100%').enabled(!this.vm.busy)
      }.align(Alignment.Top).width('100%').height('100%')
    }.mode(NavigationMode.Stack).navDestination(this.connectionCode)
      .title(localized($r('app.string.ui_manage_this_service'))).titleMode(NavigationTitleMode.Mini).menus(this.closeAction)
      .width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}
