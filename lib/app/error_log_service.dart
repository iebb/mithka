import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_version.dart';

/// One persisted error/crash record shown on the About → Error logs page.
class ErrorLogEntry {
  const ErrorLogEntry({
    required this.id,
    required this.timestamp,
    required this.source,
    required this.reasonCode,
    required this.summary,
    required this.details,
    required this.version,
  });

  factory ErrorLogEntry.fromJson(Map<Object?, Object?> json) {
    String stringOf(Object? value, [String fallback = '']) =>
        value is String ? value : fallback;
    final timestampMs = _timestampMsFrom(json['timestamp']);
    return ErrorLogEntry(
      id: stringOf(json['id']),
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestampMs),
      source: stringOf(json['source'], 'unknown'),
      reasonCode:
          json['reasonCode'] is String &&
              (json['reasonCode'] as String).isNotEmpty
          ? json['reasonCode'] as String
          : stringOf(json['reason'], 'unknown'),
      summary: stringOf(json['summary']),
      details: stringOf(json['details']),
      version: stringOf(json['version']),
    );
  }

  final String id;
  final DateTime timestamp;
  final String source;
  final String reasonCode;
  final String summary;
  final String details;
  final String version;

  Map<String, Object?> toJson() => {
    'id': id,
    'timestamp': timestamp.millisecondsSinceEpoch,
    'source': source,
    'reasonCode': reasonCode,
    'summary': summary,
    'details': details,
    'version': version,
  };

  static int _timestampMsFrom(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) {
      final parsed = int.tryParse(value);
      if (parsed != null) return parsed;
      final parsedDate = DateTime.tryParse(value);
      if (parsedDate != null) return parsedDate.millisecondsSinceEpoch;
    }
    return 0;
  }
}

/// Persists local Dart/Flutter and Android native crash records in this app's
/// own on-device log files.
///
/// This service never uploads its log files or records itself. If crash
/// reporting (such as Sentry) is enabled in the build, it still receives
/// errors independently through the chained app error handlers. Writes from
/// error handlers are synchronous so the record is on disk before an uncaught
/// error can kill the process. All public mutators swallow their own errors so
/// the logger can never crash the app or recurse through an error handler.
class ErrorLogService {
  ErrorLogService({
    MethodChannel? channel,
    Future<Directory> Function()? directoryProvider,
    Future<SharedPreferences> Function()? preferencesLoader,
    Future<AppVersion> Function()? versionLoader,
    bool Function()? isAndroidPlatform,
    DateTime Function()? now,
    this.maxEntries = 200,
    this.maxDetailChars = 32768,
    this.maxSummaryChars = 300,
  }) : channel = channel ?? const MethodChannel('mithka/error_logs'),
       _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _versionLoader = versionLoader ?? AppVersion.load,
       _isAndroidPlatform = isAndroidPlatform ?? _defaultIsAndroidPlatform,
       _now = now ?? DateTime.now;

  static final ErrorLogService shared = ErrorLogService();

  static const String clearedAtPreferenceKey = 'errorLogs.clearedAtMs.v1';
  static const String dartLogFileName = 'dart_errors.jsonl';
  static const int _maxBufferedEntries = 50;

  final MethodChannel channel;
  final int maxEntries;
  final int maxDetailChars;
  final int maxSummaryChars;

  final Future<Directory> Function() _directoryProvider;
  final Future<SharedPreferences> Function() _preferencesLoader;
  final Future<AppVersion> Function() _versionLoader;
  final bool Function() _isAndroidPlatform;
  final DateTime Function() _now;

  Future<void>? _initializeFuture;
  Future<void> _clearFuture = Future<void>.value();

  Directory? _logDir;
  SharedPreferences? _prefs;
  String _version = '';
  int _clearedAtMs = 0;
  int _lineCount = 0;
  int _idCounter = 0;
  bool _recording = false;

  final List<ErrorLogEntry> _buffer = [];
  final Set<String> _knownIds = {};

  static bool _defaultIsAndroidPlatform() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  File? get _dartFile =>
      _logDir == null ? null : File('${_logDir!.path}/$dartLogFileName');

  /// Idempotent warm-up. Completes even when preferences or storage fail.
  Future<void> initialize() => _initializeFuture ??= _initialize();

