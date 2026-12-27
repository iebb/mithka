import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:shared_preferences/shared_preferences.dart';

/// The device name Telegram shows in the list of signed-in devices when the
/// user has not chosen one.
String apiCredentialsDeviceModelHint(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iPhone',
      TargetPlatform.macOS => 'Mac',
      TargetPlatform.windows => 'Windows PC',
      TargetPlatform.linux => 'Linux PC',
      // fuchsia and the ohos fork's extra enum value are unnamed in stock
      // code; a generic hint keeps the TDLib device-model field usable.
      _ => 'Device',
    };

/// The system version Telegram shows there when the user has not chosen one.
String apiCredentialsSystemVersionHint() {
  try {
    final version = Platform.operatingSystemVersion.trim();
    if (Platform.isMacOS) {
      // Dart reports "Version 26.6 (Build 25G80)".
      final number = RegExp(r'\d+(?:\.\d+)*').firstMatch(version)?[0];
      if (number != null) return 'macOS $number';
    }
    return version.isEmpty ? Platform.operatingSystem : version;
  } catch (_) {
    return Platform.operatingSystem;
  }
}

class ApiCredentialsConfig {
  const ApiCredentialsConfig({
    required this.configured,
    required this.enabled,
    required this.apiId,
    required this.apiHash,
    this.deviceModel = '',
    this.systemVersion = '',
    this.applicationVersion = '',
  });

  final bool configured;
  final bool enabled;
  final int apiId;
  final String apiHash;
  final String deviceModel;
  final String systemVersion;
  final String applicationVersion;

  static const _enabledKey = 'mithka.api_credentials.enabled';
  static const _apiIdKey = 'mithka.api_credentials.api_id';
  static const _apiHashKey = 'mithka.api_credentials.api_hash';
  static const _deviceModelKey = 'mithka.api_credentials.device_model';
  static const _systemVersionKey = 'mithka.api_credentials.system_version';
  static const _applicationVersionKey =
      'mithka.api_credentials.application_version';

  bool get isUsable => enabled && apiId > 0 && apiHash.trim().isNotEmpty;

  bool get hasCustomUserAgent =>
      deviceModel.trim().isNotEmpty ||
      systemVersion.trim().isNotEmpty ||
      applicationVersion.trim().isNotEmpty;

  String resolvedDeviceModel(String fallback) =>
      _resolvedUserAgentValue(deviceModel, fallback);

  String resolvedSystemVersion(String fallback) =>
      _resolvedUserAgentValue(systemVersion, fallback);

  String resolvedApplicationVersion(String fallback) =>
      _resolvedUserAgentValue(applicationVersion, fallback);

  static ApiCredentialsConfig fromPrefs(SharedPreferences prefs) {
    final rawApiId = prefs.get(_apiIdKey);
    final apiId = rawApiId is num
        ? rawApiId.toInt()
        : rawApiId is String
        ? int.tryParse(rawApiId) ?? 0
        : 0;
    return ApiCredentialsConfig(
      configured: prefs.containsKey(_enabledKey),
      enabled: prefs.getBool(_enabledKey) ?? false,
      apiId: apiId,
      apiHash: prefs.getString(_apiHashKey) ?? '',
      deviceModel: prefs.getString(_deviceModelKey) ?? '',
      systemVersion: prefs.getString(_systemVersionKey) ?? '',
      applicationVersion: prefs.getString(_applicationVersionKey) ?? '',
    );
  }

  static Future<ApiCredentialsConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return fromPrefs(prefs);
  }

  static Future<void> save(ApiCredentialsConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, config.enabled);
    await prefs.setString(_apiIdKey, config.apiId > 0 ? '${config.apiId}' : '');
    await prefs.setString(_apiHashKey, config.apiHash.trim());
    await prefs.setString(_deviceModelKey, config.deviceModel.trim());
    await prefs.setString(_systemVersionKey, config.systemVersion.trim());
    await prefs.setString(
      _applicationVersionKey,
      config.applicationVersion.trim(),
    );
  }

  static Future<void> disable() async {
    final current = await load();
    await save(
      ApiCredentialsConfig(
        configured: true,
        enabled: false,
        apiId: current.apiId,
        apiHash: current.apiHash,
        deviceModel: current.deviceModel,
        systemVersion: current.systemVersion,
        applicationVersion: current.applicationVersion,
      ),
    );
  }

  static String _resolvedUserAgentValue(String value, String fallback) {
    final normalized = value.trim();
    return normalized.isEmpty ? fallback : normalized;
  }
}
