import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../platform/ohos_support.dart';
import '../../tdlib/json_helpers.dart';

typedef ProxySecureRead = Future<String?> Function(String key);
typedef ProxySecureWrite = Future<void> Function(String key, String? value);

enum ProxyMode { disabled, system, custom }

/// Whether the native `mithka/system_proxy` `resolve` channel exists on this
/// host. Android, Linux, Windows and OHOS (when its native plugin is wired)
/// implement it; iOS, macOS and web do not (calling it there throws
/// `MissingPluginException`).
bool systemProxySupportedOnPlatform(
  TargetPlatform platform, {
  bool ohos = false,
  bool isWeb = kIsWeb,
}) =>
    !isWeb &&
    (ohos ||
        platform == TargetPlatform.android ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.windows);

/// Proxy mode radios rendered for [platform].
///
/// Mobile (Android, iOS, OHOS) shows a single "enable proxy" switch plus saved
/// proxies instead of mutually-exclusive mode radios. Desktop keeps radios:
/// macOS has no native system-proxy resolve channel, so it offers only
/// `disabled` and `custom`; Linux and Windows offer all three.
List<ProxyMode> proxyModeOptionsForPlatform(
  TargetPlatform platform, {
  bool ohos = false,
  bool isWeb = kIsWeb,
}) {
  if (isWeb) return const [ProxyMode.disabled, ProxyMode.custom];
  if (ohos ||
      platform == TargetPlatform.android ||
      platform == TargetPlatform.iOS) {
    return const [];
  }
  return [
    ProxyMode.disabled,
    if (systemProxySupportedOnPlatform(platform, ohos: ohos, isWeb: isWeb))
      ProxyMode.system,
    ProxyMode.custom,
  ];
}

/// Whether the mobile-style "enable proxy" switch replaces the mode radios.
bool proxyEnableSwitchForPlatform(
  TargetPlatform platform, {
  bool ohos = false,
  bool isWeb = kIsWeb,
}) =>
    !isWeb &&
    (ohos ||
        platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS);

/// Whether [platform] supports auto-proxy-by-network. Mobile only (Android,
/// iOS, HarmonyOS); never on web or desktop.
bool autoProxyByNetworkSupportedFor(
  TargetPlatform platform, {
  bool ohos = false,
  bool isWeb = kIsWeb,
}) =>
    !isWeb &&
    (ohos ||
        platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS);

/// Whether auto-proxy-by-network is supported on the current host.
bool autoProxyByNetworkSupported() =>
    autoProxyByNetworkSupportedFor(defaultTargetPlatform, ohos: isOhosTarget);

class ProxyConfig {
  const ProxyConfig({
    required this.configured,
    required this.enabled,
    required this.type,
    required this.server,
    required this.port,
    this.username = '',
    this.password = '',
    this.secret = '',
    this.path = '',
  });

  final bool configured;
  final bool enabled;
  final String type;
  final String server;
  final int port;
  final String username;
  final String password;
  final String secret;
  final String path;

  static const _enabledKey = 'mithka.proxy.enabled';
  static const _typeKey = 'mithka.proxy.type';
  static const _serverKey = 'mithka.proxy.server';
  static const _portKey = 'mithka.proxy.port';
  static const _pathKey = 'mithka.proxy.path';
  static const _usernameKey = 'mithka.proxy.username';
  static const _passwordKey = 'mithka.proxy.password';
  static const _secretKey = 'mithka.proxy.secret';
  static const _securePasswordKey = 'mithka.proxy.password.v2';
  static const _secureSecretKey = 'mithka.proxy.secret.v2';
  static const _secureStorage = FlutterSecureStorage();

  /// Test seams: widget tests run without the platform secure-storage channel,
  /// while still exercising the real saved-config path.
  @visibleForTesting
  static ProxySecureRead? debugSecureRead;
  @visibleForTesting
  static ProxySecureWrite? debugSecureWrite;

  bool get isUsable =>
      enabled &&
      server.trim().isNotEmpty &&
      port > 0 &&
      port <= 65535 &&
      (type != 'web' || isValidWebProxy(server, port, path, secret));

