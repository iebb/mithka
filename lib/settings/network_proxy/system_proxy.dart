import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../platform/ohos_support.dart';
import '../../tdlib/json_helpers.dart';
import 'proxy_config.dart';

/// TDLib accepts one fixed endpoint for the entire client. A direct route
/// is explicit. Never interpret an unreadable setting as a request to disable
/// an existing proxy, or import OS credentials into the custom proxy pool.
abstract final class SystemProxy {
  static const _channel = MethodChannel('mithka/system_proxy');

  static Future<ProxyConfig?> resolve() async {
    if (!systemProxySupportedOnPlatform(
      defaultTargetPlatform,
      ohos: isOhosTarget,
    )) {
      throw UnsupportedError('System proxy resolve is unavailable here');
    }
    final value = await _channel
        .invokeMethod<String>('resolve')
        .timeout(const Duration(seconds: 5));
    return parse(value);
  }

  static ProxyConfig? parse(String? value) {
    if (value == 'direct://') return null;
    if (value == null || value.isEmpty) throw const FormatException();
    var endpoint = value;
    if (endpoint.startsWith('win:')) {
      final byScheme = <String, String>{};
      for (final entry in endpoint.substring(4).split(RegExp(r'[;\s]+'))) {
        if (entry.isEmpty) continue;
        final pair = entry.split('=');
        if (pair.length == 1) {
          byScheme['default'] = entry;
        } else if (pair.length == 2) {
          byScheme[pair.first.toLowerCase()] = pair.last;
        }
      }
      final http = byScheme['https'] ?? byScheme['default'] ?? byScheme['http'];
      final host = http ?? byScheme['socks'];
      if (host == null) throw const FormatException();
      endpoint = host.contains('://')
          ? host
          : '${http == null ? "socks5" : "http"}://$host';
    }
    // Uri normalizes HTTP's explicit port 80 to the scheme default.
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.host.contains(RegExp(r'[\s/@\\]')) ||
        uri.port < 1 ||
        uri.port > 65535) {
      throw const FormatException();
    }
    return ProxyConfig(
      configured: true,
      enabled: true,
      type: switch (uri.scheme) {
        'http' => 'http',
        'socks5' || 'socks' => 'socks5',
        _ => throw const FormatException(),
      },
      server: uri.host,
      port: uri.port,
    );
  }

  static String _key(int slot) => 'mithka.proxy.managed.$slot';

  // Saving the same endpoint by hand makes it a user-owned row.
  static Future<void> keepCustom(int slot, ProxyConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _key(slot);
    final managed = prefs.getStringList(key);
    if (managed != null && managed.remove(ProxyPool.signatureFor(config))) {
      await prefs.setStringList(key, managed);
    }
  }

  static List<Map<String, dynamic>> customRows(
    SharedPreferences prefs,
    int slot,
    List<Map<String, dynamic>> rows,
  ) {
    final managed = prefs.getStringList(_key(slot)) ?? const [];
    if (managed.isEmpty) return rows;
    return rows
        .where(
          (row) => !managed.contains(
            ProxyPool.signatureFor(ProxyConfig.fromTdProxy(row)),
          ),
        )
        .toList();
  }

  /// Apply only to the pinned TDLib client. Mark a new row before adding it
  /// so even a concurrent settings read cannot copy it to another account.
  static Future<void> apply({
    required SharedPreferences prefs,
    required int slot,
    required ProxyConfig? route,
    required bool Function() current,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
    bool explicit = false,
  }) async {
    final response = await query({'@type': 'getProxies'});
    final rows = response.objects('proxies');
    if (!current()) return;
    if (rows == null) throw const FormatException();
    final custom = customRows(prefs, slot, rows);
    bool enabled(Map<String, dynamic> row) =>
        row.boolean('is_enabled') ?? false;
    if (!explicit &&
        ProxyConfig.mode(prefs, legacyEnabled: custom.any(enabled)) !=
            ProxyMode.system) {
      return;
    }
    final key = _key(slot);
    final managed = (prefs.getStringList(key) ?? const <String>[]).toSet();
    final signature = route == null ? null : ProxyPool.signatureFor(route);
    final existing = route == null
        ? null
        : rows.where(route.matchesTdProxy).firstOrNull;
    if (route == null) {
      if (rows.any(enabled)) await query({'@type': 'disableProxy'});
    } else if (existing == null) {
      managed.add(signature!);
      if (!await prefs.setStringList(key, managed.toList())) {
        throw StateError('Proxy storage unavailable');
      }
      if (!current()) return;
      await query(route.addProxyRequest);
    } else if (!enabled(existing)) {
      await query({
        '@type': 'enableProxy',
        'proxy_id': existing.integer('id')!,
      });
    }
    if (!current()) return;
    if (explicit ||
        (existing != null &&
            !enabled(existing) &&
            !managed.contains(signature))) {
      await ProxyConfig.useSystem(prefs);
    }
    // Never remove a pre-existing custom row, including a matching endpoint.
    for (final row in rows) {
      final old = ProxyPool.signatureFor(ProxyConfig.fromTdProxy(row));
      if (old == signature || !managed.contains(old)) continue;
      if (!current()) return;
      await query({'@type': 'removeProxy', 'proxy_id': row.integer('id')!});
    }
    if (current() && managed.any((hash) => hash != signature)) {
      await prefs.setStringList(
        key,
        managed.where((hash) => hash == signature).toList(),
      );
    }
  }
}
