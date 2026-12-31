import AVFoundation
import Cocoa
import FlutterMacOS
import NaturalLanguage
#if compiler(>=6.2)
import Translation
#endif
import multi_window_manager

class MainFlutterWindow: NSWindow {
  private var webProxyBridge: WebProxyBridge?
  /// Native RunnerTests are application-hosted so they can exercise the real
  /// AppDelegate and primary window. Starting Flutter here would also start
  /// TDLib, whose native worker threads outlive XCTest's abrupt host teardown
  /// and can abort while C++ statics are being destroyed.
  static func isNativeTestHost(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    isXCTestLoaded: Bool = NSClassFromString("XCTestCase") != nil
  ) -> Bool {
    environment["XCTestConfigurationFilePath"] != nil || isXCTestLoaded
  }

  /// Closing or minimizing the primary window hides it in the menu bar while
  /// its Flutter engine and background services continue running.
  override func close() {
    orderOut(nil)
  }

  override func miniaturize(_ sender: Any?) {
    orderOut(sender)
  }

  override func awakeFromNib() {
    let windowFrame = self.frame
    if Self.isNativeTestHost() {
      contentViewController = NSViewController()
      setFrame(windowFrame, display: true)
      super.awakeFromNib()
      configurePrimaryWindow()
      return
    }

    let flutterViewController = FlutterViewController()
    // Bind the termination channel before attaching the controller (and before
    // Dart can start TDLib). Child engines created below never register it.
    ApplicationTerminationBridge.shared.registerPrimary(
      viewController: flutterViewController
    )
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    // Only the primary engine records app opens. Release builds include the
    // shared Apple registration, while local debug builds need no config.
    let firebase = FlutterMethodChannel(
      name: "mithka/firebase_configuration",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    firebase.setMethodCallHandler { call, result in
      guard call.method == "isAvailable" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let options = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
        .flatMap(NSDictionary.init(contentsOfFile:))
      result(options?["PROJECT_ID"] as? String == "mithka"
        && options?["BUNDLE_ID"] as? String == Bundle.main.bundleIdentifier
        && options?["GOOGLE_APP_ID"] is String)
    }
    webProxyBridge = WebProxyBridge(messenger: flutterViewController.engine.binaryMessenger)
    MacOSAppIconPlugin.register(
      with: flutterViewController.registrar(forPlugin: "MacOSAppIconPlugin")
    )
    HandoffBridge.shared.register(
      messenger: flutterViewController.engine.binaryMessenger
    )
    ApplicationMenuBridge.shared.registerPrimary(
      messenger: flutterViewController.engine.binaryMessenger
    )
    // Primary window only: a child engine never touches an account's session.
    AccountBackupPlugin.register(
      with: flutterViewController.registrar(forPlugin: "AccountBackupPlugin")
    )
    DesktopClipboardImagesPlugin.register(
      with: flutterViewController.registrar(forPlugin: "DesktopClipboardImagesPlugin")
    )
    DesktopMediaDropView.register(
      with: flutterViewController.registrar(forPlugin: "DesktopMediaDropView")
    )
    ExternalLinksPlugin.register(
      with: flutterViewController.registrar(forPlugin: "ExternalLinksPlugin")
    )
    DesktopDownloadFolderPlugin.register(
      with: flutterViewController.registrar(forPlugin: "DesktopDownloadFolderPlugin")
    )
    DesktopSystemFontsPlugin.register(
      with: flutterViewController.registrar(forPlugin: "DesktopSystemFontsPlugin")
    )
    ReducedMotionPlugin.register(
      with: flutterViewController.registrar(forPlugin: "ReducedMotionPlugin")
    )
    DesktopMediaEditorPlugin.register(
      with: flutterViewController.registrar(forPlugin: "DesktopMediaEditorPlugin")
    )
    MultiWindowManagerPlugin.RegisterGeneratedPlugins = { registry in
      RegisterGeneratedPlugins(registry: registry)
      MacOSAppIconPlugin.register(
        with: registry.registrar(forPlugin: "MacOSAppIconPlugin")
      )
      DesktopClipboardImagesPlugin.register(
        with: registry.registrar(forPlugin: "DesktopClipboardImagesPlugin")
      )
      DesktopMediaDropView.register(
        with: registry.registrar(forPlugin: "DesktopMediaDropView")
      )
      ExternalLinksPlugin.register(
        with: registry.registrar(forPlugin: "ExternalLinksPlugin")
      )
      DesktopDownloadFolderPlugin.register(
        with: registry.registrar(forPlugin: "DesktopDownloadFolderPlugin")
      )
      DesktopSystemFontsPlugin.register(
        with: registry.registrar(forPlugin: "DesktopSystemFontsPlugin")
      )
      ReducedMotionPlugin.register(
        with: registry.registrar(forPlugin: "ReducedMotionPlugin")
      )
      DesktopMediaEditorPlugin.register(
        with: registry.registrar(forPlugin: "DesktopMediaEditorPlugin")
      )
    }

    super.awakeFromNib()

    configurePrimaryWindow()
  }

  override func setFrame(_ frameRect: NSRect, display flag: Bool) {
    super.setFrame(frameRect, display: flag)
    // Resizing/zooming re-centres the buttons on the system titlebar strip.
    alignTrafficLightsWithTitleBar()
  }

  private func configurePrimaryWindow() {
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    styleMask.insert(.fullSizeContentView)
    isReleasedWhenClosed = false
    minSize = NSSize(width: 820, height: 560)
    titlebarSeparatorStyle = .none
    DispatchQueue.main.async { [weak self] in
      self?.alignTrafficLightsWithTitleBar()
    }
  }

  /// The Flutter title bar (MacosDesktopTitleBar) is 40 pt tall from the
  /// window's top edge, so the identity row sits on the 20 pt midline. The
  /// stock traffic lights centre on the shorter system titlebar strip and
  /// ride a few points above it — nudge them onto the same midline.
  func alignTrafficLightsWithTitleBar() {
    guard let close = standardWindowButton(.closeButton) else { return }
    let centerInWindow =
      close.superview?.convert(
        NSPoint(x: close.frame.midX, y: close.frame.midY),
        to: nil
      ) ?? NSPoint.zero
    let currentFromTop = frame.height - centerInWindow.y
    let delta = currentFromTop - 20
    guard abs(delta) > 0.1 else { return }
    for kind in [
      NSWindow.ButtonType.closeButton,
      .miniaturizeButton,
      .zoomButton,
    ] {
      if let button = standardWindowButton(kind) {
        button.frame.origin.y += delta
      }
    }
  }
}

/// Cuts a video before it is sent, without encoding it again.
final class DesktopMediaEditorPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "mithka/media_editor", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(DesktopMediaEditorPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "trimVideo" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let arguments = call.arguments as? [String: Any],
      let path = arguments["path"] as? String,
      let start = (arguments["startMs"] as? NSNumber)?.int64Value,
      let end = (arguments["endMs"] as? NSNumber)?.int64Value,
      start >= 0, end > start
    else {
      result(Self.failure("The video trim range is invalid"))
      return
    }
    Self.trimVideo(at: URL(fileURLWithPath: path), startMs: start, endMs: end) { outcome in
      DispatchQueue.main.async {
        switch outcome {
        case .success(let url): result(url.path)
        case .failure(let error): result(Self.failure(error.localizedDescription))
        }
      }
    }
  }

