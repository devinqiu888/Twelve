import { setLocalizationResources } from './L10n';
import { json } from './CloudStorage/TwelveAPI';
import { official } from './Servers/AlbumServer';
import { deviceInfo } from '@kit.BasicServicesKit';
import { UIAbility, Want, bundleManager } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

interface IconPolicy { icon: string; }

export default class TwelveApp extends UIAbility {
  private activation: number = 0;

  onForeground(): void {
    const activation = ++this.activation;
    if (deviceInfo.apiAvailable?.('26.0.0')) {
      this.refreshOfficialIcon(activation);
    }
  }

  onBackground(): void { this.activation++; }

  private async refreshOfficialIcon(activation: number): Promise<void> {
    try {
      const policy = await json<IconPolicy>(official + '/app-icon');
      const icons = await bundleManager.getAlternateIcons();
      const current = icons.find(icon => icon.enabled)?.iconName ?? '';
      const target = policy.icon === 'cat' ? '' : policy.icon;
      if (policy.icon !== 'cat' && !icons.some(icon => icon.iconName === target)) { return; }
      if (activation === this.activation && current !== target) {
        await bundleManager.setAlternateIcon(target);
      }
    } catch {
      // Keep the current icon offline and retry on the next foreground transition.
    }
  }

  private receive(want: Want): void {
    const uri = want.uri ?? "";
    if (uri.startsWith("friendalbum://join?") || uri.startsWith("https://twelve.example.com/a/")) {
      AppStorage.setOrCreate("pendingAlbumInvitation", uri);
    }
  }

  onCreate(want: Want): void {
    setLocalizationResources(this.context.resourceManager);
    this.receive(want);
  }

  onNewWant(want: Want): void { this.receive(want); }

  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('App/Servers/AlbumStartView');
  }
}
