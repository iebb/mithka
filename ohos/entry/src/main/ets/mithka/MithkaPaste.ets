import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { MethodResult } from '@ohos/flutter_ohos';
import { PlatformPluginCallback } from '@ohos/flutter_ohos/src/main/ets/plugin/PlatformPlugin';

type PasteValue = string | Uint8Array | null;
type FinishPaste = (value: PasteValue) => void;

// Each ability owns its dialog. Never share a result between fields or windows.
export class MithkaPaste {
  private static hosts: Map<common.UIAbilityContext, MithkaPaste> = new Map<common.UIAbilityContext, MithkaPaste>();
  private pending: FinishPaste | null = null;
  private reading = false;
  private allowImage = false;
  private show: () => void;
  private hide: () => void;

  constructor(show: () => void, hide: () => void) {
    this.show = show;
    this.hide = hide;
  }

  attach(context: common.UIAbilityContext): void {
    MithkaPaste.hosts.set(context, this);
  }

  detach(context: common.UIAbilityContext): void {
    this.cancel();
    if (MithkaPaste.hosts.get(context) === this) MithkaPaste.hosts.delete(context);
  }

  static request(context: common.UIAbilityContext, allowImage: boolean): Promise<PasteValue> {
    const host = MithkaPaste.hosts.get(context);
    if (!host || host.pending) return Promise.resolve(null);
    return new Promise<PasteValue>((resolve) => {
      host.pending = resolve;
      host.allowImage = allowImage;
      try {
        host.show();
      } catch (_) {
        host.cancel();
      }
    });
  }

  cancel(): void {
    const finish = this.pending;
    this.pending = null;
    this.reading = false;
    if (finish) finish(null);
  }

  // Called synchronously from the security component's successful click only.
  async confirm(): Promise<void> {
    const finish = this.pending;
    if (!finish || this.reading) return;
    this.reading = true;
    let value: PasteValue = null;
    try {
      value = await this.read(this.allowImage);
    } catch (_) {
      // Expired permission and unsupported clipboard formats leave the draft intact.
    }
    if (finish !== this.pending) return;
    this.pending = null;
    this.reading = false;
    finish(value);
    this.hide();
  }

  private async read(allowImage: boolean): Promise<PasteValue> {
    const data = await pasteboard.getSystemPasteboard().getData();
    const text = data.getPrimaryText();
    if (text) return text;
    const html = data.getPrimaryHtml();
    if (html) return (await StyledString.fromHtml(html)).getString();
    if (!allowImage) return null;
    const bitmap = data.getPrimaryPixelMap();
    if (!bitmap) return null;
    const packer = image.createImagePacker();
    try {
      const options: image.PackingOption = { format: 'image/png', quality: 100 };
      return new Uint8Array(await packer.packToData(bitmap, options));
    } finally {
      await packer.release();
      await bitmap.release();
    }
  }
}

// Flutter's standard text fields use flutter/platform, including login and
// account import. Keep the embedding's other platform and copy operations.
export class MithkaPlatformCallback extends PlatformPluginCallback {
  getClipboardData(result: MethodResult): void {
    const context = this.uiAbilityContext;
    if (!context) {
      result.success(null);
      return;
    }
    MithkaPaste.request(context, false).then((value: PasteValue) => {
      if (typeof value !== 'string') {
        result.success(null);
        return;
      }
      const response = new Map<string, string>();
      response.set('text', value);
      result.success(response);
    });
  }
}
