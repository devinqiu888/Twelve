import { localized } from '../L10n';
import { AlbumEncryptionView } from "../Albums/Administration/AlbumEncryptionView";
import { saveOriginal } from "../Media/MediaFiles";
import { AlbumInstanceView } from "./Administration/AlbumInstanceView";
import { NASPasswordView } from "./NASPasswordView";
import { AlbumMembersView } from '../Albums/Membership/AlbumMembersView';
import { AlbumView, AlbumAction } from '../Albums/AlbumView';
import { cards, Postcard } from '../Samples/TwelveSample';
import { AlbumRemoteSelectionGrid } from '../Albums/BatchSave/AlbumRemoteSelectionGrid';
import { Item } from '../CloudStorage/TwelveAPI';
import { MediaDetailView, MemberMediaPager } from '../Media/MediaDetailView';
import { AlbumServerSettingsView } from './AlbumServerSettingsView';
import { AlbumLibrary } from '../Albums/AlbumLibrary';
import { AlbumHomeView } from '../Albums/AlbumHomeView';
import { AlbumCreationSettings } from '../Albums/AlbumCreationSettings';
import { AlbumInvitationView, AlbumInvitationPrompt } from '../Albums/Membership/AlbumInvitationView';
import { AlbumAuthorityView } from '../Albums/Administration/AlbumAuthorityView';
import { AlbumStorageView } from '../Albums/Administration/AlbumStorageView';
import { AlbumDownloadSettingsView } from '../Albums/Downloads/AlbumDownloadSettingsView';
import { AlbumAccountLoginView } from './AlbumAccountLoginView';
import { DeviceAdmissionView } from './DeviceAdmissionView';
import { official, Instance, officialInvitation } from './AlbumServer';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { common } from '@kit.AbilityKit';

@Entry
@Component
struct AlbumStartView {
  @State vm: AlbumLibrary = new AlbumLibrary();
  @State page: string = 'home';
  @State private memberMedia:Item|null=null;
  @State private sampleMediaOpen: boolean = false;
  private memberCover:string='';
  private openMemberMedia=(item:Item,cover:string):void=>{
    this.memberCover=cover;
    this.memberMedia=item;
  };
  private closeMemberMedia=():void=>{this.memberMedia=null;};

  private closeFullScreen(): void {
    this.closeMemberMedia();
    this.sampleMediaOpen = false;
  }