  Future<void> _initialize() async {
    try {
      _prefs = await _preferencesLoader();
      final stored = _prefs?.getInt(clearedAtPreferenceKey) ?? 0;
      if (stored > _clearedAtMs) _clearedAtMs = stored;
    } catch (_) {
      // Preferences unavailable: keep the in-memory watermark only.
    }
    try {
      final version = await _versionLoader();
      _version = version.display;
    } catch (_) {
      // Version lookup failure must never block error logging.
      _version = '';
    }
    try {
      final base = await _directoryProvider();
      final dir = Directory('${base.path}/error_logs');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      _logDir = dir;
      _indexExistingFile();
    } catch (_) {
      _logDir = null;
    }
    if (_logDir != null && _buffer.isNotEmpty) {
      final pending = List<ErrorLogEntry>.of(_buffer);
      _buffer.clear();
      for (final entry in pending) {
        _appendSync(entry);
      }
    }
  }

  void _indexExistingFile() {
    _knownIds.clear();
    _lineCount = 0;
    final file = _dartFile;
    if (file == null) return;
    try {
      if (!file.existsSync()) return;
      for (final line in file.readAsLinesSync()) {
        if (line.trim().isEmpty) continue;
        _lineCount++;
        final id = _idFromLine(line);
        if (id != null) _knownIds.add(id);
      }
    } catch (_) {
      // Keep whatever was read before the failure.
    }
  }

