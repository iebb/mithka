import Cocoa
import FlutterMacOS
import Security

/// Keeps signed-in account sessions in this Mac's keychain, behind the same
/// `mithka/account_backup` channel the phone builds answer.
///
/// macOS has two keychains. The data protection one can sync through iCloud,
/// but only a build signed by a development team may use it. A build signed
/// for direct download falls back to the user's login keychain, which never
/// leaves the Mac. `isSupported` answers for the synced kind, so Dart offers
/// iCloud only where this build can really reach it.
///
/// Registered in the primary window alone: child windows own no account.
final class AccountBackupPlugin: NSObject, FlutterPlugin {
  static let channelName = "mithka/account_backup"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(AccountBackupPlugin(), channel: channel)
  }

  private enum Storage: String {
    case synced
    case local
  }

  private enum BackupError: LocalizedError {
    case invalidArguments
    case syncUnavailable
    case keychain(OSStatus)

    var errorDescription: String? {
      switch self {
      case .invalidArguments:
        return "Invalid account backup arguments"
      case .syncUnavailable:
        return "This build cannot use iCloud Keychain"
      case let .keychain(status):
        let reason = SecCopyErrorMessageString(status, nil) as String?
        return reason ?? "Keychain error \(status)"
      }
    }
  }

  // The keychain may stop to ask the user for permission. Waiting for that on
  // the main thread would freeze the window that asked.
  private let queue = DispatchQueue(label: "ad.neko.mithka.account-backup")
  private let syncedService: String
  private let localService: String

  override init() {
    let bundleId = Bundle.main.bundleIdentifier ?? "ad.neko.mithka"
    syncedService = "\(bundleId).sessionsbackup"
    localService = "\(bundleId).sessionsbackup.local"
    super.init()
  }

  /// Whether this build's signature opens the data protection keychain. It
  /// takes an identity from a development team. Asking the keychain itself is
  /// no test: without that identity a search still answers "not found", and
  /// only saving fails.
  private lazy var usesDataProtection: Bool = {
    guard let task = SecTaskCreateFromSelf(nil) else { return false }
    return [
      "com.apple.application-identifier", "keychain-access-groups",
    ].contains { entitlement in
      SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) != nil
    }
  }()

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    queue.async { [self] in
      let answer: Any?
      do {
        answer = try respond(to: call)
      } catch {
        answer = FlutterError(
          code: "account_backup_failed",
          message: error.localizedDescription,
          details: nil
        )
      }
      DispatchQueue.main.async { result(answer) }
    }
  }

  private func respond(to call: FlutterMethodCall) throws -> Any? {
    let arguments = call.arguments as? [String: Any]
    let storage =
      (arguments?["storage"] as? String).flatMap(Storage.init(rawValue:))
      ?? .synced
    switch call.method {
    case "isSupported":
      return usesDataProtection
    case "isLocalStorageSupported":
      return true
    case "saveSession":
      guard
        let id = arguments?["id"] as? String, !id.isEmpty,
        let data = arguments?["data"] as? FlutterStandardTypedData
      else { throw BackupError.invalidArguments }
      try save(id: id, data: data.data, storage: storage)
      return nil
    case "getAllSessions":
      return try allSessions(storage: storage).map {
        FlutterStandardTypedData(bytes: $0)
      }
    case "deleteSession":
      guard let id = arguments?["id"] as? String, !id.isEmpty else {
        throw BackupError.invalidArguments
      }
      try delete(id: id, storage: storage)
      return nil
    case "deleteAllSessions":
      try delete(id: nil, storage: storage)
      return nil
    default:
      return FlutterMethodNotImplemented
    }
  }

  /// The attributes that name one storage's items in the keychain this build
  /// can use.
  private func itemQuery(storage: Storage) throws -> [String: Any] {
    guard storage == .local || usesDataProtection else {
      throw BackupError.syncUnavailable
    }
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String:
        storage == .local ? localService : syncedService,
    ]
    if usesDataProtection {
      query[kSecUseDataProtectionKeychain as String] = true
      query[kSecAttrSynchronizable as String] = storage == .synced
    }
    return query
  }

  private func save(id: String, data: Data, storage: Storage) throws {
    var item = try itemQuery(storage: storage)
    item[kSecAttrAccount as String] = id
    var content: [String: Any] = [kSecValueData as String: data]
    if usesDataProtection {
      content[kSecAttrAccessible as String] =
        storage == .local
        ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        : kSecAttrAccessibleWhenUnlocked
    }
    var status = SecItemAdd(
      item.merging(content) { _, new in new } as CFDictionary, nil)
    if status == errSecDuplicateItem {
      status = SecItemUpdate(item as CFDictionary, content as CFDictionary)
    }
    guard status == errSecSuccess else { throw BackupError.keychain(status) }
  }

  /// The login keychain refuses to return the data of several items at once,
  /// so this lists them first and then reads each one.
  private func allSessions(storage: Storage) throws -> [Data] {
    if storage == .synced && !usesDataProtection { return [] }
    let base = try itemQuery(storage: storage)
    var listing = base
    listing[kSecMatchLimit as String] = kSecMatchLimitAll
    listing[kSecReturnAttributes as String] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(listing as CFDictionary, &found)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess else { throw BackupError.keychain(status) }

    let items = found as? [[String: Any]] ?? []
    return try items.compactMap { item in
      guard let id = item[kSecAttrAccount as String] as? String else {
        return nil
      }
      var reading = base
      reading[kSecAttrAccount as String] = id
      reading[kSecMatchLimit as String] = kSecMatchLimitOne
      reading[kSecReturnData as String] = true
      var data: CFTypeRef?
      let status = SecItemCopyMatching(reading as CFDictionary, &data)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess else {
        throw BackupError.keychain(status)
      }
      return data as? Data
    }
  }

  /// Deletes one session, or all of a storage's sessions for a nil [id].
  private func delete(id: String?, storage: Storage) throws {
    if storage == .synced && !usesDataProtection { return }
    var query = try itemQuery(storage: storage)
    if let id {
      query[kSecAttrAccount as String] = id
    } else if !usesDataProtection {
      // The login keychain deletes one match at a time unless told otherwise.
      query[kSecMatchLimit as String] = kSecMatchLimitAll
    }
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw BackupError.keychain(status)
    }
  }
}