  /// Returns a copy with the given fields replaced.
  ProxyConfig copyWith({
    bool? configured,
    bool? enabled,
    String? type,
    String? server,
    int? port,
    String? username,
    String? password,
    String? secret,
    String? path,
  }) {
    return ProxyConfig(
      configured: configured ?? this.configured,
      enabled: enabled ?? this.enabled,
      type: type ?? this.type,
      server: server ?? this.server,
      port: port ?? this.port,
      username: username ?? this.username,
      password: password ?? this.password,
      secret: secret ?? this.secret,
      path: path ?? this.path,
    );
  }

  /// Persists only the enabled flag without touching the rest of the config.
  /// Used by auto-proxy so a network-driven toggle never clobbers saved
  /// credentials.
  static Future<void> setEnabledFlag(
    bool enabled, {
    SharedPreferences? preferences,
  }) async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);
  }

  static bool isValidWebProxy(
    String server,
    int port,
    String path,
    String secret,
  ) {
    final host = server.toLowerCase();
    final labels = host.split('.');
    return port == 443 &&
        host.length <= 253 &&
        labels.length >= 2 &&
        labels.every(
          (label) =>
              label.isNotEmpty &&
              label.length <= 63 &&
              RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$').hasMatch(label),
        ) &&
        !RegExp(r'^(?:[0-9]+|0x[0-9a-f]*)$').hasMatch(labels.last) &&
        path.length <= 128 &&
        (path.isEmpty ||
            RegExp(
              r'^[A-Za-z0-9][A-Za-z0-9_-]*(?:/[A-Za-z0-9][A-Za-z0-9_-]*)*$',
            ).hasMatch(path)) &&
        RegExp(r'^(?:dd)?[0-9a-f]{32}$').hasMatch(secret.toLowerCase());
  }

  String get label => switch (type) {
    'http' => 'HTTP',
    'mtproto' => 'MTProto',
    'web' => 'Web',
    _ => 'SOCKS5',
  };

  Map<String, dynamic> get tdType => switch (type) {
    'http' => {
      '@type': 'proxyTypeHttp',
      'username': username,
      'password': password,
      'http_only': false,
    },
    'mtproto' => {'@type': 'proxyTypeMtproto', 'secret': secret},
    'web' => {'@type': 'proxyTypeWeb', 'path': path, 'secret': secret},
    _ => {
      '@type': 'proxyTypeSocks5',
      'username': username,
      'password': password,
    },
  };

  Map<String, dynamic> get tdProxy => {
    '@type': 'proxy',
    'server': server.trim(),
    'port': port,
    'type': tdType,
  };

  Map<String, dynamic> get addProxyRequest => {
    '@type': 'addProxy',
    'proxy': tdProxy,
    'enable': true,
  };

  static Map<String, dynamic> tdProxyDetails(Map<String, dynamic> proxy) {
    return proxy.obj('proxy') ?? proxy;
  }

  static bool get supportsWebProxy =>
      !kIsWeb &&
      const [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);

  static bool isSupportedTdProxy(Map<String, dynamic> proxy) =>
      switch (tdProxyDetails(proxy).obj('type')?.type) {
        'proxyTypeSocks5' || 'proxyTypeHttp' || 'proxyTypeMtproto' => true,
        'proxyTypeWeb' => supportsWebProxy,
        _ => false,
      };

  bool matchesTdProxy(Map<String, dynamic> proxy) {
    final details = tdProxyDetails(proxy);
    if ((details.str('server') ?? '') != server.trim()) return false;
    if ((details.integer('port') ?? 0) != port) return false;
    final tdType = details.obj('type');
    return switch (type) {
      'http' =>
        tdType?.type == 'proxyTypeHttp' &&
            (tdType?.str('username') ?? '') == username &&
            (tdType?.str('password') ?? '') == password,
      'mtproto' =>
        tdType?.type == 'proxyTypeMtproto' &&
            (tdType?.str('secret') ?? '') == secret,
      'web' =>
        tdType?.type == 'proxyTypeWeb' &&
            (tdType?.str('secret') ?? '') == secret &&
            (tdType?.str('path') ?? '') == path,
      _ =>
        tdType?.type == 'proxyTypeSocks5' &&
            (tdType?.str('username') ?? '') == username &&
            (tdType?.str('password') ?? '') == password,
    };
  }

  static ProxyConfig fromTdProxy(Map<String, dynamic> proxy) {
    final details = tdProxyDetails(proxy);
    final type = details.obj('type');
    final kind = switch (type?.type) {
      'proxyTypeHttp' => 'http',
      'proxyTypeMtproto' => 'mtproto',
      'proxyTypeWeb' => 'web',
      _ => 'socks5',
    };
    return ProxyConfig(
      configured: true,
      enabled: true,
      type: kind,
      server: details.str('server') ?? '',
      port: details.integer('port') ?? 0,
      username: type?.str('username') ?? '',
      password: type?.str('password') ?? '',
      secret: type?.str('secret') ?? '',
      path: type?.str('path') ?? '',
    );
  }

  static ProxyConfig? fromTelegramUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final candidate = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    String? kind;
    if (scheme == 'tg' || scheme == 'mk' || scheme == 'mithka') {
      final tgTarget = host.isNotEmpty ? host : uri.path.toLowerCase();
      kind = switch (tgTarget) {
        'socks' => 'socks5',
        'proxy' => 'mtproto',
        'webproxy' => 'web',
        _ => null,
      };
    } else {
      final isTelegramHost =
          host == 't.me' ||
          host == 'telegram.me' ||
          host == 'telegram.dog' ||
          host == 'www.t.me' ||
          host == 'www.telegram.me' ||
          host == 'www.telegram.dog';
      if (!isTelegramHost) return null;
      final segments = uri.pathSegments
          .where((segment) => segment.trim().isNotEmpty)
          .toList();
      final first = segments.isEmpty ? null : segments.first.toLowerCase();
      kind = switch (first) {
        'socks' => 'socks5',
        'proxy' => 'mtproto',
        'webproxy' => 'web',
        _ => null,
      };
    }
    if (kind == null) return null;

    final params = uri.queryParameters;
    if (kind == 'web') {
      var address = (params['server'] ?? '').trim();
      if (address.toLowerCase().startsWith('https://')) {
        address = address.substring(8);
      }
      final slash = address.indexOf('/');
      var host = (slash < 0 ? address : address.substring(0, slash))
          .toLowerCase();
      if (host.endsWith('.')) host = host.substring(0, host.length - 1);
      final path = slash < 0 ? '' : address.substring(slash + 1);
      final secret = _webLinkSecret(params['secret'] ?? '', path.isNotEmpty);
      if (secret == null || !isValidWebProxy(host, 443, path, secret)) {
        return null;
      }
      return ProxyConfig(
        configured: true,
        enabled: true,
        type: 'web',
        server: host,
        port: 443,
        path: path,
        secret: secret,
      );
    }
    final server = (params['server'] ?? '').trim();
    final port = int.tryParse((params['port'] ?? '').trim()) ?? 0;
    if (server.isEmpty || port <= 0 || port > 65535) return null;

    final secret = (params['secret'] ?? '').trim();
    if (kind == 'mtproto' && secret.isEmpty) return null;
    final username = (params['user'] ?? params['username'] ?? '').trim();
    final password = (params['pass'] ?? params['password'] ?? '').trim();

    return ProxyConfig(
      configured: true,
      enabled: true,
      type: kind,
      server: server,
      port: port,
      username: username,
      password: password,
      secret: secret,
    );
  }

  static String? _webLinkSecret(String value, bool hasPath) {
    final hexSecret = value.toLowerCase();
    final valid = RegExp(r'^(?:dd)?[0-9a-f]{32}$');
    String hex(List<int> bytes) =>
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    List<int>? bytes;
    try {
      bytes = base64Url.decode(base64Url.normalize(value));
      final canonical = base64Url.encode(bytes).replaceAll('=', '');
      if (canonical == value && bytes.length >= 17 && bytes.first == 0x70) {
        final marked = hex(bytes.sublist(1));
        if (valid.hasMatch(marked)) return marked;
      }
    } on FormatException {
      // Hex secrets are also accepted when there is no relay path.
    }
    if (hasPath) return null;
    if (valid.hasMatch(hexSecret)) return hexSecret;
    final decoded = bytes == null ? '' : hex(bytes);
    return valid.hasMatch(decoded) ? decoded : null;
  }

  static Future<ProxyConfig> load({
    SharedPreferences? preferences,
    ProxySecureRead? secureRead,
    ProxySecureWrite? secureWrite,
  }) async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    final read = secureRead ?? debugSecureRead ?? _defaultSecureRead;
    final write = secureWrite ?? debugSecureWrite ?? _defaultSecureWrite;
    final password = await _loadSensitiveValue(
      preferences: prefs,
      legacyKey: _passwordKey,
      secureKey: _securePasswordKey,
      secureRead: read,
      secureWrite: write,
    );
    final secret = await _loadSensitiveValue(
      preferences: prefs,
      legacyKey: _secretKey,
      secureKey: _secureSecretKey,
      secureRead: read,
      secureWrite: write,
    );
    return ProxyConfig(
      configured: prefs.containsKey(_enabledKey),
      enabled: prefs.getBool(_enabledKey) ?? false,
      type: prefs.getString(_typeKey) ?? 'socks5',
      server: prefs.getString(_serverKey) ?? '',
      port: prefs.getInt(_portKey) ?? 0,
      username: prefs.getString(_usernameKey) ?? '',
      password: password,
      secret: secret,
      path: prefs.getString(_pathKey) ?? '',
    );
  }

  static Future<void> save(
    ProxyConfig config, {
    SharedPreferences? preferences,
    ProxySecureRead? secureRead,
    ProxySecureWrite? secureWrite,
  }) async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    final read = secureRead ?? debugSecureRead ?? _defaultSecureRead;
    final write = secureWrite ?? debugSecureWrite ?? _defaultSecureWrite;
    final previousPassword = await read(_securePasswordKey);
    final previousSecret = await read(_secureSecretKey);
    try {
      await write(
        _securePasswordKey,
        config.password.isEmpty ? null : config.password,
      );
      await write(
        _secureSecretKey,
        config.secret.isEmpty ? null : config.secret,
      );
      final savedPassword = await read(_securePasswordKey);
      final savedSecret = await read(_secureSecretKey);
      if ((savedPassword ?? '') != config.password ||
          (savedSecret ?? '') != config.secret) {
        throw StateError('Proxy credentials could not be verified');
      }
    } catch (_) {
      try {
        await write(_securePasswordKey, previousPassword);
        await write(_secureSecretKey, previousSecret);
      } catch (_) {
        // Preserve the original secure-storage failure for the caller.
      }
      rethrow;
    }
    await prefs.setBool(_enabledKey, config.enabled);
    await prefs.setString(_typeKey, config.type);
    await prefs.setString(_serverKey, config.server.trim());
    await prefs.setInt(_portKey, config.port);
    await prefs.setString(_pathKey, config.path);
    await prefs.setString(_usernameKey, config.username);
    await prefs.remove(_passwordKey);
    await prefs.remove(_secretKey);
  }

  static Future<String> _loadSensitiveValue({
    required SharedPreferences preferences,
    required String legacyKey,
    required String secureKey,
    required ProxySecureRead secureRead,
    required ProxySecureWrite secureWrite,
  }) async {
    final legacyValue = preferences.getString(legacyKey) ?? '';
    try {
      final secureValue = await secureRead(secureKey);
      if (secureValue != null) {
        await preferences.remove(legacyKey);
        return secureValue;
      }
      if (legacyValue.isEmpty) {
        await preferences.remove(legacyKey);
        return '';
      }
      await secureWrite(secureKey, legacyValue);
      final verified = await secureRead(secureKey);
      if (verified == legacyValue) {
        await preferences.remove(legacyKey);
      }
      return legacyValue;
    } catch (_) {
      // Migration is deliberately fail-safe: retain and use the legacy value
      // until secure storage accepts and confirms it on a later load.
      return legacyValue;
    }
  }

  static Future<String?> _defaultSecureRead(String key) =>
      _secureStorage.read(key: key);

  static Future<void> _defaultSecureWrite(String key, String? value) =>
      value == null
      ? _secureStorage.delete(key: key)
      : _secureStorage.write(key: key, value: value);

  // The old enabled flag already distinguishes both explicit choices.
  // A missing flag used to leave any existing TDLib route untouched.
  static const _systemKey = 'mithka.proxy.system';
  static const ipv6Key = 'mithka.proxy.prefer_ipv6';

  static ProxyMode mode(
    SharedPreferences prefs, {
    bool legacyEnabled = false,
  }) => switch (prefs.getBool(_enabledKey)) {
    true => ProxyMode.custom,
    false => ProxyMode.disabled,
    null =>
      legacyEnabled && prefs.getBool(_systemKey) != true
          ? ProxyMode.custom
          : ProxyMode.system,
  };

  static Future<void> useSystem(SharedPreferences prefs) async {
    await prefs.setBool(_systemKey, true);
    await prefs.remove(_enabledKey);
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, false);
  }

  static Map<String, dynamic> ipv6Request(bool prefer) => {
    '@type': 'setOption',
    'name': 'prefer_ipv6',
    'value': {'@type': 'optionValueBoolean', 'value': prefer},
  };
}

