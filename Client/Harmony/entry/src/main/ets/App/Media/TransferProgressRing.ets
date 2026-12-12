import { localized } from '../L10n';
import { AlbumLibrary } from '../Albums/AlbumLibrary';
@Component
export struct TransferProgressRing {
  @ObjectLink vm:AlbumLibrary;
  private known():boolean{return this.vm.uploading?!this.vm.uploadStopping && this.vm.uploadSize>0:!this.vm.stopped && !this.vm.waiting && this.vm.size>0;}
  private percent():number{
    const value=this.vm.uploading?(this.vm.uploadDone+this.vm.uploadBytes/Math.max(1,this.vm.uploadSize))/Math.max(1,this.vm.uploadCount):
      (this.vm.downloadIndex+this.vm.bytes/Math.max(1,this.vm.size))/Math.max(1,this.vm.total);
    return Math.max(0,Math.min(100,100*value));
  }
  private phase():string{
    if(this.vm.uploading){return this.vm.uploadStopping?localized($r('app.string.ui_stopping_upload')):this.vm.uploadSize?localized($r('app.string.ui_uploading')):localized($r('app.string.ui_preparing_upload'));}
    return this.vm.stopped?localized($r('app.string.ui_stopping_download')):this.vm.waiting?localized($r('app.string.ui_waiting_to_download')):this.vm.current===localized($r('app.string.ui_waiting_for_gallery_confirmation'))?localized($r('app.string.ui_saving_to_gallery')):this.vm.size?localized($r('app.string.ui_downloading')):localized($r('app.string.ui_preparing_download'));
  }
  private count():string{return this.vm.uploading?localized($r('app.string.ui_uploaded'))+this.vm.uploadDone+'/'+this.vm.uploadCount:localized($r('app.string.ui_saved_2'))+this.vm.done+'/'+this.vm.total;}
  build(){
    Row({space:6}){
      if(this.known()){
        Progress({value:this.percent(),total:100,type:ProgressType.Ring}).width(22).height(22).style({strokeWidth:2.5})
          .color(this.vm.uploading?$r('app.color.upload_progress'):$r('app.color.download')).backgroundColor($r('app.color.tonal'))
      }else{
        LoadingProgress().width(22).height(22).color(this.vm.uploading?$r('app.color.upload_progress'):$r('app.color.download'))
      }
      Text(this.count()).fontSize(17).fontWeight(FontWeight.Medium).maxLines(1)
    }.height(48).justifyContent(FlexAlign.Center).accessibilityGroup(true).accessibilityText(this.phase()+localized($r('app.string.ui_comma'))+this.count())
      .accessibilityDescription(this.known()?(this.vm.uploading?this.vm.uploadBytes+' / '+this.vm.uploadSize:this.vm.bytes+' / '+this.vm.size)+' B':this.phase())
      .id(this.vm.uploading?'uploadRing':'downloadRing')
  }
}
