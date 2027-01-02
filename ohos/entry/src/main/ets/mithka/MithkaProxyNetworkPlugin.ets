//
//  MithkaProxyNetworkPlugin.ets
//
//  Native side of `mithka/proxy_network` on HarmonyOS: reports the active
//  bearer (VPN / cellular / Wi-Fi) and whether the device currently has
//  internet, so Dart can disable/restore the enabled custom proxy when the
//  user's selected network conditions match.
//
//  Registered in EntryAbility.configureFlutterEngine alongside
//  MithkaMediaPlugin. module.json5 declares ohos.permission.GET_NETWORK_INFO.

import { FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { connection } from '@kit.NetworkKit';
import { HashMap } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

export default class MithkaProxyNetworkPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private netCon: connection.NetConnection | null = null;
  private vpnCon: connection.NetConnection | null = null;
  private lastKey: string = '';

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'mithka/proxy_network');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.stopMonitoring();
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'start':
        this.startMonitoring();
        result.success(this.currentSnapshot().toMap());
        break;
      case 'getCurrent':
        result.success(this.currentSnapshot().toMap());
        break;
      case 'stop':
        this.stopMonitoring();
        result.success(null);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  private startMonitoring(): void {
    if (this.netCon) return;
    // Default network changes (Wi-Fi / cellular / VPN coming and going).
    this.netCon = connection.createNetConnection();
    this.netCon.on('netAvailable', () => this.publish());
    this.netCon.on('netCapabilitiesChange', () => this.publish());
    this.netCon.on('netLost', () => this.publish());
    this.netCon.on('netUnavailable', () => this.publish());
    try {
      this.netCon.register((error: BusinessError) => {
        if (error) console.error('proxy_network register failed: ' + error.message);
      });
    } catch (e) {
      console.error('proxy_network register exception: ' + e);
    }
    // VPN-specific bearer: default net may stay cellular/Wi-Fi while a VPN is
    // active, so watch VPN-capable networks separately.
    this.vpnCon = connection.createNetConnection({ netCapabilities: { bearerTypes: [connection.NetBearType.BEARER_VPN] } });
    this.vpnCon.on('netAvailable', () => this.publish());
    this.vpnCon.on('netCapabilitiesChange', () => this.publish());
    this.vpnCon.on('netLost', () => this.publish());
    try {
      this.vpnCon.register((error: BusinessError) => {
        if (error) console.error('proxy_network vpn register failed: ' + error.message);
      });
    } catch (e) {
      console.error('proxy_network vpn register exception: ' + e);
    }
    this.publish();
  }

  private stopMonitoring(): void {
    try {
      this.netCon?.unregister();
    } catch (_) { /* best effort */ }
    try {
      this.vpnCon?.unregister();
    } catch (_) { /* best effort */ }
    this.netCon = null;
    this.vpnCon = null;
    this.lastKey = '';
  }

  private publish(): void {
    const snap = this.currentSnapshot();
    const key = JSON.stringify(snap);
    if (key === this.lastKey) return;
    this.lastKey = key;
    try {
      this.channel?.invokeMethod('onNetworkChanged', snap.toMap());
    } catch (_) { /* best effort */ }
  }

  private currentSnapshot(): ProxySnapshot {
    let vpn = false;
    let wifi = false;
    let cellular = false;
    let hasNetwork = false;

    try {
      const def = connection.getDefaultNetSync();
      if (def.netId !== 0) hasNetwork = true;
      const caps = connection.getNetCapabilitiesSync(def);
      for (const bearer of caps.bearerTypes) {
        if (bearer === connection.NetBearType.BEARER_WIFI) wifi = true;
        if (bearer === connection.NetBearType.BEARER_CELLULAR) cellular = true;
        if (bearer === connection.NetBearType.BEARER_VPN) vpn = true;
      }
    } catch (_) {
      // No default network; fall through to all-nets scan.
    }

    // VPN may not appear on the default net, so scan all active networks.
    try {
      const nets = connection.getAllNetsSync();
      for (const net of nets) {
        try {
          const caps = connection.getNetCapabilitiesSync(net);
          for (const bearer of caps.bearerTypes) {
            if (bearer === connection.NetBearType.BEARER_VPN) vpn = true;
            if (bearer === connection.NetBearType.BEARER_WIFI) wifi = true;
            if (bearer === connection.NetBearType.BEARER_CELLULAR) cellular = true;
          }
        } catch (_) { /* skip nets we cannot query */ }
      }
    } catch (_) { /* getAllNetsSync unavailable */ }

    hasNetwork = hasNetwork || vpn || wifi || cellular;
    return new ProxySnapshot(vpn, cellular, wifi, hasNetwork);
  }
}

class ProxySnapshot {
  constructor(
    readonly vpn: boolean,
    readonly cellular: boolean,
    readonly wifi: boolean,
    readonly hasNetwork: boolean,
  ) {}

  toMap(): HashMap<string, Object> {
    const map = new HashMap<string, Object>();
    map.set('vpn', this.vpn);
    map.set('cellular', this.cellular);
    map.set('wifi', this.wifi);
    map.set('hasNetwork', this.hasNetwork);
    return map;
  }

  toString(): string {
    return `${this.vpn}|${this.cellular}|${this.wifi}|${this.hasNetwork}`;
  }
}
