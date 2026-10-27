/**
 * Localized strings for code outside build(), where $r() cannot be shown
 * directly. EntryAbility sets the resource manager on create.
 */
import { resourceManager } from '@kit.LocalizationKit';

let manager: resourceManager.ResourceManager | null = null;

export function initStrings(resources: resourceManager.ResourceManager): void {
  manager = resources;
}

/** The string for a $r('app.string.…') resource in the device language. */
export function str(resource: Resource): string {
  return manager !== null ? manager.getStringSync(resource.id) : '';
}