/// The app-wide saved-proxy pool.
///
/// TDLib keeps proxies inside each account's database, so the settings page
/// used to show a different list per signed-in account. The pool is the one
/// set of saved endpoints every account reads and writes; the page reconciles
/// each account's TDLib rows against it on load. Deletions leave a tombstone
/// so an account whose client still holds the row cannot resurrect it on its
/// next visit.
class ProxyPool {
  ProxyPool({
    List<ProxyConfig> entries = const [],
    Set<String> tombstones = const {},
  }) : entries = [...entries],
       tombstones = {...tombstones};

  static const _storageKey = 'mithka.proxy.pool.v2';
  static const _maxTombstones = 200;

  final List<ProxyConfig> entries;
  final Set<String> tombstones;

  /// Stable identity of a saved endpoint, including its credentials: a proxy
  /// re-added with a corrected password is a different row.
  static String signatureFor(ProxyConfig config) {
    final parts = [
      config.type,
      config.server.trim().toLowerCase(),
      '${config.port}',
      config.username,
      config.password,
      config.secret,
      config.path,
    ];
    return sha256.convert(utf8.encode(parts.join('\u0000'))).toString();
  }

  bool isTombstoned(ProxyConfig config) =>
      tombstones.contains(signatureFor(config));

  /// Whether [config] is already saved. A matching entry clears its tombstone,
  /// so re-adding a deliberately deleted proxy works.
  bool add(ProxyConfig config) {
    final signature = signatureFor(config);
    final revived = tombstones.remove(signature);
    if (entries.any((entry) => signatureFor(entry) == signature)) {
      return revived;
    }
    entries.add(config);
    return true;
  }

