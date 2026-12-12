import { localized } from '../L10n';
import { common } from '@kit.AbilityKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { normalizeShortCode, validShortCode } from './AlbumAccountService';
import { AlbumLibrary } from '../Albums/AlbumLibrary';

@Component
export struct DeviceAdmissionView {
  @ObjectLink vm: AlbumLibrary;
  exit: () => void = () => {};

  @State private code: string = '';
  @State private selectionStart: number = 0;
  private selectionEnd: number = 0;
  @State private focused:boolean=false;
  @State private fieldWidth:number=275;
  private editor: TextInputController = new TextInputController();
  private paths: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.paths.pushPath({ name: 'official-invite' }, false);
  }

  private canJoin(): boolean {
    return !this.vm.busy && validShortCode(this.code);
  }

  private paste(value: string, event: PasteEvent): void {
    const insertion = normalizeShortCode(value);
    const start = Math.min(this.selectionStart, this.selectionEnd);
    const end = Math.max(this.selectionStart, this.selectionEnd);
    const proposed = this.code.slice(0, start) + insertion + this.code.slice(end);
    if (!insertion || proposed.length > 5 || !/^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]+$/.test(proposed)) {
      event.preventDefault?.();
      return;
    }
    if (insertion !== value) {
      event.preventDefault?.();
      this.code = proposed;
      const caret = start + insertion.length;
      setTimeout(() => { this.editor.caretPosition(caret); }, 0);
    }
  }

  private alert(message: string): void {
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.ui_twelve')), message: message, confirm: { value: localized($r('app.string.ui_ok')), action: () => {} }
    });
  }

  private async proceed(code?: string): Promise<void> {
    if (this.vm.busy || (code !== undefined && !this.canJoin())) { return; }
    const message = await this.vm.connectOfficial(code);
    if (message && this.vm.page === 'official-admit') { this.alert(message); }
  }

  private deviceOptions(): MenuElement[] {
    const options: MenuElement[] = [];
    if (!this.vm.officialCodeRequired) {
      options.push({ value: localized($r('app.string.ui_use_existing_access')), action: () => { this.proceed(); } });
    }
    options.push({ value: localized($r('app.string.ui_scan_device_invitation_code')), action: () => { this.scanAdmission(); } });
    return options;
  }

  private async scanAdmission(): Promise<void> {
    try {
      const result = await scanBarcode.startScanForResult(this.getUIContext().getHostContext() as common.UIAbilityContext,
        { scanTypes: [scanCore.ScanType.QR_CODE], enableAlbum: true });
      if (this.vm.page !== 'official-admit') { return; }
      const code = normalizeShortCode(result.originalValue);
      if (!validShortCode(code)) {
        this.alert(localized($r('app.string.ui_this_qr_code_does_not_contain_a_valid_five_character')));
        return;
      }
      this.code = code;
    } catch {
      if (this.vm.page === 'official-admit') { this.alert(localized($r('app.string.ui_no_device_invitation_code_found_enter_it_manually'))); }
    }
  }

  @Builder
  navigationActions() {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(22)
          .fontColor([$r('app.color.ink')]).accessibilityLevel('no')
      }.width(48).height(48).backgroundColor(Color.Transparent)
        .accessibilityText(localized($r('app.string.ui_device_options'))).id('officialDeviceOptions')
        .enabled(!this.vm.busy).bindMenu(this.deviceOptions())
      Button(localized($r('app.string.ui_join'))).id('redeemOfficial').buttonStyle(ButtonStyleMode.TEXTUAL)
        .constraintSize({ minHeight: 48 }).enabled(this.canJoin())
        .onClick(() => { this.proceed(this.code); })
    }
  }

  @Builder
  admissionPage() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          Stack() {
            Row({space:6}) {
              ForEach([0,1,2,3,4], (index:number) => {
                Text(this.code.charAt(index)).fontSize(26).fontFamily('monospace').fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink')).textAlign(TextAlign.Center).layoutWeight(1).height(56)
                  .backgroundColor($r('app.color.panel')).borderRadius(12)
                  .border({width:this.focused && Math.min(4,this.selectionStart)===index?2:1,
                    color:this.focused && Math.min(4,this.selectionStart)===index?$r('app.color.accent'):$r('app.color.muted')})
              })
            }.width('100%').accessibilityLevel('no-hide-descendants')
          TextInput({ text: this.code, controller: this.editor })
            .id('shortDeviceInvite').width('100%').height('auto').constraintSize({ minHeight: 56 })
            .fontSize(24).fontFamily('monospace').fontColor(Color.Transparent).caretColor(Color.Transparent).letterSpacing(Math.max(0,(this.fieldWidth+6)/5-14.5)).padding({left:Math.max(0,(this.fieldWidth-24)/10-7.25),right:0})
            .onFocus(()=>{this.focused=true;}).onBlur(()=>{this.focused=false;})
            .backgroundColor(Color.Transparent).placeholderColor($r('app.color.muted'))
            .enableAutoFill(false).enablePreviewText(false).enabled(!this.vm.busy)
            .inputFilter('[23456789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz]')
            .maxLength(5).enterKeyType(EnterKeyType.Go)
            .accessibilityText(localized($r('app.string.ui_official_invitation_code'))).accessibilityDescription(localized($r('app.string.ui_five_characters')))
            .onTextSelectionChange((start: number, end: number) => {
              this.selectionStart = start;
              this.selectionEnd = end;
            })
            .onPaste((value: string, event: PasteEvent) => { this.paste(value, event); })
            .onChange((value: string) => { this.code = normalizeShortCode(value); })
            .onSubmit(() => { this.proceed(this.code); })
          }.width('100%').constraintSize({maxWidth:275})
            .onAreaChange((_old:Area,area:Area)=>{this.fieldWidth=Number(area.width);})
          Text(localized($r('app.string.ui_enter_the_five_character_code_from_the_issuer')))
            .fontSize(16).fontColor($r('app.color.muted'))
          if (this.vm.busy) {
            Row({ space: 8 }) {
              LoadingProgress().width(24).height(24)
              Text(localized($r('app.string.ui_verifying_2'))).fontColor($r('app.color.muted'))
            }
          }
        }.width('100%').constraintSize({ maxWidth: 480 }).padding(20).alignItems(HorizontalAlign.Center)
      }.width('100%').height('100%').align(Alignment.Center)
    }.title(localized($r('app.string.ui_official_invitation_code')), { backgroundColor: $r('app.color.paper') })
      .menus(this.navigationActions)
      .backgroundColor($r('app.color.paper'))
      .onBackPressed(() => { this.exit(); return true; })

  }

  build() {
    Navigation(this.paths) {}
      .mode(NavigationMode.Stack)
      .navDestination(this.admissionPage)
      .width('100%').height('100%')
  }
}
