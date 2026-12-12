import { localized } from '../../L10n';
import { official } from '../../Servers/AlbumServer';
import { AlbumAction } from '../AlbumView';
import { AlbumActionConfirmation, albumActionTitle } from '../../Media/MediaDetailView';
import { AlbumLibrary } from '../AlbumLibrary';
import { Applicant } from '../AlbumService';

interface SettingsOption {value:string;action:()=>void;}
@Component
export struct AlbumMembersView {
  @ObjectLink @Watch('roleChanged') vm:AlbumLibrary;
  private revision: number = -1;
  private roleChanged(): void {
    if (this.revision !== this.vm.managementRevision) {
      this.revision = this.vm.managementRevision;
      this.openChoices = '';
      this.expanded = false;
      this.removing = null;
      this.resettingLink = false;
    }
  }
  @State refreshing:boolean=false;
  @State expanded:boolean=false;
  @State openChoices:string='';
  private albumActionDialog: CustomDialogController | null = null;
  private openAlbumAction(): void {
    this.vm.confirmAlbumAction(() => {
      this.albumActionDialog?.close();
      this.albumActionDialog = null;
    });
    const action = this.vm.confirmingAction;
    if (action === null) { return; }
    this.albumActionDialog = new CustomDialogController({
      builder: AlbumActionConfirmation({action:action,albumName:this.vm.album?.title??'',
        cancel:()=>{this.vm.cancelAction();},submit:()=>this.vm.submitAction()}),
      autoCancel:false,
      onWillDismiss:()=>{this.vm.cancelAction();},
      cancel:()=>{this.vm.cancelAction();}
    });
    this.albumActionDialog.open();
  }
  private auth():string{return this.vm.instance?.auth==='device'?localized($r('app.string.ui_this_device')):this.vm.instance?.auth==='feedmebro-v1'?localized($r('app.string.ui_feedmebro_account')):localized($r('app.string.ui_self_hosted_account'));}
  private access(p:Applicant):string{return p.access==='view'?localized($r('app.string.ui_preview_only')):p.access==='download'?localized($r('app.string.ui_can_save_originals')):localized($r('app.string.ui_can_upload_and_save'));}
  private memberMenu(p:Applicant):SettingsOption[]{
    const options:SettingsOption[]=[];
    [localized($r('app.string.ui_preview_only')),localized($r('app.string.ui_can_save_originals')),localized($r('app.string.ui_can_upload_and_save'))].forEach((name:string,i:number)=>{
      options.push({value:name,action:()=>{this.vm.review({'action':'access','id':p.id,'access':['view','download','contribute'][i]});}});
    });
    if(this.vm.instance?.auth!=='device'){
      options.push({value:p.assistant===1?localized($r('app.string.ui_remove_co_manager_role')):localized($r('app.string.ui_make_co_manager')),action:()=>{this.vm.authorityForm(p.assistant===1?'undelegate':'delegate',p.id,p.name);}});
      options.push({value:localized($r('app.string.ui_invite_to_take_ownership')),action:()=>{this.vm.authorityForm('offer',p.id,p.name);}});
    }
    options.push({value:localized($r('app.string.ui_remove_member')),action:()=>{this.remove(p);}});return options;
  }
  @State private removing: Applicant | null = null;
  @State private resettingLink: boolean = false;
  private remove(p: Applicant): void { this.removing = p; }
  private resetLink(): void { this.resettingLink = true; }
  @Builder
  managementConfirmation(title: string, message: string, confirm: string, action: () => void) {
    Column({ space: 14 }) {
      Text(title).fontSize(20).fontWeight(FontWeight.Bold).width('100%')
      Text(message).width('100%')
      Row({ space: 10 }) {
        Button(localized($r('app.string.ui_cancel'))).onClick(() => { this.removing = null; this.resettingLink = false; })
        Button(confirm).onClick(action)
      }
    }.padding(16).width('100%')
  }
  @Builder
  heading(title:string){
    Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted')).width('100%').padding({left:14,top:10,bottom:2})
  }
  @Builder
  line(glyph:Resource,title:string,value:string,accessory:Resource|null=null,danger:boolean=false){
    Row({space:10}){
      SymbolGlyph(glyph).width(24).height(24).fontSize(19).fontColor([danger?$r('app.color.error'):$r('app.color.accent')]).accessibilityLevel('no')
      Text(title).layoutWeight(1).fontSize(16).fontColor(danger?$r('app.color.error'):$r('app.color.ink')).maxLines(2)
      if(value){Text(value).fontSize(14).fontColor($r('app.color.muted')).maxLines(2)}
      if(accessory){SymbolGlyph(accessory).fontSize(14).fontColor([$r('app.color.muted')]).accessibilityLevel('no')}
    }.width('100%').constraintSize({minHeight:48}).padding({left:12,right:12})
  }
  @Builder
  action(glyph:Resource,title:string,value:string,fn:()=>void,danger:boolean=false,expanded:boolean=false){
    Button({type:ButtonType.Normal}){
      this.line(glyph,title,value,expanded?$r('sys.symbol.chevron_down'):$r('sys.symbol.chevron_right'),danger)
    }.width('100%').height('auto').padding(0).borderRadius(10).backgroundColor(Color.Transparent)
      .accessibilityText(value?title+'：'+value:title).id(value?title+'：'+value:title).onClick(fn)
  }
  @Builder
  menu(glyph:Resource,title:string,value:string,entries:SettingsOption[]){
    ListItem({style:ListItemStyle.CARD}){
      Column(){
        Button({type:ButtonType.Normal}){
          this.line(glyph,title,value,$r('sys.symbol.chevron_down'))
        }.width('100%').height('auto').padding(0).borderRadius(10).backgroundColor(Color.Transparent)
          .accessibilityText(title+'：'+value).id(title).onClick(()=>{this.openChoices=this.openChoices===title?'':title;})
        this.choices(title,value,entries)
      }.width('100%')
    }
  }
  @Builder
  member(p:Applicant){
    ListItem({style:ListItemStyle.CARD}){
      Column(){
        Row(){
          Column({space:4}){
            Text(p.name).fontSize(16).fontColor($r('app.color.ink')).maxLines(2)
            Text(this.access(p)).fontSize(14).fontColor($r('app.color.muted'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          AlbumAction({glyph:$r('sys.symbol.ellipsis_circle'),label:localized($r('app.string.ui_manage'))+p.name,
            action:()=>{this.openChoices=this.openChoices===p.id?'':p.id;}})
        }.width('100%').padding({left:12,right:4})
        this.choices(p.id,this.access(p),this.memberMenu(p))
      }.width('100%')
    }
  }
  @Builder
  choices(key:string,value:string,entries:SettingsOption[]){
      if(this.openChoices===key){
        ForEach(entries,(entry:SettingsOption)=>{
          Button({type:ButtonType.Normal}){
            Row({space:10}){
              Text(entry.value).layoutWeight(1).fontSize(15).fontColor($r('app.color.ink'))
              if(entry.value===value){SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.accent')])}
            }.height(48).width('100%').padding({left:46,right:12})
          }.width('100%').height(48).padding(0).backgroundColor($r('app.color.surface_low')).id('choice-'+entry.value)
            .accessibilitySelected(entry.value===value).onClick(()=>{this.openChoices='';entry.action();})
        },(entry:SettingsOption)=>entry.value)
      }
  }
  build(){
    if(this.vm.membership?.isOwner && this.removing){
      this.managementConfirmation(localized($r('app.string.ui_remove_member_2')),this.removing.name,localized($r('app.string.ui_remove_2')),()=>{
        const applicant = this.removing;
        this.removing = null;
        if(applicant){this.vm.review({'action':'remove','id':applicant.id});}
      })
    }else if(this.vm.membership?.isOwner && this.resettingLink){
      this.managementConfirmation(localized($r('app.string.ui_reset_invitation_link')),localized($r('app.string.ui_existing_links_will_stop_working_members_who_already_joined_will')),localized($r('app.string.ui_reset')),()=>{
        this.resettingLink = false;
        this.vm.resetInvite();
      })
    }else{
    Refresh({refreshing:$$this.refreshing}) {
    List({space:12}){
      if(this.vm.instance?.api===official){
        ListItemGroup({header:this.heading(localized($r('app.string.ui_security'))),style:ListItemGroupStyle.CARD}){
          ListItem({style:ListItemStyle.CARD}){this.action($r('sys.symbol.lock'),localized($r('app.string.ui_end_to_end_encryption')),this.vm.album?.keyID?localized($r('app.string.ui_on')):localized($r('app.string.ui_off')),()=>{this.vm.openEncryption();})}
        }.backgroundColor($r('app.color.panel')).id('securityGroup')
      }
      if(this.vm.membership){
        ListItemGroup({header:this.heading(localized($r('app.string.ui_management'))),style:ListItemGroupStyle.CARD}){
          ListItem({style:ListItemStyle.CARD}){this.line($r('sys.symbol.person'),localized($r('app.string.ui_my_role')),this.vm.membership.isOwner?localized($r('app.string.ui_album_owner')):localized($r('app.string.ui_co_manager')))}
          ListItem({style:ListItemStyle.CARD}){this.line($r('sys.symbol.key'),localized($r('app.string.ui_authentication_method')),this.auth())}.id(localized($r('app.string.ui_authentication'))+this.auth())
          if(this.vm.membership.isOwner && this.vm.instance?.auth!=='device'){
            ListItem({style:ListItemStyle.CARD}){this.action($r('sys.symbol.lock'),localized($r('app.string.ui_verify_administrator_identity')),'',()=>{this.vm.authorityForm('verify','0','');})}
          }
          if(this.vm.membership.isOwner && this.vm.membership.offeredTo){
            ListItem({style:ListItemStyle.CARD}){this.action($r('sys.symbol.person'),localized($r('app.string.ui_withdraw_transfer_invitation')),this.vm.membership.offeredTo,()=>{this.vm.review({'action':'cancelOffer'});})}
          }
        }.backgroundColor($r('app.color.panel')).id('identityGroup')
        if(this.vm.membership.requests.length){
          ListItemGroup({header:this.heading(localized($r('app.string.ui_pending_requests'))+this.vm.membership.requests.length),style:ListItemGroupStyle.CARD}){
          ForEach(this.vm.membership.requests,(p:Applicant)=>{
            ListItem(){
              Column({space:6}){
                Text(p.name).fontWeight(FontWeight.Medium)
                if(p.created){Text(new Date(p.created).toLocaleString()).fontSize(13).fontColor($r('app.color.muted'))}
                if(p.note){Text(p.note).fontSize(14).fontColor($r('app.color.muted'))}
                Row({space:12}){
                  Button(localized($r('app.string.ui_approve'))).layoutWeight(1).backgroundColor($r('app.color.tonal')).fontColor($r('app.color.on_tonal')).enabled(!this.vm.busy).onClick(()=>{this.vm.review({'action':'approve','id':p.id});})
                  Button(localized($r('app.string.ui_decline'))).layoutWeight(1).backgroundColor($r('app.color.error_panel')).fontColor($r('app.color.error')).enabled(!this.vm.busy).onClick(()=>{this.vm.review({'action':'deny','id':p.id});})
                }
              }.width('100%').alignItems(HorizontalAlign.Start).padding(12)
            }.constraintSize({minHeight:120})
          },(p:Applicant)=>p.id)
          }.backgroundColor($r('app.color.panel'))
        }
        ListItemGroup({style:ListItemGroupStyle.CARD}){
          ListItem({style:ListItemStyle.CARD}){
            this.action($r('sys.symbol.person_2'),localized($r('app.string.ui_members'))+(this.vm.membership.members.length+1),'',()=>{this.expanded=!this.expanded;},false,this.expanded)
          }
          if(this.expanded){
            ListItem({style:ListItemStyle.CARD}){this.line($r('sys.symbol.person'),localized($r('app.string.ui_owner')),this.vm.membership.isOwner?localized($r('app.string.ui_me')):localized($r('app.string.ui_album_owner')))}
            ForEach(this.vm.membership.members,(p:Applicant)=>{
              if(this.vm.membership?.isOwner){this.member(p)}
              else{ListItem({style:ListItemStyle.CARD}){this.line($r('sys.symbol.person'),p.name,this.access(p))}}
            },(p:Applicant)=>p.id)
          }
        }.backgroundColor($r('app.color.panel')).id('membersGroup')
        if (this.vm.instance?.api === official && this.vm.instance?.auth === 'device') {
          ListItem() {
            Text(localized($r('app.string.ui_each_shared_album_on_the_twelve_service_supports_up_to')))
              .fontSize(14).fontColor($r('app.color.muted')).padding({ left: 16, right: 16, bottom: 8 })
          }
        }
        if(this.vm.membership.isOwner){
          ListItemGroup({header:this.heading(localized($r('app.string.ui_resource_limits'))),style:ListItemGroupStyle.CARD}){
            ListItem({style:ListItemStyle.CARD}){this.action($r('sys.symbol.externaldrive'),localized($r('app.string.ui_storage_and_uploads')),'',()=>{this.vm.resource('storage');})}
            ListItem({style:ListItemStyle.CARD}){this.action($r('sys.symbol.arrow_down_circle'),localized($r('app.string.ui_simultaneous_download_limits')),'',()=>{this.vm.resource('limits');})}
          }.backgroundColor($r('app.color.panel')).id('resourcesGroup')
          ListItemGroup({header:this.heading(localized($r('app.string.ui_how_members_join'))),style:ListItemGroupStyle.CARD}){
            this.menu($r('sys.symbol.link'),localized($r('app.string.ui_friends_with_an_invitation_link')),this.vm.membership.mode==='approval'?localized($r('app.string.ui_require_my_approval')):this.vm.membership.mode==='link'?localized($r('app.string.ui_join_directly')):localized($r('app.string.ui_pause_new_invitations')),
              [{value:localized($r('app.string.ui_require_my_approval')),action:()=>{this.vm.review({'action':'mode','mode':'approval'});}},{value:localized($r('app.string.ui_join_directly')),action:()=>{this.vm.review({'action':'mode','mode':'link'});}},{value:localized($r('app.string.ui_pause_new_invitations')),action:()=>{this.vm.review({'action':'mode','mode':'paused'});}}])
            this.menu($r('sys.symbol.clock'),localized($r('app.string.ui_invitation_expires')),this.vm.membership.expires?new Date(this.vm.membership.expires).toLocaleDateString():localized($r('app.string.ui_never_expires')),
              [0,1,7,30].map((d:number):SettingsOption=>({value:d===0?localized($r('app.string.ui_never_expires')):String(d)+localized($r('app.string.ui_days')),action:()=>{this.vm.review({'action':'expiry','days':String(d)});}})))
            ListItem({style:ListItemStyle.CARD}){this.action($r('sys.symbol.arrow_counterclockwise'),localized($r('app.string.ui_reset_invitation_link_2')),'',()=>{this.resetLink();},true)}
          }.backgroundColor($r('app.color.panel')).id('joinGroup')
        }
      }
      if(this.vm.albumAction() !== null){
        ListItemGroup({style:ListItemGroupStyle.CARD}){
          ListItem({style:ListItemStyle.CARD}){
            this.action($r('sys.symbol.trash'),albumActionTitle(this.vm.albumAction()!),'',
              ()=>{this.openAlbumAction();},true)
          }
        }.backgroundColor($r('app.color.panel'))
      }
      if(this.vm.busy){ListItem({style:ListItemStyle.CARD}){LoadingProgress().width(32).height(32)}}
      if(this.vm.notice){ListItem({style:ListItemStyle.CARD}){Text(this.vm.notice).fontSize(14).padding(12)}}
      if(this.vm.canManage()&&!this.vm.membership&&!this.vm.busy){ListItem({style:ListItemStyle.CARD}){Button(localized($r('app.string.ui_reload'))).onClick(()=>{this.vm.review();})}}
    }.width('100%').height('100%').padding({bottom:16}).enabled(!this.vm.busy).backgroundColor($r('app.color.paper'))
    }.width("100%").height("100%").onRefreshing(async ()=>{
      try { await this.vm.review(); } finally { this.refreshing=false; }
    })
    }
  }
}
@Component
export struct AlbumSettingsGroup {
  @Require @Prop title:string;
  @BuilderParam content:()=>void;
  build(){
    Column(){
      Text(this.title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted')).width('100%').padding({left:16,top:12,bottom:4})
      this.content()
    }.width('100%').padding({bottom:6}).backgroundColor($r('app.color.panel')).borderRadius(16).clip(true)
  }
}
@Component
export struct AlbumSettingsValue {
  @Require @Prop label:string; @Require @Prop value:string;
  build(){
    Row({space:8}){
      Text(this.label).layoutWeight(1).fontColor($r('app.color.ink'))
      Text(this.value).fontColor($r('app.color.muted'))
    }.width('100%').constraintSize({minHeight:48}).padding({left:16,right:16})
  }
}
@Component
export struct AlbumSettingsAmount {
  @Require @Prop label:string; @Require @Prop value:string; @Require @Prop field:string;
  @Prop error:string="";
  changed:(v:string)=>void=()=>{};
  build(){
    Column(){
    Row({space:10}){
      Text(this.label).layoutWeight(1).fontColor($r('app.color.ink'))
      TextInput({text:this.value}).width(106).textAlign(TextAlign.End).type(InputType.Number)
        .accessibilityText(this.label).id(this.field).backgroundColor($r('app.color.surface_low')).onChange(this.changed)
    }.width('100%').constraintSize({minHeight:52}).padding({left:16,right:12})
    if(this.error){Text(this.error).width("100%").fontSize(13).fontColor($r("app.color.error")).padding({left:16,right:12,bottom:6})}
    }.width("100%")
  }
}