  static func trimVideo(
    at source: URL, startMs: Int64, endMs: Int64,
    completion: @escaping (Result<URL, Error>) -> Void
  ) {
    let asset = AVURLAsset(url: source)
    guard
      let exporter = AVAssetExportSession(
        asset: asset, presetName: AVAssetExportPresetPassthrough)
    else {
      completion(.failure(CocoaError(.fileReadUnsupportedScheme)))
      return
    }
    let mp4 = exporter.supportedFileTypes.contains(.mp4)
    let output = FileManager.default.temporaryDirectory
      .appendingPathComponent("mithka-trim-\(UUID().uuidString)")
      .appendingPathExtension(mp4 ? "mp4" : "mov")
    exporter.outputURL = output
    exporter.outputFileType = mp4 ? .mp4 : .mov
    exporter.shouldOptimizeForNetworkUse = true
    exporter.timeRange = CMTimeRange(
      start: CMTime(value: startMs, timescale: 1000),
      duration: CMTime(value: endMs - startMs, timescale: 1000))
    exporter.exportAsynchronously {
      if exporter.status == .completed {
        completion(.success(output))
      } else {
        try? FileManager.default.removeItem(at: output)
        completion(.failure(exporter.error ?? CocoaError(.fileWriteUnknown)))
      }
    }
  }

  private static func failure(_ message: String) -> FlutterError {
    FlutterError(code: "video_trim_failed", message: message, details: nil)
  }
}