  static String? _idFromLine(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map && decoded['id'] is String) {
        return decoded['id'] as String;
      }
    } catch (_) {
      // Truncated or corrupt line.
    }
    return null;
  }

  /// Records a Flutter framework error synchronously. Never throws.
  void recordFlutterError(FlutterErrorDetails details) {
    if (_recording) return;
    _recording = true;
    try {
      final exceptionText = details.exceptionAsString();
      final contextText = details.context?.toString();
      final stackText = details.stack?.toString() ?? '';
      final buffer = StringBuffer(exceptionText);
      if (contextText != null && contextText.trim().isNotEmpty) {
        buffer.write('\nContext: $contextText');
      }
      if (stackText.trim().isNotEmpty) {
        buffer.write('\n$stackText');
      }
      _recordInternal(
        source: 'flutter',
        reasonCode: 'flutter_error',
        summary: _firstLine(exceptionText, 'flutter_error'),
        details: buffer.toString(),
      );
    } catch (_) {
    } finally {
      _recording = false;
    }
  }

  /// Records an uncaught platform/Dart error synchronously. Never throws.
  void recordPlatformError(Object error, StackTrace stack) {
    if (_recording) return;
    _recording = true;
    try {
      final errorText = error.toString();
      _recordInternal(
        source: 'platform',
        reasonCode: 'uncaught',
        summary: _firstLine(errorText, 'uncaught'),
        details: '$errorText\n$stack',
      );
    } catch (_) {
    } finally {
      _recording = false;
    }
  }

  void _recordInternal({
    required String source,
    required String reasonCode,
    required String summary,
    required String details,
  }) {
    final now = _now();
    final id = '${now.microsecondsSinceEpoch}-${_idCounter++}';
    final entry = ErrorLogEntry(
      id: id,
      timestamp: now,
      source: source,
      reasonCode: reasonCode,
      summary: _cap(summary.trim().isEmpty ? source : summary, maxSummaryChars),
      details: _cap(details, maxDetailChars),
      version: _version,
    );
    if (_logDir == null) {
      if (_knownIds.add(entry.id)) {
        _buffer.add(entry);
        while (_buffer.length > _maxBufferedEntries) {
          final removed = _buffer.removeAt(0);
          _knownIds.remove(removed.id);
        }
      }
      return;
    }
    _appendSync(entry);
  }

  void _appendSync(ErrorLogEntry entry) {
    final file = _dartFile;
    if (file == null || !_knownIds.add(entry.id)) return;
    try {
      file.writeAsStringSync(
        '${jsonEncode(entry.toJson())}\n',
        mode: FileMode.append,
        flush: true,
      );
      _lineCount++;
      if (_lineCount > maxEntries) {
        _compactSync(file);
      }
    } catch (_) {
      // Storage full or unavailable: never throw into an error handler.
    }
  }

  /// Atomically drops old lines, keeping only the newest [maxEntries].
  void _compactSync(File file) {
    final byId = <String, ErrorLogEntry>{};
    try {
      for (final line in file.readAsLinesSync()) {
        final entry = _entryFromLine(line);
        if (entry != null) byId[entry.id] = entry;
      }
    } catch (_) {
      return;
    }
    final sorted = byId.values.toList()..sort(_newestFirst);
    final kept = sorted.take(maxEntries).toList();
    final tmp = File('${file.path}.tmp');
    final content = kept.isEmpty
        ? ''
        : '${kept.map((e) => jsonEncode(e.toJson())).join('\n')}\n';
    try {
      tmp.writeAsStringSync(content, flush: true);
      tmp.renameSync(file.path);
      _lineCount = kept.length;
      _knownIds
        ..clear()
        ..addAll(kept.map((e) => e.id))
        ..addAll(_buffer.map((e) => e.id));
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {
        // Ignore temp cleanup failure.
      }
    }
  }

  static ErrorLogEntry? _entryFromLine(String line) {
    if (line.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map) return ErrorLogEntry.fromJson(decoded);
    } catch (_) {
      // Malformed or partially written line — skip it.
    }
    return null;
  }

  static int _newestFirst(ErrorLogEntry a, ErrorLogEntry b) {
    final byTime = b.timestamp.compareTo(a.timestamp);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  }

  /// Loads local + native entries, newest first, bounded by [maxEntries].
  Future<List<ErrorLogEntry>> loadEntries() async {
    await initialize();
    try {
      await _clearFuture;
    } catch (_) {
      // Clear never propagates errors, but do not block loading if it does.
    }

    final local = <ErrorLogEntry>[];
    final file = _dartFile;
    try {
      if (file != null && file.existsSync()) {
        for (final line in file.readAsLinesSync()) {
          final entry = _entryFromLine(line);
          if (entry != null) local.add(entry);
        }
      }
    } catch (_) {
      // Unreadable file — still return any buffered/native entries.
    }
    local.addAll(_buffer);

    final nativeUncaught = <ErrorLogEntry>[];
    final nativeExits = <ErrorLogEntry>[];
    if (_isAndroidPlatform()) {
      nativeUncaught.addAll(await _readNativeUncaught());
      nativeExits.addAll(await _readNativeExits());
    }

    // Prefer local entries when ids collide across sources. Local entries were
    // cleared synchronously by clear(), so the timestamp watermark applies only
    // to native history that clearNativeLogs or the OS owns.
    final byId = <String, ErrorLogEntry>{};
    for (final entry in local) {
      byId.putIfAbsent(entry.id, () => entry);
    }
    for (final entry in [...nativeUncaught, ...nativeExits]) {
      if (entry.timestamp.millisecondsSinceEpoch <= _clearedAtMs) continue;
      byId.putIfAbsent(entry.id, () => entry);
    }
    final merged = byId.values.toList()..sort(_newestFirst);
    return merged.take(maxEntries).toList();
  }

  Future<List<ErrorLogEntry>> _readNativeUncaught() async {
    try {
      final result = await channel.invokeMethod<Object?>('readNativeLogs');
      final entries = <ErrorLogEntry>[];
      if (result is List) {
        for (final item in result) {
          if (item is! Map) continue;
          final id = _stringField(item['id']);
          final summary = _stringField(item['summary']);
          final details = _stringField(item['details']);
          final mapVersion = _stringField(item['version']);
          entries.add(
            ErrorLogEntry(
              id: id.isEmpty
                  ? 'native-uncaught-${item['timestamp']}-$summary'
                  : id,
              timestamp: _nativeTimestamp(item['timestamp']),
              source: 'android_uncaught',
              reasonCode: _stringField(item['reasonCode']).isNotEmpty
                  ? _stringField(item['reasonCode'])
                  : (_stringField(item['reason']).isNotEmpty
                        ? _stringField(item['reason'])
                        : 'jvm_uncaught'),
              summary: _cap(
                summary.isEmpty ? details : summary,
                maxSummaryChars,
              ),
              details: _cap(details, maxDetailChars),
              version: mapVersion.isEmpty ? _version : mapVersion,
            ),
          );
        }
      }
      return entries;
    } catch (_) {
      // MissingPluginException, PlatformException or malformed payload.
      return const [];
    }
  }

  Future<List<ErrorLogEntry>> _readNativeExits() async {
    try {
      final result = await channel.invokeMethod<Object?>('readExitLogs');
      final entries = <ErrorLogEntry>[];
      if (result is List) {
        for (final item in result) {
          if (item is! Map) continue;
          final reason = _stringField(item['reason']).isNotEmpty
              ? _stringField(item['reason'])
              : _stringField(item['reasonCode']);
          final description = _stringField(item['description']);
          final trace = _stringField(item['trace']);
          final text = [
            if (description.isNotEmpty) description,
            if (trace.isNotEmpty) trace,
          ].join('\n');
          final reasonCode = reason.isEmpty ? 'unknown' : reason;
          entries.add(
            ErrorLogEntry(
              id: _stringField(item['id']).isEmpty
                  ? 'android-exit-${item['timestamp']}'
                  : _stringField(item['id']),
              timestamp: _nativeTimestamp(item['timestamp']),
              source: 'android_exit',
              reasonCode: reasonCode,
              summary: _cap(reasonCode, maxSummaryChars),
              details: _cap(text.isEmpty ? reasonCode : text, maxDetailChars),
              // OS exit history can predate an app update; label with the
              // version cached now unless the native record carries one.
              version: _stringField(item['version']).isEmpty
                  ? _version
                  : _stringField(item['version']),
            ),
          );
        }
      }
      return entries;
    } catch (_) {
      return const [];
    }
  }

  static DateTime _nativeTimestamp(Object? value) {
    final ms = ErrorLogEntry._timestampMsFrom(value);
    return DateTime.fromMillisecondsSinceEpoch(
      ms > 0 ? ms : DateTime.now().millisecondsSinceEpoch,
    );
  }

  static String _stringField(Object? value) => value is String ? value : '';

  /// Clears local files and sets a watermark hiding OS-owned exit history.
  Future<void> clear() {
    // Local reset runs synchronously with the caller's intent, before any async
    // gap, so errors recorded after clear() are never deleted by this clear.
    _clearedAtMs = _now().millisecondsSinceEpoch;
    _buffer.clear();
    _lineCount = 0;
    _knownIds.clear();
    final file = _dartFile;
    try {
      if (file != null && file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {
      try {
        file?.writeAsStringSync('', flush: true);
      } catch (_) {
        // Ignore file cleanup failure.
      }
    }
    final watermark = _clearedAtMs;
    final previous = _clearFuture;
    final next = previous
        .catchError((_) {})
        .then((_) => _clearInternal(watermark));
    _clearFuture = next.catchError((_) {});
    return next;
  }

  Future<void> _clearInternal(int watermark) async {
    try {
      final prefs = _prefs ?? await _preferencesLoader();
      _prefs = prefs;
      await prefs.setInt(clearedAtPreferenceKey, watermark);
    } catch (_) {
      // Persist best-effort; in-memory watermark already applies.
    }
    try {
      await channel.invokeMethod<void>('clearNativeLogs');
    } catch (_) {
      // Non-Android platforms and tests without a native handler.
    }
  }

  /// Pure deterministic plain-text rendering for copy/export.
  String formatEntriesForExport(List<ErrorLogEntry> entries) {
    final blocks = <String>[];
    for (final entry in entries) {
      final block = StringBuffer()
        ..writeln('timestamp=${formatTimestamp(entry.timestamp)}')
        ..writeln('source=${entry.source} reason=${entry.reasonCode}')
        ..writeln('version=${entry.version}')
        ..writeln('summary=${entry.summary}')
        ..write(entry.details);
      blocks.add(block.toString());
    }
    return blocks.join('\n\n----------------------------------------\n\n');
  }

  static String formatTimestamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    final year = time.year.toString().padLeft(4, '0');
    return '$year-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }

  String _firstLine(String text, String fallback) {
    for (final line in const LineSplitter().convert(text)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return _cap(trimmed, maxSummaryChars);
    }
    return _cap(fallback, maxSummaryChars);
  }

  static String _cap(String text, int max) {
    if (max <= 0) return '';
    return text.length <= max ? text : text.substring(0, max);
  }
}
