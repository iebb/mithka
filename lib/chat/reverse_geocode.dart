import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import '../l10n/app_localizations.dart';

/// Languages to name a place in, best first: the app's own, then English.
String geocodeLanguages(Locale locale) => {
  if (locale.scriptCode case final script?) '${locale.languageCode}-$script',
  locale.languageCode,
  'en',
}.join(',');

/// Best-effort OSM Nominatim address of a point, or empty when there is none.
Future<String> reverseGeocode(double latitude, double longitude) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(
      Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': latitude.toStringAsFixed(6),
        'lon': longitude.toStringAsFixed(6),
        'accept-language': geocodeLanguages(AppStrings.currentLocale),
        'zoom': '18',
      }),
    );
    request.headers.set(HttpHeaders.userAgentHeader, 'Mithka/1.0');
    final response = await request.close();
    final json = jsonDecode(await response.transform(utf8.decoder).join());
    return (json is Map ? json['display_name'] as String? : null) ?? '';
  } catch (_) {
    return '';
  } finally {
    client.close();
  }
}
