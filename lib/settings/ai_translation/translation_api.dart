//
//  translation_api.dart
//
//  Lightweight clients for optional third-party message translation providers.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'google_translate_defaults.dart';
import 'translation_controller.dart';

class NativeTranslationApi {
  const NativeTranslationApi._();

  static const _channel = MethodChannel('mithka/native_translation');

  static Future<Set<TranslationProvider>> availableProviders() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('capabilities');
      final values = raw?.whereType<String>().toSet() ?? const <String>{};
      return TranslationProvider.selectableProviders
          .where((provider) => values.contains(provider.storageValue))
          .toSet();
    } on PlatformException {
      return const <TranslationProvider>{};
    } on MissingPluginException {
      return const <TranslationProvider>{};
    }
  }

  static Future<String> translate({
    required String text,
    required String sourceLanguageCode,
    required String targetLanguageCode,
  }) async {
    var source = sourceLanguageCode;
    if (TranslationController.normalizeLanguageCode(source) == null ||
        source == 'auto' ||
        source == 'autodetect') {
      source = (await identifyLanguage(text))?.languageCode ?? source;
    }
    try {
      final translated = await _channel
          .invokeMethod<String>('translate', {
            'text': text,
            'sourceLanguageCode': source,
            'targetLanguageCode': targetLanguageCode,
          })
          .timeout(
            const Duration(seconds: 60),
            onTimeout: () => throw TranslationApiException(
              AppStrings.t(AppStringKeys.translationNativeCancelledOrTimedOut),
            ),
          );
      if (translated == null || translated.isEmpty) {
        throw TranslationApiException(
          AppStrings.t(AppStringKeys.translationNativeNoResult),
        );
      }
      return translated;
    } on PlatformException catch (e) {
      throw TranslationApiException(e.message ?? e.code);
    }
  }

  static Future<DetectedTranslationLanguage?> identifyLanguage(
    String text,
  ) async {
    final sample = text.trim();
    if (sample.isEmpty) return null;
    try {
      final value = await _channel.invokeMethod<Object?>('identifyLanguage', {
        'text': sample.length > 256 ? sample.substring(0, 256) : sample,
      });
      final rawCode = value is Map
          ? value['languageCode']?.toString()
          : value?.toString();
      final normalized = TranslationController.normalizeLanguageCode(rawCode);
      if (normalized == null || normalized == 'und') return null;
      final rawConfidence = value is Map ? value['confidence'] : null;
      final confidence = switch (rawConfidence) {
        num() => rawConfidence.toDouble(),
        String() => double.tryParse(rawConfidence),
        _ => null,
      };
      return DetectedTranslationLanguage(
        languageCode: normalized,
        confidence: (confidence ?? 1).clamp(0, 1),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

class DetectedTranslationLanguage {
  const DetectedTranslationLanguage({
    required this.languageCode,
    required this.confidence,
  });

  final String languageCode;
  final double confidence;
}

@visibleForTesting
List<Object> buildGoogleTranslateRequestBody(
  String text,
  String source,
  String target,
) => [
  [
    [text],
    source == 'autodetect' ? 'auto' : source,
    target,
  ],
  'wt_lib',
];

@visibleForTesting
String parseGoogleTranslateResponse(Object? decoded) {
  if (decoded is List && decoded.isNotEmpty && decoded.first is List) {
    final translations = (decoded.first as List).whereType<String>().toList();
    if (translations.isNotEmpty) return translations.join('\n');
  }
  throw TranslationApiException(
    AppStrings.t(AppStringKeys.translationServiceInvalidResponse),
  );
}

@visibleForTesting
String parseGoogleGtxResponse(Object? decoded) {
  if (decoded is List && decoded.isNotEmpty && decoded.first is List) {
    final translated = StringBuffer();
    for (final segment in decoded.first as List) {
      if (segment is List && segment.isNotEmpty && segment.first is String) {
        translated.write(segment.first as String);
      }
    }
    if (translated.isNotEmpty) return translated.toString();
  }
  throw TranslationApiException(
    AppStrings.t(AppStringKeys.translationServiceInvalidResponse),
  );
}

@visibleForTesting
Map<String, Object> buildGoogleCloudTranslateRequestBody(
  String text,
  String source,
  String target,
) => {
  'q': text,
  if (source != 'autodetect' && source != 'auto') 'source': source,
  'target': target,
  'format': 'text',
};

@visibleForTesting
String parseGoogleCloudTranslateResponse(Object? decoded) {
  if (decoded is Map && decoded['data'] is Map) {
    final translations = (decoded['data'] as Map)['translations'];
    if (translations is List) {
      final values = <String>[
        for (final translation in translations)
          if (translation is Map && translation['translatedText'] is String)
            translation['translatedText'] as String,
      ];
      if (values.isNotEmpty) return values.join('\n');
    }
  }
  throw TranslationApiException(
    AppStrings.t(AppStringKeys.translationServiceInvalidResponse),
  );
}

typedef GoogleTranslateJsonRequest =
    Future<Object?> Function({
      required String method,
      required Uri uri,
      required Object? body,
      required String contentType,
      required Map<String, String> headers,
    });

/// Google translation transports shared by the built-in public client and
/// user-configured Cloud Translation Basic providers.
class GoogleTranslationApi {
  GoogleTranslationApi({
    GoogleTranslateJsonRequest? request,
    int Function(int max)? randomIndex,
  }) : _request = request ?? _defaultRequest,
       _randomIndex = randomIndex ?? Random.secure().nextInt;

  static final _publicHtmlUri = Uri.https(
    'translate-pa.googleapis.com',
    '/v1/translateHtml',
  );
  static final _cloudTranslateUri = Uri.https(
    'translation.googleapis.com',
    '/language/translate/v2',
  );

  // Public client key used by the embedded Google Translate web client and by
  // go_translate v1.0.6. It is intentionally shipped with clients rather than
  // being a user or server credential.
  static const _publicHtmlApiKey = 'AIzaSyATBXajvzQLTDHEQbcpq0Ihe0vWDHmO520';

  final GoogleTranslateJsonRequest _request;
  final int Function(int max) _randomIndex;

  Future<String> translatePublic({
    required String text,
    required String source,
    required String target,
  }) async {
    try {
      final decoded = await _request(
        method: 'POST',
        uri: _publicHtmlUri,
        body: buildGoogleTranslateRequestBody(text, source, target),
        contentType: 'application/json+protobuf',
        headers: {
          'User-Agent': _randomValue(googleTranslateDefaultUserAgents),
          'X-Goog-API-Key': _publicHtmlApiKey,
        },
      );
      return parseGoogleTranslateResponse(decoded);
    } catch (_) {
      // `DefaultServiceUrls` is a pool for the package's keyless GTX client,
      // not for the fixed translateHtml endpoint. Match that split while using
      // GTX as the public client's fallback when the well-known key stops.
      final host = _randomValue(googleTranslateDefaultServiceUrls);
      final decoded = await _request(
        method: 'GET',
        uri: Uri.https(host, '/translate_a/single', {
          'client': 'gtx',
          'sl': 'auto',
          'dt': 't',
          'tl': target,
          'q': text,
        }),
        body: null,
        contentType: 'application/json',
        headers: {'User-Agent': _randomValue(googleTranslateDefaultUserAgents)},
      );
      return parseGoogleGtxResponse(decoded);
    }
  }

  Future<String> translateCloud({
    required String text,
    required String source,
    required String target,
    required String apiKey,
  }) async {
    final normalizedKey = apiKey.trim();
    if (normalizedKey.isEmpty) {
      throw const FormatException('A Google Cloud API key is required.');
    }
    final decoded = await _request(
      method: 'POST',
      uri: _cloudTranslateUri,
      body: buildGoogleCloudTranslateRequestBody(text, source, target),
      contentType: 'application/json',
      // Google recommends the header over `?key=` so credentials do not enter
      // URL logs or histories.
      headers: {'X-Goog-Api-Key': normalizedKey},
    );
    return parseGoogleCloudTranslateResponse(decoded);
  }

  T _randomValue<T>(List<T> values) => values[_randomIndex(values.length)];

  static Future<Object?> _defaultRequest({
    required String method,
    required Uri uri,
    required Object? body,
    required String contentType,
    required Map<String, String> headers,
  }) {
    if (method == 'GET') {
      return ThirdPartyTranslationApi._getJsonValue(uri, headers: headers);
    }
    return ThirdPartyTranslationApi._postJsonValue(
      uri,
      body!,
      contentType: contentType,
      headers: headers,
    );
  }
}

class ThirdPartyTranslationApi {
  const ThirdPartyTranslationApi._();

  static final _google = GoogleTranslationApi();

  static Future<String> translate({
    required TranslationProvider provider,
    required String text,
    required String sourceLanguageCode,
    required String targetLanguageCode,
    required String lingvaEndpoint,
    required String libreTranslateEndpoint,
    required String libreTranslateApiKey,
  }) {
    final source = _sourceLanguage(sourceLanguageCode);
    final target = _apiLanguage(targetLanguageCode);
    return switch (provider) {
      TranslationProvider.iosSystem ||
      TranslationProvider.androidMlKit => throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationNativeNoExternalApi),
      ),
      TranslationProvider.googleTranslate => _translateGoogle(
        text,
        source,
        target,
      ),
      TranslationProvider.myMemory => _translateMyMemory(text, source, target),
      TranslationProvider.lingva => _translateLingva(
        text,
        source,
        target,
        lingvaEndpoint,
      ),
      TranslationProvider.libreTranslate => _translateLibreTranslate(
        text,
        source,
        target,
        libreTranslateEndpoint,
        libreTranslateApiKey,
      ),
      TranslationProvider.tdlib => throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationInternalNoExternalApi),
      ),
    };
  }

  static Future<String> _translateGoogle(
    String text,
    String source,
    String target,
  ) => _google.translatePublic(text: text, source: source, target: target);

  static Future<String> translateGoogleCloud({
    required String text,
    required String sourceLanguageCode,
    required String targetLanguageCode,
    required String apiKey,
  }) {
    return _google.translateCloud(
      text: text,
      source: _sourceLanguage(sourceLanguageCode),
      target: _apiLanguage(targetLanguageCode),
      apiKey: apiKey,
    );
  }

  static Future<String> _translateMyMemory(
    String text,
    String source,
    String target,
  ) async {
    final chunks = _chunksByUtf8Bytes(text, 480);
    final translated = <String>[];
    for (final chunk in chunks) {
      final uri = Uri.https('api.mymemory.translated.net', '/get', {
        'q': chunk,
        'langpair': '$source|$target',
      });
      final json = await _getJson(uri);
      final responseData = json['responseData'];
      final value = responseData is Map
          ? responseData['translatedText']?.toString()
          : null;
      if (value == null || value.isEmpty) {
        throw TranslationApiException(
          AppStrings.t(AppStringKeys.translationMyMemoryNoResult),
        );
      }
      translated.add(value);
    }
    return translated.join('\n');
  }

  static Future<String> _translateLingva(
    String text,
    String source,
    String target,
    String endpoint,
  ) async {
    final base = _endpointUri(
      endpoint.isEmpty ? TranslationController.defaultLingvaEndpoint : endpoint,
    );
    final chunks = _chunksByRunes(text, 1500);
    final translated = <String>[];
    for (final chunk in chunks) {
      final uri = _appendPath(base, ['api', 'v1', source, target, chunk]);
      final json = await _getJson(uri);
      final value = json['translation']?.toString();
      if (value == null || value.isEmpty) {
        throw TranslationApiException(
          AppStrings.t(AppStringKeys.translationLingvaNoResult),
        );
      }
      translated.add(value);
    }
    return translated.join('\n');
  }

  static Future<String> _translateLibreTranslate(
    String text,
    String source,
    String target,
    String endpoint,
    String apiKey,
  ) async {
    if (endpoint.trim().isEmpty) {
      throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationLibreTranslateUrlRequired),
      );
    }
    final uri = _appendPath(_endpointUri(endpoint), ['translate']);
    final body = <String, Object>{
      'q': text,
      'source': source,
      'target': target,
      'format': 'text',
    };
    if (apiKey.trim().isNotEmpty) body['api_key'] = apiKey.trim();
    final json = await _postJson(uri, body);
    final value = json['translatedText']?.toString();
    if (value == null || value.isEmpty) {
      throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationLibreTranslateNoResult),
      );
    }
    return value;
  }

  static String _sourceLanguage(String languageCode) {
    final normalized = TranslationController.normalizeLanguageCode(
      languageCode,
    );
    if (normalized == null || normalized == 'auto') return 'autodetect';
    return _apiLanguage(normalized);
  }

  static String _apiLanguage(String code) {
    final lower = code.toLowerCase();
    if (lower == 'zh' || lower == 'zh-hans' || lower == 'zh-cn') {
      return 'zh-CN';
    }
    if (lower == 'zh-hant' || lower == 'zh-tw' || lower == 'zh-hk') {
      return 'zh-TW';
    }
    return lower.split('-').first;
  }

  static Uri _endpointUri(String endpoint) {
    final normalized = TranslationController.normalizeEndpoint(endpoint);
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationServiceUrlInvalid),
      );
    }
    return uri;
  }

  static Uri _appendPath(Uri base, List<String> segments) {
    final existing = base.pathSegments.where((s) => s.isNotEmpty).toList();
    return base.replace(pathSegments: [...existing, ...segments]);
  }

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final decoded = await _getJsonValue(uri);
    if (decoded is! Map<String, dynamic>) {
      throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationServiceInvalidResponse),
      );
    }
    return decoded;
  }

  static Future<Object?> _getJsonValue(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient();
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, ContentType.json.mimeType);
      for (final header in headers.entries) {
        request.headers.set(header.key, header.value);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      return await _decodeJsonValue(response);
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>> _postJson(
    Uri uri,
    Map<String, Object> body,
  ) async {
    final decoded = await _postJsonValue(uri, body);
    if (decoded is! Map<String, dynamic>) {
      throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationServiceInvalidResponse),
      );
    }
    return decoded;
  }

  static Future<Object?> _postJsonValue(
    Uri uri,
    Object body, {
    String contentType = 'application/json',
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient();
    try {
      final request = await client
          .postUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.contentTypeHeader, contentType);
      request.headers.set(HttpHeaders.acceptHeader, ContentType.json.mimeType);
      for (final header in headers.entries) {
        request.headers.set(header.key, header.value);
      }
      request.write(jsonEncode(body));
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      return await _decodeJsonValue(response);
    } finally {
      client.close(force: true);
    }
  }

  static Future<Object?> _decodeJsonValue(HttpClientResponse response) async {
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TranslationApiException(
        AppStrings.t(AppStringKeys.translationServiceReturnedStatus, {
          'value1': response.statusCode,
        }),
      );
    }
    return jsonDecode(body);
  }

  static List<String> _chunksByUtf8Bytes(String text, int maxBytes) {
    final chunks = <String>[];
    final buffer = StringBuffer();
    var bytes = 0;
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      final length = utf8.encode(char).length;
      if (buffer.isNotEmpty && bytes + length > maxBytes) {
        chunks.add(buffer.toString());
        buffer.clear();
        bytes = 0;
      }
      buffer.write(char);
      bytes += length;
    }
    if (buffer.isNotEmpty) chunks.add(buffer.toString());
    return chunks;
  }

  static List<String> _chunksByRunes(String text, int maxRunes) {
    final chunks = <String>[];
    final buffer = StringBuffer();
    var count = 0;
    for (final rune in text.runes) {
      if (buffer.isNotEmpty && count >= maxRunes) {
        chunks.add(buffer.toString());
        buffer.clear();
        count = 0;
      }
      buffer.write(String.fromCharCode(rune));
      count++;
    }
    if (buffer.isNotEmpty) chunks.add(buffer.toString());
    return chunks;
  }
}

class TranslationApiException implements Exception {
  TranslationApiException(this.message);

  final String message;

  @override
  String toString() => message;
}
