//
//  ProxyNetworkBridge.swift
//
//  Native side of `mithka/proxy_network` on iOS: reports the active bearer
//  (VPN / cellular / Wi-Fi) and whether the device currently has internet, so
//  Dart can disable/restore the enabled custom proxy when the user's selected
//  network conditions match.
//
//  Registered in AppDelegate.didInitializeImplicitFlutterEngine alongside
//  WebProxyBridge. Added to the pbxproj in the same four places as
//  MediaDropBridge.swift.

import Flutter
import Network

@MainActor
final class ProxyNetworkBridge: NSObject {
  private let channel: FlutterMethodChannel
  private var monitor: NWPathMonitor?
  private let queue = DispatchQueue(label: "ad.neko.mithka.proxy_network")
  private var startGeneration = 0
  private var running = false
  private var lastKey: String? = nil

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "mithka/proxy_network", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call: call, result: result)
    }
  }

  deinit {
    stop()
    channel.setMethodCallHandler(nil)
  }

  private func handle(call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "start":
      start()
      result(currentSnapshot().toDictionary())
    case "getCurrent":
      result(currentSnapshot().toDictionary())
    case "stop":
      stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start() {
    if running { return }
    // NWPathMonitor cannot be restarted after cancel: create a fresh monitor
    // each time a condition turns monitoring back on.
    startGeneration += 1
    let generation = startGeneration
    let nextMonitor = NWPathMonitor()
    monitor = nextMonitor
    nextMonitor.pathUpdateHandler = { [weak self] path in
      DispatchQueue.main.async { [weak self] in
        self?.applyPath(path, generation: generation)
      }
    }
    nextMonitor.start(queue: queue)
    running = true
  }

  private func stop() {
    startGeneration += 1
    if running {
      monitor?.cancel()
      monitor = nil
      running = false
    }
  }

  private func applyPath(_ path: NWPath, generation: Int) {
    guard running, generation == startGeneration else { return }
    let snapshot = currentSnapshot(from: path)
    let key = snapshot.description
    guard key != lastKey else { return }
    lastKey = key
    channel.invokeMethod("onNetworkChanged", arguments: snapshot.toDictionary())
  }

  private func currentSnapshot(from path: NWPath? = nil) -> ProxySnapshot {
    let p = path ?? currentPath()
    let vpn = p.availableInterfaces.contains { iface in
      let name = iface.name.lowercased()
      return name.hasPrefix("utun") || name.hasPrefix("ipsec") ||
          name.hasPrefix("ppp") || name.hasPrefix("tun") || name.hasPrefix("tap")
    }
    let wifi = p.usesInterfaceType(.wifi)
    let cellular = p.usesInterfaceType(.cellular)
    let hasNetwork = p.status == .satisfied || vpn || wifi || cellular
    return ProxySnapshot(vpn: vpn, cellular: cellular, wifi: wifi, hasNetwork: hasNetwork)
  }

  /// Best-effort active path when no NWPathMonitor update has arrived yet.
  private func currentPath() -> NWPath {
    return NWPathMonitor().currentPath
  }
}

private struct ProxySnapshot {
  let vpn: Bool
  let cellular: Bool
  let wifi: Bool
  let hasNetwork: Bool

  func toDictionary() -> [String: Any] {
    return [
      "vpn": vpn,
      "cellular": cellular,
      "wifi": wifi,
      "hasNetwork": hasNetwork,
    ]
  }

  var description: String {
    return "\(vpn)|\(cellular)|\(wifi)|\(hasNetwork)"
  }
}
