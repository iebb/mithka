
import { FlutterAbility, FlutterEngine, PlatformPlugin } from '@ohos/flutter_ohos';
import MithkaAccountBackupPlugin from '../mithka/MithkaAccountBackupPlugin';
import { MithkaPlatformCallback } from '../mithka/MithkaPaste';
import MithkaMediaPlugin from '../mithka/MithkaMediaPlugin';
import MithkaProxyNetworkPlugin from '../mithka/MithkaProxyNetworkPlugin';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';

export default class EntryAbility extends FlutterAbility {
  providePlatformPlugin(engine: FlutterEngine): PlatformPlugin | undefined {
    const plugin = super.providePlatformPlugin(engine);
    if (!plugin) return undefined;
    const callback = new MithkaPlatformCallback();
    callback.platformChannel = plugin.callback.platformChannel;
    callback.context = this.context;
    callback.applicationContext = this.context.getApplicationContext();
    callback.platform = plugin;
    callback.platformPluginDelegate = this;
    plugin.callback = callback;
    callback.platformChannel?.setPlatformMessageHandler(callback);
    return plugin;
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    flutterEngine.getPlugins()?.add(new MithkaAccountBackupPlugin())
    // App-owned bridge for pickers, capture, recording and the microphone
    // permission; see lib/platform/ohos_media_bridge.dart.
    flutterEngine.getPlugins()?.add(new MithkaMediaPlugin())
    // Proxy network bridge for auto proxy by network condition.
    flutterEngine.getPlugins()?.add(new MithkaProxyNetworkPlugin())
  }
}
