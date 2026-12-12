import { localized } from '../../L10n';
import { AlbumSettingsGroup, AlbumSettingsValue, AlbumSettingsAmount } from '../Membership/AlbumMembersView';
import { AlbumLibrary } from '../AlbumLibrary';
import { StoragePolicy } from '../AlbumService';
@Component
export struct AlbumStorageView {
  @ObjectLink vm:AlbumLibrary;
  @State quota:string|undefined=undefined; @State photo:string|undefined=undefined; @State video:string|undefined=undefined; @State live:string|undefined=undefined;
  private bytes(n:number):string{return n>=1048576?(n/1048576).toFixed(1)+' MiB':n>=1024?(n/1024).toFixed(1)+' KiB':n+' B';}
  private valid(n:number,max:number):boolean{return Number.isSafeInteger(n) && n>=1 && n<=max;}
  private error(value:string|undefined, maximum:number):string{
    return value!==undefined && !this.valid(Number(value),maximum)?localized($r('app.string.ui_enter_a_whole_number_from_1_to'))+String(maximum)+localized($r('app.string.ui_inclusive')):"";
  }
  build(){
    Column({space:10}){
      if(this.vm.storage){
        AlbumSettingsGroup({title:localized($r('app.string.ui_storage_usage'))}){
          AlbumSettingsValue({label:localized($r('app.string.ui_saved')),value:this.bytes(this.vm.storage.storedBytes)})
          AlbumSettingsValue({label:localized($r('app.string.ui_reserved_for_uploads')),value:this.bytes(this.vm.storage.reservedBytes)})
          AlbumSettingsValue({label:localized($r('app.string.ui_available')),value:this.bytes(Math.max(0,this.vm.storage.quotaMiB*1048576-this.vm.storage.storedBytes-this.vm.storage.reservedBytes))})
          AlbumSettingsValue({label:localized($r('app.string.ui_service_limit_2')),value:this.bytes(this.vm.storage.ceilingMiB*1048576)})
        }
        AlbumSettingsGroup({title:localized($r('app.string.ui_upload_limits_mib'))}){
          AlbumSettingsAmount({label:localized($r('app.string.ui_album_capacity')),field:localized($r('app.string.ui_album_capacity')),error:this.error(this.quota,this.vm.storage.ceilingMiB),value:this.quota??String(this.vm.storage.quotaMiB),changed:(v:string)=>{this.quota=v;}})
          AlbumSettingsAmount({label:localized($r('app.string.ui_per_photo')),field:localized($r('app.string.ui_per_photo')),error:this.error(this.photo,100),value:this.photo??String(this.vm.storage.photoMiB),changed:(v:string)=>{this.photo=v;}})
          AlbumSettingsAmount({label:localized($r('app.string.ui_per_video')),field:localized($r('app.string.ui_per_video')),error:this.error(this.video,1024),value:this.video??String(this.vm.storage.videoMiB),changed:(v:string)=>{this.video=v;}})
          AlbumSettingsAmount({label:localized($r('app.string.ui_per_live_photo')),field:localized($r('app.string.ui_per_live_photo')),error:this.error(this.live,1124),value:this.live??String(this.vm.storage.liveMiB),changed:(v:string)=>{this.live=v;}})
        }
        Button(localized($r('app.string.ui_save_limits'))).width('100%').backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent')).enabled(!this.vm.busy && !!(this.quota||this.photo||this.video||this.live)
          && this.valid(Number(this.quota??this.vm.storage.quotaMiB),this.vm.storage.ceilingMiB)
          && this.valid(Number(this.photo??this.vm.storage.photoMiB),100) && this.valid(Number(this.video??this.vm.storage.videoMiB),1024)
          && this.valid(Number(this.live??this.vm.storage.liveMiB),1124)).onClick(async ()=>{
          const old=this.vm.storage!;
          const next:StoragePolicy={quotaMiB:Number(this.quota??old.quotaMiB),photoMiB:Number(this.photo??old.photoMiB),videoMiB:Number(this.video??old.videoMiB),
            liveMiB:Number(this.live??old.liveMiB),ceilingMiB:old.ceilingMiB,storedBytes:old.storedBytes,reservedBytes:old.reservedBytes};
          await this.vm.resource('storage',next);
          if(this.vm.notice===localized($r('app.string.ui_settings_saved'))){
            this.quota=undefined;this.photo=undefined;this.video=undefined;this.live=undefined;
          }
        })
      }else if(!this.vm.busy){Button(localized($r('app.string.ui_reload'))).onClick(()=>{this.vm.resource('storage');})}
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