final class DesktopClipboardImagesPlugin: NSObject, FlutterPlugin {
  private weak var hostView: NSView?
  private static let gif = NSPasteboard.PasteboardType("com.compuserve.gif")
  private static let jpeg = NSPasteboard.PasteboardType("public.jpeg")
  private static let webp = NSPasteboard.PasteboardType("org.webmproject.webp")
  private static let heic = NSPasteboard.PasteboardType("public.heic")
  private static let heif = NSPasteboard.PasteboardType("public.heif")

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "mithka/clipboard",
      binaryMessenger: registrar.messenger
    )
    let instance = DesktopClipboardImagesPlugin()
    instance.hostView = registrar.view
    registrar.addMethodCallDelegate(instance, channel: channel)
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
      let translation = FlutterMethodChannel(
        name: "mithka/native_translation", binaryMessenger: registrar.messenger)
      translation.setMethodCallHandler { call, result in
        if call.method == "capabilities" {
          result(["ios_system"])
          return
        }
        guard let args = call.arguments as? [String: Any], let text = args["text"] as? String else {
          result(nil)
          return
        }
        if call.method == "identifyLanguage" {
          result(NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue)
          return
        }
        guard call.method == "translate", let source = args["sourceLanguageCode"] as? String,
          let target = args["targetLanguageCode"] as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        Task { @MainActor in
          let session = TranslationSession(
            installedSource: Locale.Language(identifier: source),
            target: Locale.Language(identifier: target))
          do {
            let response = try await session.translate(text)
            result(response.targetText)
          } catch {
            result(FlutterError(code: "translation_unavailable",
                                message: error.localizedDescription, details: nil))
          }
        }
      }
    }
    #endif
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "shareImage":
      guard let view = hostView ?? NSApp.keyWindow?.contentView,
        let data = call.arguments as? FlutterStandardTypedData,
        let image = NSImage(data: data.data) else {
        result(false)
        return
      }
      let picker = NSSharingServicePicker(items: [image])
      picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY,
                                     width: 1, height: 1), of: view, preferredEdge: .maxY)
      result(true)
    case "recognizeText":
      guard let bytes = call.arguments as? FlutterStandardTypedData else {
        result(nil)
        return
      }
      ImageTextRecognition.recognize(bytes.data) { result($0) }
    case "readImages":
      result(Self.readImages())
    case "writeImage":
      guard let bytes = call.arguments as? FlutterStandardTypedData else {
        result(false)
        return
      }
      result(Self.writeImage(bytes.data))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Write only image data. A file URL would make Copy Image paste a local path.
  static func writeImage(_ data: Data, to pasteboard: NSPasteboard = .general) -> Bool {
    guard !data.isEmpty else { return false }
    let png: Data?
    if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
      png = data
    } else {
      let bitmap = NSBitmapImageRep(data: data) ?? NSImage(data: data).flatMap { image in
        guard let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
      }
      png = bitmap?.representation(using: .png, properties: [:])
    }
    guard let png, !png.isEmpty else { return false }
    let item = NSPasteboardItem()
    guard item.setData(png, forType: .png) else { return false }
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }

  static func readImages(from pasteboard: NSPasteboard = .general, limit: Int = Int.max)
    -> [[String: Any]]
  {
    guard let items = pasteboard.pasteboardItems else { return [] }
    return items.prefix(limit).compactMap(readImage)
  }

  private static func readImage(_ item: NSPasteboardItem) -> [String: Any]? {
    if let value = item.string(forType: .fileURL),
      let url = URL(string: value),
      url.isFileURL,
      let payload = readImageFile(url)
    {
      return payload
    }

    let representations: [(NSPasteboard.PasteboardType, String)] = [
      (gif, "image/gif"),
      (.png, "image/png"),
      (jpeg, "image/jpeg"),
      (webp, "image/webp"),
      (heic, "image/heic"),
      (heif, "image/heif"),
    ]
    for (type, mimeType) in representations {
      if let data = item.data(forType: type), !data.isEmpty {
        return payload(data, mimeType: mimeType)
      }
    }
    guard
      let tiff = item.data(forType: .tiff),
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]),
      !png.isEmpty
    else {
      return nil
    }
    return payload(png, mimeType: "image/png")
  }

  private static func readImageFile(_ url: URL) -> [String: Any]? {
    let mimeType: String
    switch url.pathExtension.lowercased() {
    case "jpg", "jpeg": mimeType = "image/jpeg"
    case "png": mimeType = "image/png"
    case "gif": mimeType = "image/gif"
    case "webp": mimeType = "image/webp"
    case "heic": mimeType = "image/heic"
    case "heif": mimeType = "image/heif"
    default: return nil
    }
    guard let data = try? Data(contentsOf: url), !data.isEmpty else {
      return nil
    }
    return payload(data, mimeType: mimeType)
  }

  private static func payload(_ data: Data, mimeType: String) -> [String: Any] {
    return [
      "mimeType": mimeType,
      "data": FlutterStandardTypedData(bytes: data),
    ]
  }
}

/// An engine-local AppKit drag destination. NSView forwards ordinary mouse and
/// keyboard events through its responder chain to the Flutter view underneath.
final class DesktopMediaDropView: NSView {
  private let sendEvent: (String, Any?) -> Void

