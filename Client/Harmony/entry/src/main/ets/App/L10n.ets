import { resourceManager } from '@kit.LocalizationKit';

let resources: resourceManager.ResourceManager;

export function setLocalizationResources(manager: resourceManager.ResourceManager): void {
  resources = manager;
}

export function localized(resource: Resource, ...args: string[]): string {
  return resources.getStringSync(resource.id, ...args);
}
