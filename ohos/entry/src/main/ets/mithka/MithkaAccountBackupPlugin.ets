import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';

// Keep the session and all display information inside the encrypted SECRET.
// The unencrypted label scopes enumeration and deletion to this feature.
export default class MithkaAccountBackupPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private readonly label = new util.TextEncoder().encodeInto('mithka.account.local.v1');

  getUniqueClassName(): string {
    return 'MithkaAccountBackupPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'mithka/account_backup');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.handle(call).then((value: Object | null) => result.success(value))
      .catch(() => result.error('account_backup', 'Device backup unavailable', null));
  }

  private scope(): asset.AssetMap {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.DATA_LABEL_NORMAL_1, this.label);
    return query;
  }

  private async query(filter: asset.AssetMap): Promise<asset.AssetMap[]> {
    try {
      return await asset.query(filter);
    } catch (error) {
      if ((error as BusinessError).code === asset.ErrorCode.NOT_FOUND) return [];
      throw error as Error;
    }
  }

  private async readSessions(): Promise<Uint8Array[]> {
    const filter = this.scope();
    filter.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
    const records = await this.query(filter);
    const sessions: Uint8Array[] = [];
    // Asset Store returns plaintext for one alias at a time.
    for (const record of records) {
      const alias = record.get(asset.Tag.ALIAS);
      if (!(alias instanceof Uint8Array)) continue;
      const request = this.scope();
      request.set(asset.Tag.ALIAS, alias);
      request.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      request.set(asset.Tag.RETURN_LIMIT, 1);
      const rows = await this.query(request);
      if (rows.length === 0) continue;
      const data = rows[0].get(asset.Tag.SECRET);
      if (data instanceof Uint8Array) sessions.push(data);
    }
    return sessions;
  }

  private async handle(call: MethodCall): Promise<Object | null> {
    if (call.method === 'isSupported') return false;
    if (call.method === 'isLocalStorageSupported') {
      if (!canIUse('SystemCapability.Security.Asset')) return false;
      const probe = this.scope();
      probe.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
      probe.set(asset.Tag.RETURN_LIMIT, 1);
      await this.query(probe);
      return true;
    }
    if ((call.argument('storage') as string) !== 'local') throw new Error('Local backups only');
    if (call.method === 'getAllSessions') return this.readSessions();
    const attributes = this.scope();
    if (call.method !== 'deleteAllSessions') {
      const id = call.argument('id') as string;
      if (!/^[0-9a-f]{64}$/.test(id)) throw new Error('Invalid backup alias');
      attributes.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('mithka.account.' + id));
    }
    if (call.method === 'saveSession') {
      const data = call.argument('data') as Uint8Array;
      if (!(data instanceof Uint8Array) || data.length === 0 || data.length > 1024) {
        throw new Error('Invalid backup');
      }
      attributes.set(asset.Tag.SECRET, data);
      attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
      attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
      // Use the non-persistent default so uninstall also erases the backup.
      attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      await asset.add(attributes);
      return null;
    }
    if (call.method === 'deleteSession' || call.method === 'deleteAllSessions') {
      try {
        await asset.remove(attributes);
      } catch (error) {
        if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error;
      }
      return null;
    }
    throw new Error('Unknown backup operation');
  }
}
