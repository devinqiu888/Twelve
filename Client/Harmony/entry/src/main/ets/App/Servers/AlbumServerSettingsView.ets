import { localized } from '../L10n';
import { AlbumConnections } from "./AlbumConnections";
import { inspect, Instance, official } from './AlbumServer';

@Component
export struct AlbumServerSettingsView {
  accept: (s: Instance)=>void = (_s: Instance)=>{};
  @State confirmed: Instance | null = null;
  @State address: string = '';
  @State status: string = '';
  @State recent: string[] = [];
  @State busy: boolean = false;
  private generation: number = 0;
  scanned:string='';
  aboutToAppear():void{
    this.loadRecent();
    if(this.scanned){this.address=this.scanned;this.check();}
  }
  private async loadRecent(): Promise<void> {
    try { this.recent = await new AlbumConnections().recent(); } catch { this.recent = []; }
  }
  aboutToDisappear(): void { this.generation++; }
  private async check(): Promise<void> {
    const request = ++this.generation;
    this.busy = true; this.confirmed = null;
    this.status = localized($r('app.string.ui_verifying_album_and_file_transfer_services'));
    try {
      const result = await inspect(this.address);
      if (request === this.generation) { this.confirmed = result; this.status = result.api===official?localized($r('app.string.ui_twelve_official_service')):result.name + localized($r('app.string.ui_albums_3')) + result.api + localized($r('app.string.ui_files')) + result.files + localized($r('app.string.ui_invitations')) + result.invites + localized($r('app.string.ui_authentication_2')) + (result.authority || localized($r('app.string.ui_device_identity'))); }
    } catch {
      if (request === this.generation) { this.status = localized($r('app.string.ui_verification_failed_check_the_https_address_and_your_connection_then')); }
    } finally { if (request === this.generation) { this.busy = false; } }
  }
  build() {
    Column({ space: 14 }) {
      Text(localized($r('app.string.ui_manual_connection'))).fontSize(32).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if(this.recent.length){
        Text(localized($r('app.string.ui_connected_self_hosted_services'))).fontWeight(FontWeight.Medium)
        ForEach(this.recent, (address: string) => {
          Button(address).buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.busy)
            .onClick(()=>{this.address=address;this.check();})
        }, (address: string) => address)
      }
      Text(localized($r('app.string.ui_manual_hint'))).fontColor($r('app.color.muted'))
      TextInput({ text: this.address, placeholder: 'https://albums.example.com' }).enabled(!this.busy)
        .id('serverAddress').accessibilityText(localized($r('app.string.ui_https_album_service_address'))).onChange((value: string) => { if(this.address===value){return;} this.address = value; this.confirmed = null; this.status = ''; })
      Button(this.busy?localized($r('app.string.ui_verifying')):localized($r('app.string.ui_verify_connection'))).enabled(!this.busy && !!this.address.trim()).onClick(() => { this.check(); })
      if (this.confirmed) { Button(localized($r('app.string.ui_use_this_service'))).onClick(()=>{ if(this.confirmed){this.accept(this.confirmed);} }) }
      Text(this.status).fontColor($r('app.color.ink'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
