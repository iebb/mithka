import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'app_interactive_surface.dart';

/// Names the source of the map, as its licence asks. A layer of a `FlutterMap`.
class MapCredit extends StatelessWidget {
  const MapCredit({super.key});

  static final Uri _licence = Uri.parse(
    'https://www.openstreetmap.org/copyright',
  );

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomLeft,
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: AppInteractiveSurface(
        onTap: () => unawaited(
          launchUrl(_licence, mode: LaunchMode.externalApplication),
        ),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            // The map stays light in dark mode.
            color: const Color(0xD9FFFFFF),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(
            AppStrings.t(AppStringKeys.mapCredit),
            style: const TextStyle(fontSize: 10, color: Color(0xFF333333)),
          ),
        ),
      ),
    ),
  );
}
