import Cocoa
import FlutterMacOS

final class DesktopDownloadFolderPlugin: NSObject, FlutterPlugin {
  private static let key = "desktopDownloadFolder.v1"
  private var grants: [String: [URL]] = [:]

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "mithka/desktop_download_folder", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(DesktopDownloadFolderPlugin(), channel: channel)
  }

  deinit {
    for urls in grants.values {
      for url in urls { url.stopAccessingSecurityScopedResource() }
    }
  }

  private func store(_ url: URL) throws {
    let data = try url.bookmarkData(
      options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    UserDefaults.standard.set(data, forKey: Self.key)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "replacementDirectory":
        // A Save panel grants the file, not arbitrary siblings. Ask macOS
        // for writable staging on the same volume as the chosen file.
        guard let path = call.arguments as? String, !path.isEmpty else {
          throw CocoaError(.fileWriteInvalidFileName)
        }
        let directory = try FileManager.default.url(
          for: .itemReplacementDirectory, in: .userDomainMask,
          appropriateFor: URL(fileURLWithPath: path), create: true)
        result(directory.path)
      case "pick":
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
          result(nil)
          return
        }
        try store(url)
        result(url.path)
      case "selected", "startAccess":
        guard let data = UserDefaults.standard.data(forKey: Self.key) else {
          result(nil)
          return
        }
        var stale = false
        let url = try URL(
          resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
          bookmarkDataIsStale: &stale)
        guard url.startAccessingSecurityScopedResource() else {
          throw CocoaError(.fileReadNoPermission)
        }
        var retainAccess = false
        defer { if !retainAccess { url.stopAccessingSecurityScopedResource() } }
        if stale { try store(url) }
        if call.method == "startAccess" {
          grants[url.path, default: []].append(url)
          retainAccess = true
        }
        result(url.path)
      case "stopAccess":
        if let path = call.arguments as? String {
          grants[path]?.popLast()?.stopAccessingSecurityScopedResource()
          if grants[path]?.isEmpty == true { grants.removeValue(forKey: path) }
        }
        result(nil)
      case "reset":
        UserDefaults.standard.removeObject(forKey: Self.key)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(
        FlutterError(
          code: "download_folder_unavailable", message: error.localizedDescription, details: nil))
    }
  }
}
