//
//  location_detail_view.dart
//
//  Read-only map screen for a received location / venue message. Uses native
//  Apple Maps on iOS and flutter_map + OpenStreetMap elsewhere, matching the
//  sender-side location picker stack.
//

import 'dart:async';
import 'dart:io';

import 'package:apple_maps_flutter/apple_maps_flutter.dart' as amap;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/map_credit.dart';
import '../../components/ui_components.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/date_text.dart';
import '../reverse_geocode.dart';

/// How long a live location goes on: "Until 15:00", or that it has ended.
String liveLocationStatus(MessageLocation location) {
  final until = location.liveUntil ?? 0;
  if (until == 0) return AppStrings.t(AppStringKeys.liveLocationNoEnd);
  if (until * 1000 <= DateTime.now().millisecondsSinceEpoch) {
    return AppStrings.t(AppStringKeys.liveLocationEnded);
  }
  return AppStrings.t(AppStringKeys.liveLocationUntil, {
    'value1': DateText.separatorLabel(until),
  });
}

class LocationDetailView extends StatefulWidget {
  const LocationDetailView({
    super.key,
    required this.location,
    this.chatId,
    this.messageId,
  });

  final MessageLocation location;

  /// The message it came with, so a live location keeps moving on this page.
  final int? chatId;
  final int? messageId;

  @override
  State<LocationDetailView> createState() => _LocationDetailViewState();
}

class _LocationDetailViewState extends State<LocationDetailView> {
  final MapController _map = MapController();
  late MessageLocation _location = widget.location;
  StreamSubscription<Map<String, dynamic>>? _updates;
  String _resolvedAddress = '';
  bool _geocoding = false;

  LatLng get _point => LatLng(_location.latitude, _location.longitude);

  String get _title {
    final t = _location.title?.trim();
    if (t != null && t.isNotEmpty) return t;
    final resolved = _resolvedAddress.trim();
    if (resolved.isNotEmpty) return resolved.split(RegExp('[,，]')).first.trim();
    return AppStrings.t(
      _location.isLive
          ? AppStringKeys.liveLocation
          : AppStringKeys.composerLocation,
    );
  }

  String get _subtitle {
    final address = _location.address?.trim();
    if (address != null && address.isNotEmpty) return address;
    return _resolvedAddress.trim();
  }

  @override
  void initState() {
    super.initState();
    if (_location.isLive) {
      _updates = TdClient.shared
          .updatesOf('updateMessageContent')
          .listen(_follow);
    }
    if ((_location.title?.trim().isEmpty ?? true) ||
        (_location.address?.trim().isEmpty ?? true)) {
      unawaited(_reverseGeocode());
    }
  }

  void _follow(Map<String, dynamic> update) {
    if (update.int64('chat_id') != widget.chatId ||
        update.int64('message_id') != widget.messageId) {
      return;
    }
    final next = TDParse.locationAttachment(update.obj('new_content'));
    if (next == null || !mounted) return;
    setState(() => _location = next);
    if (!Platform.isIOS) _map.move(_point, _map.camera.zoom);
    unawaited(_reverseGeocode());
  }

  @override
  void dispose() {
    unawaited(_updates?.cancel());
    _map.dispose();
    super.dispose();
  }

  Future<void> _reverseGeocode() async {
    setState(() => _geocoding = true);
    final address = await reverseGeocode(
      _location.latitude,
      _location.longitude,
    );
    if (!mounted) return;
    setState(() {
      _resolvedAddress = address;
      _geocoding = false;
    });
  }

  Widget _mapWidget() {
    if (Platform.isIOS) {
      return amap.AppleMap(
        initialCameraPosition: amap.CameraPosition(
          target: amap.LatLng(_point.latitude, _point.longitude),
          zoom: 16,
        ),
        rotateGesturesEnabled: false,
        pitchGesturesEnabled: false,
        annotations: {
          amap.Annotation(
            annotationId: amap.AnnotationId('location'),
            position: amap.LatLng(_point.latitude, _point.longitude),
            infoWindow: amap.InfoWindow(
              title: _title,
              snippet: _subtitle.isEmpty ? null : _subtitle,
            ),
          ),
        },
      );
    }
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _point,
        initialZoom: 16,
        interactionOptions: const InteractionOptions(
          flags:
              InteractiveFlag.drag |
              InteractiveFlag.flingAnimation |
              InteractiveFlag.pinchMove |
              InteractiveFlag.pinchZoom |
              InteractiveFlag.doubleTapZoom |
              InteractiveFlag.doubleTapDragZoom |
              InteractiveFlag.scrollWheelZoom,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'ad.neko.mithka',
        ),
        const MapCredit(),
        MarkerLayer(
          markers: [
            Marker(
              point: _point,
              width: 42,
              height: 42,
              alignment: Alignment.topCenter,
              child: AppIcon(
                HeroAppIcons.locationPin,
                size: 38,
                color: AppTheme.brand,
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.background,
      body: Column(
        children: [
          NavHeader(
            title: AppStrings.t(
              _location.isLive
                  ? AppStringKeys.liveLocation
                  : AppStringKeys.composerLocation,
            ),
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(child: _mapWidget()),
          Container(
            width: double.infinity,
            color: c.card,
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              14 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(
                  HeroAppIcons.locationPin,
                  size: 20,
                  color: AppTheme.brand,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _geocoding && _subtitle.isEmpty
                            ? AppStrings.t(
                                AppStringKeys.locationDetailFetchingLocation,
                              )
                            : (_subtitle.isEmpty
                                  ? '${_location.latitude.toStringAsFixed(6)}, ${_location.longitude.toStringAsFixed(6)}'
                                  : _subtitle),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: c.textSecondary),
                      ),
                      if (_location.isLive) ...[
                        const SizedBox(height: 4),
                        Text(
                          liveLocationStatus(_location),
                          style: TextStyle(
                            fontSize: 13,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