  @Builder
  mediaFullScreen(){
    Stack(){
      Column().width('100%').height('100%').backgroundColor(Color.Black)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      if(this.memberMedia){
        MemberMediaPager({vm:this.vm,initial:this.memberMedia,initialCover:this.memberCover,
          isOpen:()=>this.memberMedia!==null})
      }else if(this.sampleMediaOpen){
        Swiper(){
          ForEach(cards, (_card: Postcard, index: number) => {
            MediaDetailView({card:cards[index],active:this.index===index && this.sampleMediaOpen})
          }, (card: Postcard) => card.file)
        }.index(this.index).loop(false).indicator(false).effectMode(EdgeEffect.None)
          .onChange((index:number)=>{this.index=index;}).width('100%').height('100%')
      }
      Button(localized($r('app.string.ui_done_2'))).height(48).constraintSize({minWidth:48}).fontColor(Color.White)
        .backgroundColor('#66000000').position({right:12,top:8})
        .id(localized($r('app.string.ui_done_2'))).onClick(()=>{this.closeFullScreen();})
    }.width('100%').height('100%').backgroundColor(Color.Black)
  }
  @State sampleSelecting: boolean = false;
  @State sampleSelection: number[] = [];
  @State sampleSaving: boolean = false;
  @State sampleStatus: string = "";
  private async saveSamples(): Promise<void> {
    if(this.sampleSaving || !this.sampleSelection.length){return;}
    this.sampleSaving=true;
    const selected=this.sampleSelection.slice();
    const failures:number[]=[];
    const context=this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      for(const index of selected){
        try { await saveOriginal(context,cards[index]); } catch { failures.push(index); }
      }
      this.sampleSelection=failures;
      this.sampleStatus=localized($r('app.string.ui_saved_2'))+String(selected.length-failures.length)+" / "+String(selected.length)+localized($r('app.string.ui_items'));
      if(failures.length){this.sampleStatus+=localized($r('app.string.ui_you_can_retry_unsaved_items'));}
    } finally { this.sampleSaving=false; }
  }
  @State index: number = 0;
  @StorageLink("pendingAlbumInvitation") @Watch("invitationReceived") pendingInvitation: string = "";
  @State sampleFromHome: boolean = false;
  private invitationReceived(): void {
    if (!this.vm.restoring && !this.vm.busy && !this.vm.running && this.vm.page !== 'official-admit' &&
      !this.sampleFromHome && !this.sampleSaving &&
      (!this.vm.instance || ['albums', 'items', 'join'].includes(this.vm.page)) && officialInvitation(this.pendingInvitation)) {
      this.openPendingInvitation();
    }
  }
  private async openPendingInvitation(): Promise<void> {
    const uri = this.pendingInvitation;
    if (officialInvitation(uri)) {
      this.page = 'home';
      await this.vm.scanInvite(uri);
      return;
    }
    this.vm.form("join");
    if (this.vm.page === "join") {
      await this.vm.scanInvite(uri);
      if (this.vm.invitation && this.pendingInvitation === uri) {
        this.pendingInvitation = "";
      }
    }
  }
  @State scanned: string = '';
  private async scanService():Promise<void>{
    try{
      const result=await scanBarcode.startScanForResult(this.getUIContext().getHostContext() as common.UIAbilityContext,
        {scanTypes:[scanCore.ScanType.QR_CODE],enableAlbum:true});
      const raw=result.originalValue.trim();
      const match=/^friendalbum:\/\/connect\?server=([^&#]+)$/.exec(raw);
      const address=match?decodeURIComponent(match[1]):raw.replace(/\/connect\/?$/,'');
      if(!/^https:\/\/[^?#@\s]+$/i.test(address)){throw new Error();}
      this.scanned=address;this.page='service';
    }catch{this.vm.notice=localized($r('app.string.ui_no_service_code_found_scan_the_administrators_code_or_enter'));}
  }

  private roleTimer: number = -1;
  aboutToAppear():void{this.vm.restore().then(()=>{this.invitationReceived();});}
  onPageShow(): void {
    this.invitationReceived();
    this.stopRoleRefresh();
    this.vm.refreshAlbumRole();
    this.roleTimer = setInterval(() => { this.vm.refreshAlbumRole(); }, 3000);
  }
  onPageHide(): void { this.stopRoleRefresh(); }
  aboutToDisappear(): void { this.stopRoleRefresh(); }
  private stopRoleRefresh(): void {
    if (this.roleTimer !== -1) { clearInterval(this.roleTimer); this.roleTimer = -1; }
  }
  onBackPress(): boolean {
    if(this.memberMedia || this.sampleMediaOpen){this.closeFullScreen();return true;}
    if(this.sampleSaving){return true;}
    if(this.page==="album" && this.sampleSelecting){
      this.sampleSelecting=false;this.sampleSelection=[];return true;
    }
    if(this.sampleFromHome){
      this.page="home";this.sampleFromHome=false;
      return true;
    }
    if(this.vm.restoring || this.vm.restoreFailure){return false;}
    if (this.vm.page === 'official-admit') {
      if (!this.vm.busy) { this.page = 'home'; this.vm.disconnect(); }
      return true;
    }
    if(this.vm.page==='albums' && this.vm.instance){return false;}
    if (this.vm.instance) { this.vm.back(); if (!this.vm.instance) { this.page='home'; } return true; }
    if (this.page === 'home') { return false; }
    this.page = 'home';
    return true;
  }
  @State private welcomeHeight: number = 0;

  private isWelcome(): boolean {
    return this.page === 'home' && !this.vm.instance && !this.vm.restoring &&
      !this.vm.restoreFailure && this.vm.page !== 'official-admit';
  }

  @Builder
  welcomePage() {
    Scroll() {
      Column({ space: 32 }) {
        Column({ space: 12 }) {
          Image($r('app.media.app_icon')).width(112).height(112).borderRadius(24)
            .objectFit(ImageFit.Contain).accessibilityLevel('no')
          Text(this.pendingInvitation ? localized($r('app.string.ui_join_friends_album')) : localized($r('app.string.ui_welcome')))
            .fontSize(32).fontWeight(FontWeight.Bold).textAlign(TextAlign.Center).fontColor($r('app.color.ink'))
          Text(this.pendingInvitation ? localized($r('app.string.ui_connect_to_your_friends_album_service_to_join_their_album')) :
            localized($r('app.string.ui_welcome_description')))
            .fontSize(16).textAlign(TextAlign.Center).fontColor($r('app.color.muted'))
          Button(localized($r('app.string.ui_explore_sample_album'))).buttonStyle(ButtonStyleMode.TEXTUAL)
            .enabled(!this.vm.busy).onClick(() => { this.page = 'album'; })
        }.width('100%')
        Column({ space: 8 }) {
          if (this.vm.notice) { Text(this.vm.notice).fontColor($r('app.color.error')) }
          if (officialInvitation(this.pendingInvitation)) {
            Button(localized($r('app.string.ui_open_received_album_invitation'))).width('100%')
              .enabled(!this.vm.busy).onClick(() => { this.openPendingInvitation(); })
          }
          Button(localized($r('app.string.ui_join_the_twelve_official_service'))).width('100%')
            .buttonStyle(ButtonStyleMode.EMPHASIZED).constraintSize({ minHeight: 48 })
            .enabled(!this.vm.busy).onClick(() => { this.vm.beginOfficialAdmission(); })
          Button(localized($r('app.string.ui_scan_to_connect'))).width('100%')
            .buttonStyle(ButtonStyleMode.NORMAL).constraintSize({ minHeight: 48 })
            .enabled(!this.vm.busy).onClick(() => { this.scanService(); })
          Button(localized($r('app.string.ui_manual_connection'))).buttonStyle(ButtonStyleMode.TEXTUAL)
            .enabled(!this.vm.busy).onClick(() => { this.scanned = ''; this.page = 'service'; })
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 480, minHeight: this.welcomeHeight })
        .padding(24).justifyContent(FlexAlign.SpaceAround)
    }.width('100%').height('100%').backgroundColor($r('app.color.welcome'))
      .onAreaChange((_oldArea: Area, area: Area) => { this.welcomeHeight = Number(area.height); })
  }

  build() {
    WithTheme({ theme: { colors: {
      brand: $r('app.color.accent'), alert: $r('app.color.error'), confirm: $r('app.color.accent'),
      fontPrimary: $r('app.color.ink'), fontSecondary: $r('app.color.muted'), fontEmphasize: $r('app.color.accent'),
      fontOnPrimary: $r('app.color.on_accent'), iconOnPrimary: $r('app.color.on_accent'),
      iconEmphasize: $r('app.color.accent'), backgroundPrimary: $r('app.color.paper'),
      backgroundSecondary: $r('app.color.panel'), compBackgroundPrimary: $r('app.color.panel'),
      compBackgroundSecondary: $r('app.color.surface_low'), compEmphasizeSecondary: $r('app.color.tonal'),
      compBackgroundEmphasize: $r('app.color.accent'), interactiveFocus: $r('app.color.accent')
    } } }) {
      Stack(){
      Column().width('100%').height('100%').backgroundColor(this.isWelcome() ? $r('app.color.welcome') : $r('app.color.paper'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      Column(){
      if(this.vm.restoring || this.vm.restoreFailure){
        Column({space:12}){
          Text(localized($r('app.string.ui_my_albums'))).fontSize(24).fontWeight(FontWeight.Bold)
          if(this.vm.restoring){LoadingProgress().width(32).height(32)}else{
            Text(this.vm.restoreFailure)
            Button(localized($r('app.string.ui_reload'))).onClick(()=>{this.vm.restore();})
            Button(localized($r('app.string.ui_switch_album_service'))).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(()=>{this.vm.disconnect();})
          }
        }.justifyContent(FlexAlign.Center).height('100%').width('100%').backgroundColor($r('app.color.paper'))
      }else if(this.vm.page==='official-admit'){
        DeviceAdmissionView({ vm: this.vm, exit: () => { this.onBackPress(); } })
      }else if(this.vm.instance && (this.vm.page==='items'||(this.vm.isPanel()&&!this.vm.homeBehind()))){
        AlbumView({vm:this.vm,openMedia:this.openMemberMedia,closeMedia:this.closeMemberMedia})
          .accessibilityLevel(this.memberMedia?'no-hide-descendants':'auto')
      }
      else if(this.vm.instance && this.vm.homeBehind() && !this.sampleFromHome){
        Column(){
        if (this.pendingInvitation && this.vm.page==="albums" && !this.sampleFromHome) {
          Row() {
            Button(localized($r('app.string.ui_open_received_album_invitation'))).enabled(!this.vm.busy).onClick(()=>{this.openPendingInvitation();})
            Button(localized($r('app.string.ui_ignore'))).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(()=>{this.pendingInvitation="";})
          }.width("100%")
        }
          AlbumHomeView({vm:this.vm}).layoutWeight(1)
        }.width("100%").height("100%")
      }
      else if (this.isWelcome()) { this.welcomePage() }
      else {this.albumPage()}
      if(this.vm.page==='join' && this.vm.invitation){AlbumInvitationPrompt({vm:this.vm})}
      }.height('100%').width('100%').backgroundColor($r('app.color.paper'))
        .bindSheet(this.vm.isPanel() && !(this.vm.page==='join' && this.vm.invitation),this.panel(),{height:this.vm.page==='admit' ? '55%' : this.vm.page==='share' ? '75%' : SheetSize.LARGE,dragBar:true,title:this.systemTitle(),showClose:this.vm.page==='share',backgroundColor:$r('app.color.paper'),
          onWillDismiss:(a:DismissSheetAction)=>{if(this.vm.confirmingAction !== null){this.vm.cancelAction();}else if(!this.vm.busy){this.vm.closePanel();a.dismiss();}}})
      }.width('100%').height('100%')
        .bindContentCover(this.memberMedia!==null || this.sampleMediaOpen, this.mediaFullScreen(), {
          modalTransition: ModalTransition.NONE, backgroundColor: Color.Black, enableSafeArea: true,
          onWillDismiss: (action: DismissContentCoverAction)=>{this.closeFullScreen();action.dismiss();}
        })
    }
  }
  private settingsPage():boolean{return ['members','storage','limits','authority','encryption'].includes(this.vm.page);}
  private systemTitle():SheetTitleOptions|undefined{
    if(this.vm.page==='share'){return {title:localized($r('app.string.ui_album_invitation_qr_code'))};}
    return undefined;
  }
  @Builder
  serviceOptions() {
    Column({ space: 12 }) {
      Text(this.vm.serviceLabel ?? localized($r('app.string.ui_album_service')))
        .fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if (this.vm.instance?.api !== official) {
        Button(localized($r('app.string.ui_manage_this_service')))
          .onClick(() => { this.vm.openServiceManagement(); })
      }
      Button(localized($r('app.string.ui_refresh_albums'))).buttonStyle(ButtonStyleMode.NORMAL)
        .onClick(() => { this.vm.closePanel(); this.vm.refresh(); })
      Button(localized($r('app.string.ui_explore_sample_album_2'))).buttonStyle(ButtonStyleMode.NORMAL)
        .onClick(() => { this.vm.closePanel(); this.sampleFromHome = true; this.page = 'album'; })
      Button(localized($r('app.string.ui_switch_album_service'))).buttonStyle(ButtonStyleMode.TEXTUAL)
        .onClick(() => {
          this.getUIContext().showAlertDialog({
            title: localized($r('app.string.ui_switch_album_service_2')),
            message: localized($r('app.string.ui_return_to_the_service_selection_screen')),
            primaryButton: { value: localized($r('app.string.ui_cancel')), action: () => {} },
            secondaryButton: { value: localized($r('app.string.ui_switch')), action: () => {
              this.page = 'home'; this.vm.disconnect();
            } }
          });
        })
      if (this.vm.instance?.auth !== 'device') {
        Button(localized($r('app.string.ui_sign_out_of_this_service'))).buttonStyle(ButtonStyleMode.TEXTUAL)
          .onClick(() => { this.vm.signOut(); })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).enabled(!this.vm.busy)
  }
  @Builder
  panel(){
    Column(){
      if(!this.settingsPage() && this.vm.page!=='share' && this.vm.page!=='service-management'){Row(){
        Blank().layoutWeight(1)
        Button(this.vm.page==='create'||this.vm.page==='join'||this.vm.page==='admit'?localized($r('app.string.ui_cancel')):localized($r('app.string.ui_done_2'))).buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.vm.busy).onClick(()=>{this.vm.closePanel();})
      }.height(52).width('100%')}
      if(this.settingsPage()){
        SettingsNavigation({vm:this.vm,page:this.vm.page}).layoutWeight(1)
      }else if(this.vm.page==='service-management'){
        AlbumInstanceView({vm:this.vm}).layoutWeight(1)
      }else{Scroll(){
        Column({space:12}){
          if(this.vm.page==='service-options'){this.serviceOptions()}
          else if(this.vm.page==='create'){AlbumCreationSettings({vm:this.vm})}
          else if(this.vm.page==='admit'){AlbumAccountLoginView({vm:this.vm})}
          else if(this.vm.page==="encryption"){AlbumEncryptionView({vm:this.vm})}
          else if(this.vm.page==='join'||this.vm.page==='share'||this.vm.page==='members'){AlbumInvitationView({vm:this.vm})}
          if(this.vm.busy){LoadingProgress().height(30).width(30)}
          if(this.vm.notice){Text(this.vm.notice)}
        }.width('100%').alignItems(HorizontalAlign.Start).padding({bottom:24})
      }.layoutWeight(1).align(Alignment.Top)}
    }.backgroundColor($r('app.color.paper')).id('albumNativeSheet').width('100%').height('100%').padding({left:this.vm.page==='members'?4:18,right:this.vm.page==='members'?4:18})
  }
  @Builder
  albumPage() {
    Scroll() {
      Column({ space: 14 }) {
        if ((this.page!=='home' || this.vm.instance) && !this.vm.homeBehind() && !this.vm.isPanel() || this.sampleFromHome) {
          AlbumAction({glyph:$r('sys.symbol.chevron_left'),label:this.vm.instance && !this.sampleFromHome ? (this.vm.page==='authority'?localized($r('app.string.ui_cancel')):this.vm.page==='storage'||this.vm.page==='limits'?localized($r('app.string.ui_back_to_album_settings')):this.vm.page==='share'||this.vm.page==='members'?localized($r('app.string.ui_back_to_album')):this.vm.page==='items'||this.vm.page==='join'||this.vm.page==='create'?localized($r('app.string.ui_back_to_member_albums')):localized($r('app.string.ui_leave_this_service'))) : localized($r('app.string.ui_back_to_home')),active:!this.vm.busy&&!this.vm.running,action:()=>{this.onBackPress();}})
        }
        if (!this.sampleFromHome && this.vm.instance && ["login","password"].includes(this.vm.page)) {
          Button(localized($r('app.string.ui_explore_sample_album'))).onClick(()=>{this.sampleFromHome=true;this.page='album';})
          if(this.vm.page==="password"){NASPasswordView({vm:this.vm})}else{AlbumAccountLoginView({vm:this.vm})}
          if(this.vm.busy){LoadingProgress().width(30).height(30)}
          if(this.vm.notice){Text(this.vm.notice).fontColor($r("app.color.error"))}
        } else if (this.page === 'album') {
          Text(localized($r('app.string.ui_weekend_postcards_2'))).fontSize(32).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Text(localized($r('app.string.ui_weekend_postcards_3_photos_and_1_short_film'))).fontColor($r('app.color.ink'))
          Row({space:12}){
            if(this.sampleSelecting){
              Button(localized($r('app.string.ui_finish_selection_2'))).enabled(!this.sampleSaving)
                .onClick(()=>{this.sampleSelecting=false;this.sampleSelection=[];this.sampleStatus='';})
            }else{
              AlbumAction({glyph:$r('sys.symbol.checkmark_circle'),label:localized($r('app.string.ui_select')),active:!this.sampleSaving,
                action:()=>{this.sampleSelecting=true;this.sampleSelection=[];this.sampleStatus='';}})
            }
            if(this.sampleSelecting){
              Button(this.sampleSelection.length===cards.length?localized($r('app.string.ui_deselect_all')):localized($r('app.string.ui_select_all'))).enabled(!this.sampleSaving)
                .onClick(()=>{this.sampleSelection=this.sampleSelection.length===cards.length?[]:cards.map((_card,index)=>index);})
              if(this.sampleSelection.length && !this.sampleSaving){
                SaveButton().onClick((_event:ClickEvent,result:SaveButtonOnClickResult)=>{
                  if(result===SaveButtonOnClickResult.SUCCESS){this.saveSamples();}else{this.sampleStatus=localized($r('app.string.ui_permission_to_save_to_the_system_gallery_was_not_granted'));}
                })
              }
            }
          }
          if(this.sampleSelecting){Text(localized($r('app.string.ui_selected'))+String(this.sampleSelection.length)+localized($r('app.string.ui_items')))}
          if(this.sampleSaving){LoadingProgress().width(28).height(28)}
          if(this.sampleStatus){Text(this.sampleStatus)}
          AlbumRemoteSelectionGrid({ selecting:this.sampleSelecting,selected:this.sampleSelection,
            open: (n: number) => {
              if(this.sampleSaving){return;}
              if(this.sampleSelecting){
                this.sampleSelection=this.sampleSelection.includes(n)?this.sampleSelection.filter((index:number)=>index!==n):this.sampleSelection.concat(n);
              }else{this.index=n;this.sampleMediaOpen=true;}
            } })
        } else {
          AlbumServerSettingsView({ scanned:this.scanned,accept:(s: Instance)=>{ if(s.api===official){this.vm.beginOfficialAdmission();}else{this.vm.connect(s);} } })
        }
      }.padding(22).width('100%').constraintSize({ maxWidth: 540 }).alignItems(HorizontalAlign.Start)
    }.align(Alignment.Top).width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}


@Component
struct SettingsNavigation {
  @ObjectLink vm: AlbumLibrary;
  @Prop @Watch('syncPath') page: string;
  private paths: NavPathStack = new NavPathStack();

  aboutToAppear(): void { this.syncPath(); }
  private syncPath(): void {
    const current = this.paths.getAllPathName();
    if (this.page === 'members') {
      if (current.length) { this.paths.clear(); }
    } else if (current[current.length - 1] !== this.page) {
      this.paths.pushPath({name: this.page});
    }
  }

  private titleFor(name: string): string {
    if (name === 'storage') { return localized($r('app.string.ui_storage_and_uploads')); }
    if (name === 'encryption') { return localized($r('app.string.ui_end_to_end_encryption')); }
    if (this.vm.operation === 'offer') { return localized($r('app.string.ui_invite_to_take_ownership')); }
    if (this.vm.operation === 'accept') { return localized($r('app.string.ui_accept_ownership')); }
    if (this.vm.operation === 'delegate') { return localized($r('app.string.ui_make_co_manager')); }
    return this.vm.operation === 'verify' ? localized($r('app.string.ui_verify_administrator_identity')) : localized($r('app.string.ui_remove_co_manager_role'));
  }

  @Builder
  destination(name: string) {
    if (name === 'limits') {
      AlbumDownloadSettingsView({vm:this.vm})
    } else {
      NavDestination() {
        Scroll() {
          Column({space:12}) {
            if (name === 'storage') { AlbumStorageView({vm:this.vm}) }
            else if (name === 'encryption') { AlbumEncryptionView({vm:this.vm}) }
            else { AlbumAuthorityView({vm:this.vm}) }
            if (this.vm.busy) { LoadingProgress().height(30).width(30) }
            if (this.vm.notice) { Text(this.vm.notice) }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.align(Alignment.Top).width('100%').height('100%')
      }.title(this.titleFor(name))
        .backgroundColor($r('app.color.paper'))
        .onBackPressed(() => { if (!this.vm.busy) { this.vm.back(); } return true; })
    }
  }

  @Builder
  closeAction() {
    Button(localized($r('app.string.ui_close'))).height(56).buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.vm.busy)
      .onClick(() => { this.vm.closePanel(); })
  }

  build() {
    Navigation(this.paths) {
      AlbumMembersView({vm:this.vm})
    }.navDestination(this.destination).mode(NavigationMode.Stack)
      .title(localized($r('app.string.ui_album_settings_2'))).titleMode(NavigationTitleMode.Mini).hideBackButton(true).menus(this.closeAction)
      .width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}
