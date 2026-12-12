import { localized } from '../L10n';
import { deviceInfo } from "@kit.BasicServicesKit";
import { official } from "../Servers/AlbumServer";
import { AlbumLibrary } from './AlbumLibrary';

@Component
export struct AlbumCreationSettings {
  @ObjectLink vm: AlbumLibrary;
  @State title: string='';
  @State encrypted: boolean=false;
  @State direct: boolean=false;
  @State days:number=0; @State custom:boolean=false; @State total:string='4'; @State per:string='2';
  private validLimits(): boolean {
    const total = Number(this.total);
    const per = Number(this.per);
    return Number.isInteger(total) && Number.isInteger(per) && total >= 1 && total <= 128 && per >= 1 && per <= total;
  }
  build() {
    Column({space:12}) {
      Text(localized($r('app.string.ui_create_album'))).fontSize(28).fontWeight(FontWeight.Bold)
      Text(localized($r('app.string.ui_album_name')))
      TextInput({placeholder:localized($r('app.string.ui_for_example_weekend_getaway')),text:this.title}).id('createTitle').maxLength(120).enabled(!this.vm.busy).onChange((v:string)=>{this.title=v;})
      Text(localized($r('app.string.ui_invitation_settings')))
      Row({space:8}) {
        Text(this.direct?localized($r('app.string.ui_anyone_with_the_link_can_join')):localized($r('app.string.ui_require_my_approval')))
        Toggle({type:ToggleType.Switch,isOn:this.direct}).accessibilityText(localized($r('app.string.ui_anyone_with_the_link_can_join'))).enabled(!this.vm.busy).onChange((v:boolean)=>{this.direct=v;})
      }
      Text(localized($r('app.string.ui_invitation_link_expiry')))
      Select([{value:localized($r('app.string.ui_never_expires'))},{value:localized($r('app.string.ui_1_day'))},{value:localized($r('app.string.ui_7_days'))},{value:localized($r('app.string.ui_30_days'))}]).selected([0,1,7,30].indexOf(this.days))
        .value(this.days===0?localized($r('app.string.ui_never_expires')):String(this.days)+localized($r('app.string.ui_days'))).onSelect((i:number)=>{this.days=[0,1,7,30][i];})
      Row({space:8}){
        Text(localized($r('app.string.ui_custom_simultaneous_download_limits')))
        Toggle({type:ToggleType.Switch,isOn:this.custom}).accessibilityText(localized($r('app.string.ui_custom_simultaneous_download_limits'))).onChange((v:boolean)=>{this.custom=v;})
      }
      if(this.custom){
        Text(localized($r('app.string.ui_per_album_1_128')))
        TextInput({text:this.total}).type(InputType.Number).maxLength(3).onChange((v:string)=>{this.total=v;})
        Text(localized($r('app.string.ui_per_member')))
        TextInput({text:this.per}).type(InputType.Number).maxLength(3).onChange((v:string)=>{this.per=v;})
        if(!this.validLimits()){
          Text(localized($r('app.string.ui_the_album_limit_must_be_a_whole_number_from_1')))
            .fontSize(14).fontColor($r("app.color.error"))
        }
      }
      if(this.vm.instance?.api===official && deviceInfo.sdkApiVersion>=22){
        Row({space:8}){
          Text(localized($r('app.string.ui_end_to_end_encryption')))
          Toggle({type:ToggleType.Switch,isOn:this.encrypted}).accessibilityText(localized($r('app.string.ui_end_to_end_encryption'))).enabled(!this.vm.busy)
            .onChange((value:boolean)=>{this.encrypted=value;})
        }
        if(this.encrypted){
          Text(localized($r('app.string.ui_encryption_cannot_be_turned_off_new_devices_need_the_owners')))
            .fontSize(14).fontColor($r("app.color.muted"))
        }
      }
      Button(this.vm.busy?localized($r('app.string.ui_creating')):localized($r('app.string.ui_create'))).id('confirmCreate').enabled(!!this.title.trim()&&!this.vm.busy&&(!this.custom || this.validLimits()))
        .onClick(()=>{this.vm.create(this.title,this.direct?'link':'approval',this.days,this.custom?Number(this.total):0,Number(this.per),this.encrypted);})
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