  static func register(with registrar: FlutterPluginRegistrar) {
    guard let view = registrar.view else { return }
    let channel = FlutterMethodChannel(
      name: "mithka/media_drop", binaryMessenger: registrar.messenger
    )
    let dropView = DesktopMediaDropView(frame: view.bounds) { method, arguments in
      channel.invokeMethod(method, arguments: arguments)
    }
    dropView.autoresizingMask = [.width, .height]
    view.addSubview(dropView)
  }

  init(frame: NSRect, sendEvent: @escaping (String, Any?) -> Void) {
    self.sendEvent = sendEvent
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL, .png, .tiff])
  }

  required init?(coder: NSCoder) { nil }

  func flutterPosition(_ windowPoint: NSPoint) -> [String: CGFloat] {
    let point = convert(windowPoint, from: nil)
    return ["x": point.x, "y": isFlipped ? point.y : bounds.height - point.y]
  }

  /// Files dragged from Finder, which are sent from where they lie. A folder is
  /// not a file and cannot be sent.
  static func filePaths(from pasteboard: NSPasteboard) -> [String] {
    let urls =
      pasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return urls.filter {
      (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
    }.map(\.path)
  }

  /// No plus sign over a chat for something it cannot take.
  private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
    let pasteboard = sender.draggingPasteboard
    let types = pasteboard.types ?? []
    guard types.contains(.fileURL) else { return .copy }
    return Self.filePaths(from: pasteboard).isEmpty ? [] : .copy
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let operation = operation(for: sender)
    if operation != [] {
      sendEvent("dragEnteredAt", flutterPosition(sender.draggingLocation))
    }
    return operation
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    draggingEntered(sender)
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    sendEvent("dragExited", nil)
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    sendEvent("dragExited", nil)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let position = flutterPosition(sender.draggingLocation)
    let files = Self.filePaths(from: sender.draggingPasteboard)
    if !files.isEmpty {
      let dropID = UUID().uuidString
      sendEvent("dropStartedAt", ["id": dropID, "x": position["x"]!, "y": position["y"]!])
      sendEvent("dropFilesAt", ["id": dropID, "paths": files])
      return true
    }
    let images = DesktopClipboardImagesPlugin.readImages(from: sender.draggingPasteboard, limit: 10)
    guard !images.isEmpty else {
      sendEvent("dragExited", nil)
      return false
    }
    let dropID = UUID().uuidString
    sendEvent("dropStartedAt", ["id": dropID, "x": position["x"]!, "y": position["y"]!])
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let paths = Self.storeImages(images)
      DispatchQueue.main.async {
        self?.sendEvent(
          "dropFilesAt",
          [
            "id": dropID, "paths": paths,
          ])
      }
    }
    return true
  }

  static func storeImages(_ images: [[String: Any]]) -> [String] {
    images.prefix(10).compactMap { image in
      guard let data = image["data"] as? FlutterStandardTypedData else { return nil }
      let extensions = [
        "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif",
        "image/webp": "webp", "image/heic": "heic", "image/heif": "heif",
      ]
      guard let mime = image["mimeType"] as? String, let ext = extensions[mime] else {
        return nil
      }
      let file = FileManager.default.temporaryDirectory.appendingPathComponent(
        "mithka-drop-\(UUID().uuidString).\(ext)"
      )
      do {
        try data.data.write(to: file, options: .atomic)
        return file.path
      } catch {
        return nil
      }
    }
  }
}

final class DesktopSystemFontsPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "mithka/fonts",
      binaryMessenger: registrar.messenger
    )
    let instance = DesktopSystemFontsPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "listFonts":
      result(Self.listFontFamilies())
    case "normalizeFontFamilies":
      let values = call.arguments as? [String] ?? []
      result(Self.normalizeFontFamilies(values))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static func listFontFamilies() -> [String] {
    let names = Set(
      NSFontManager.shared.availableFontFamilies
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    )
    return names.sorted {
      $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
    }
  }

  static func normalizeFontFamilies(_ values: [String]) -> [String] {
    values.map { value in
      if let font = NSFont(name: value, size: NSFont.systemFontSize),
        let familyName = font.familyName,
        !familyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return familyName
      }
      return value
    }
  }
}

/// Flutter's macOS engine does not report the system's "Reduce motion".
final class ReducedMotionPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(optionsChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil
    )
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "mithka/reduced_motion",
      binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(
      ReducedMotionPlugin(channel: channel),
      channel: channel
    )
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "isReduced" else {
      result(FlutterMethodNotImplemented)
      return
    }
    result(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }

  @objc private func optionsChanged() {
    channel.invokeMethod(
      "changed",
      arguments: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    )
  }
}