  bool remove(ProxyConfig config) {
    final signature = signatureFor(config);
    final before = entries.length;
    entries.removeWhere((entry) => signatureFor(entry) == signature);
    tombstones.add(signature);
    while (tombstones.length > _maxTombstones) {
      tombstones.remove(tombstones.first);
    }
    return entries.length != before;
  }

  static Future<ProxyPool> load() async {
    final read = ProxyConfig.debugSecureRead ?? ProxyConfig._defaultSecureRead;
    try {
      final raw = await read(_storageKey);
      if (raw == null || raw.trim().isEmpty) return ProxyPool();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return ProxyPool();
      final entries = <ProxyConfig>[];
      for (final item in decoded['entries'] as List? ?? const []) {
        if (item is! Map) continue;
        final config = _fromJson(Map<String, dynamic>.from(item));
        if (config != null) entries.add(config);
      }
      final tombstones = <String>{
        for (final item in decoded['tombstones'] as List? ?? const [])
          if (item is String) item,
      };
      return ProxyPool(entries: entries, tombstones: tombstones);
    } catch (_) {
      return ProxyPool();
    }
  }

  Future<void> save() async {
    final write =
        ProxyConfig.debugSecureWrite ?? ProxyConfig._defaultSecureWrite;
    final payload = jsonEncode({
      'entries': [for (final entry in entries) _toJson(entry)],
      'tombstones': tombstones.toList(),
    });
    try {
      await write(_storageKey, payload);
    } catch (_) {
      // Storage being temporarily unavailable must not break the settings
      // page; the next load simply reads the previous pool.
    }
  }

  static Map<String, dynamic> _toJson(ProxyConfig config) => {
    'type': config.type,
    'server': config.server,
    'port': config.port,
    'username': config.username,
    'password': config.password,
    'secret': config.secret,
    'path': config.path,
  };

  static ProxyConfig? _fromJson(Map<String, dynamic> json) {
    final type = json['type'];
    final server = json['server'];
    final port = json['port'];
    if (type is! String || server is! String || port is! int || port <= 0) {
      return null;
    }
    String text(String key) => json[key] is String ? json[key] as String : '';
    return ProxyConfig(
      configured: true,
      enabled: false,
      type: type,
      server: server,
      port: port,
      username: text('username'),
      password: text('password'),
      secret: text('secret'),
      path: text('path'),
    );
  }
}
