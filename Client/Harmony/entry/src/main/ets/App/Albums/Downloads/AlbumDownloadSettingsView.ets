import { localized } from '../../L10n';
import { AlbumSettingsGroup, AlbumSettingsValue } from '../Membership/AlbumMembersView';
import { AlbumLibrary } from '../AlbumLibrary';

@Component
export struct AlbumDownloadSettingsView {
  @ObjectLink vm: AlbumLibrary;
  @State total: number | undefined = undefined;
  @State perMember: number | undefined = undefined;
  @State refreshing: boolean = false;

  private albumLimit(): number { return this.total ?? this.vm.limits?.albumLimit ?? 1; }
  private memberLimit(): number { return this.perMember ?? this.vm.limits?.memberLimit ?? 1; }

  private edited(): boolean {
    return !!this.vm.limits && (this.albumLimit() !== this.vm.limits.albumLimit ||
      this.memberLimit() !== this.vm.limits.memberLimit);
  }

  private async save(): Promise<void> {
    if (this.vm.busy || !this.edited()) { return; }
    await this.vm.resource('limits', undefined, this.albumLimit(), this.memberLimit());
    if (this.vm.notice === localized($r('app.string.ui_settings_saved'))) {
      this.total = undefined;
      this.perMember = undefined;
    }
  }

  @Builder
  actions() {
    if (this.vm.limits) {
      Button(localized($r('app.string.ui_save'))).height(56).id('saveDownloadLimits').accessibilityText(localized($r('app.string.ui_save_download_limit')))
        .buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.vm.busy && this.edited())
        .onClick(() => { this.save(); })
    }
  }

  @Builder
  amount(label: string, field: string, value: () => number, maximum: () => number, changed: (value: number) => void) {
    Row() {
      Text(label).layoutWeight(1)
      Counter() { Text(String(value())).textAlign(TextAlign.Center).width(40) }
        .id(field).accessibilityDescription(label + localized($r('app.string.ui_comma')) + value() + localized($r('app.string.ui_items')))
        .enableDec(value() > 1).enableInc(value() < maximum())
        .onDec(() => { changed(value() - 1); }).onInc(() => { changed(value() + 1); })
    }.width('100%').padding(12)
  }

  build() {
    NavDestination() {
      Refresh({ refreshing: $$this.refreshing }) {
        Scroll() {
          Column({ space: 12 }) {
            if (this.vm.limits) {
              AlbumSettingsGroup({ title: localized($r('app.string.ui_original_download_limit')) }) {
                this.amount(localized($r('app.string.ui_per_album')), 'albumLimit', () => this.albumLimit(), () => 128, (value: number) => {
                  if (this.memberLimit() > value) { this.perMember = value; }
                  this.total = value;
                })
                this.amount(localized($r('app.string.ui_per_member')), 'memberLimit', () => this.memberLimit(), () => this.albumLimit(),
                  (value: number) => { this.perMember = value; })
              }
              Text(localized($r('app.string.ui_each_live_photo_counts_as_one_item_browsing_thumbnails_does')))
                .fontSize(14).fontColor($r('app.color.muted'))
              AlbumSettingsGroup({ title: localized($r('app.string.ui_current_downloads')) }) {
                AlbumSettingsValue({ label: localized($r('app.string.ui_items_in_progress')), value: String(this.vm.limits.activeItems) })
                AlbumSettingsValue({ label: localized($r('app.string.ui_members_downloading')), value: String(this.vm.limits.activeMembers) })
              }
            } else if (!this.vm.busy) {
              Button(localized($r('app.string.ui_reload'))).onClick(() => { this.vm.resource('limits'); })
            }
            if (this.vm.busy) { LoadingProgress().height(30).width(30) }
            if (this.vm.notice) { Text(this.vm.notice) }
          }.width('100%').enabled(!this.vm.busy)
        }.width('100%').height('100%').align(Alignment.Top)
      }.onRefreshing(async () => {
        try {
          if (!this.vm.busy) {
            if (!this.edited()) { this.total = undefined; this.perMember = undefined; }
            else { this.total = this.albumLimit(); this.perMember = this.memberLimit(); }
            await this.vm.resource('limits');
          }
        } finally { this.refreshing = false; }
      })
    }.title(localized($r('app.string.ui_simultaneous_download_limits')))
      .onBackPressed(() => { if (!this.vm.busy) { this.vm.back(); } return true; })
      .menus(this.actions).width('100%').height('100%')
      .backgroundColor($r('app.color.paper'))
  }
}
