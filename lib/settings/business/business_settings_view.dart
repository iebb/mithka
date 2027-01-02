import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../chat/composer/location_picker_view.dart';
import '../../chat/stickers/sticker_item.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/app_wheel.dart';
import '../../components/confirm_dialog.dart';
import '../../components/empty_state.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../profile/emoji_status_picker.dart';
import '../../tdlib/edited_formatted_text.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import 'business_service.dart';
import 'business_tools_views.dart';

/// Telegram Business settings which belong to the current account. The data is
/// sourced from `userFullInfo.business_info`, so the editor never relies on a
/// locally cached business profile.
class BusinessSettingsView extends StatefulWidget {
  const BusinessSettingsView({super.key});

  @override
  State<BusinessSettingsView> createState() => _BusinessSettingsViewState();
}

class _BusinessSettingsViewState extends State<BusinessSettingsView> {
  final TdClient _client = TdClient.shared;
  final BusinessService _businessService = BusinessService();
  Map<String, dynamic>? _location;
  Map<String, dynamic>? _openingHours;
  Map<String, dynamic>? _startPage;
  Map<String, dynamic>? _greetingMessage;
  Map<String, dynamic>? _awayMessage;
  BusinessCapabilities? _capabilities;
  int _emojiStatusId = 0;
  bool _loading = true;
  bool _failed = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await _client.query({'@type': 'getMe'});
      final id = me.int64('id');
      if (id == null) return;
      Map<String, dynamic>? business;
      try {
        final full = await _client.query({
          '@type': 'getUserFullInfo',
          'user_id': id,
        });
        business = full.obj('business_info');
        _loaded = true;
      } catch (_) {
        // Hours, location or messages that did not load must not look unset:
        // saving over them would lose the real ones.
        if (!_loaded) {
          _failed = true;
          return;
        }
      }
      BusinessCapabilities? capabilities;
      try {
        capabilities = await _businessService.capabilities();
      } catch (_) {
        // Keep all editing controls capability-gated if TDLib can't describe
        // the feature set for this account.
      }
      if (!mounted) return;
      setState(() {
        _location = business?.obj('location');
        _openingHours = business?.obj('opening_hours');
        _startPage = business?.obj('start_page');
        _greetingMessage = business?.obj('greeting_message_settings');
        _awayMessage = business?.obj('away_message_settings');
        _capabilities = capabilities;
        _emojiStatusId = TDParse.emojiStatusCustomEmojiId(
          me.obj('emoji_status'),
        );
      });
    } catch (_) {
      // Requests below will surface a useful TDLib error through a toast.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _supports(String feature) => _capabilities?.supports(feature) ?? false;

  Future<void> _open(Widget view, {required String feature}) async {
    final capabilities = _capabilities;
    if (capabilities == null || !capabilities.supports(feature)) {
      showToast(
        context,
        AppStrings.t(
          AppStringKeys
              .businessSettingsThisBusinessFeatureIsUnavailableInThisBuild,
        ),
      );
      return;
    }
    if (!capabilities.isPremium) {
      showToast(
        context,
        AppStrings.t(
          AppStringKeys
              .businessSettingsTelegramPremiumIsRequiredForBusinessTools,
        ),
      );
      return;
    }
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => view));
    if (changed == true) await _load();
  }

  String get _locationSummary {
    final address = _location?.str('address')?.trim() ?? '';
    return address.isEmpty
        ? AppStrings.t(AppStringKeys.businessSettingsNotSet)
        : address;
  }

  String get _hoursSummary {
    final hours = _openingHours;
    final intervals = hours?.objects('opening_hours') ?? const [];
    if (hours == null || intervals.isEmpty) {
      return AppStrings.t(AppStringKeys.businessSettingsNotSet);
    }
    if (intervals.length == 1 &&
        intervals.first.integer('start_minute') == 0 &&
        intervals.first.integer('end_minute') == _minutesPerWeek) {
      return AppStrings.t(AppStringKeys.businessSettingsAlwaysOpen);
    }
    return AppStrings.t(AppStringKeys.businessSettingsHoursSet);
  }

  String get _startPageSummary {
    final title = _startPage?.str('title')?.trim() ?? '';
    return title.isEmpty
        ? AppStrings.t(AppStringKeys.businessSettingsNotSet)
        : title;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.businessSettingsTitle),
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _failed
          ? AppEmptyState.failed(onRetry: _retry)
          : SettingsListView(
              children: [
                if (_capabilities?.isPremium == false) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.brand.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(
                        color: AppTheme.brand.withValues(alpha: 0.24),
                        width: 0.5,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppIcon(
                          HeroAppIcons.star,
                          size: 19,
                          color: AppTheme.brand,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            AppStrings.t(
                              AppStringKeys
                                  .businessSettingsTelegramBusinessToolsRequireTelegramPremiumYourProfile,
                            ),
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                const SettingsSectionHeader(
                  AppStringKeys.businessSettingsProfile,
                ),
                _card([
                  if (_supports('businessFeatureLocation'))
                    _row(
                      HeroAppIcons.locationDot,
                      const Color(0xFFFF7A2F),
                      AppStringKeys.businessSettingsLocation,
                      _locationSummary,
                      () => _open(
                        _BusinessLocationView(initial: _location),
                        feature: 'businessFeatureLocation',
                      ),
                    ),
                  if (_supports('businessFeatureLocation') &&
                      _supports('businessFeatureOpeningHours'))
                    const SettingsDivider(),
                  if (_supports('businessFeatureOpeningHours'))
                    _row(
                      HeroAppIcons.clock,
                      const Color(0xFFFF5B50),
                      AppStringKeys.businessSettingsOpeningHours,
                      _hoursSummary,
                      () => _open(
                        _BusinessOpeningHoursView(initial: _openingHours),
                        feature: 'businessFeatureOpeningHours',
                      ),
                    ),
                  if ((_supports('businessFeatureLocation') ||
                          _supports('businessFeatureOpeningHours')) &&
                      _supports('businessFeatureStartPage'))
                    const SettingsDivider(),
                  if (_supports('businessFeatureStartPage'))
                    _row(
                      HeroAppIcons.message,
                      const Color(0xFF6D73F5),
                      AppStringKeys.businessSettingsStartPage,
                      _startPageSummary,
                      () => _open(
                        _BusinessStartPageView(initial: _startPage),
                        feature: 'businessFeatureStartPage',
                      ),
                    ),
                ]),
                const SettingsSectionHeader(
                  AppStringKeys.businessSettingsTools,
                ),
                _card([
                  if (_supports('businessFeatureQuickReplies')) ...[
                    _literalRow(
                      HeroAppIcons.message,
                      const Color(0xFF2FA96B),
                      AppStrings.t(AppStringKeys.businessToolsQuickReplies),
                      AppStrings.t(
                        AppStringKeys.businessSettingsQuickRepliesDescription,
                      ),
                      () => _open(
                        const BusinessQuickRepliesView(),
                        feature: 'businessFeatureQuickReplies',
                      ),
                    ),
                  ],
                  if (_supports('businessFeatureQuickReplies') &&
                      (_supports('businessFeatureGreetingMessage') ||
                          _supports('businessFeatureAwayMessage')))
                    const SettingsDivider(),
                  if (_supports('businessFeatureGreetingMessage')) ...[
                    _literalRow(
                      HeroAppIcons.thumbsUp,
                      const Color(0xFF19A874),
                      AppStrings.t(AppStringKeys.businessToolsGreetingMessage),
                      AppStrings.t(
                        _greetingMessage == null
                            ? AppStringKeys.groupAdminOff
                            : AppStringKeys.privacyEnabled,
                      ),
                      () => _open(
                        BusinessGreetingMessageView(initial: _greetingMessage),
                        feature: 'businessFeatureGreetingMessage',
                      ),
                    ),
                  ],
                  if (_supports('businessFeatureGreetingMessage') &&
                      _supports('businessFeatureAwayMessage'))
                    const SettingsDivider(),
                  if (_supports('businessFeatureAwayMessage')) ...[
                    _literalRow(
                      HeroAppIcons.moon,
                      const Color(0xFF675CE8),
                      AppStrings.t(AppStringKeys.businessToolsAwayMessage),
                      AppStrings.t(
                        _awayMessage == null
                            ? AppStringKeys.groupAdminOff
                            : AppStringKeys.privacyEnabled,
                      ),
                      () => _open(
                        BusinessAwayMessageView(initial: _awayMessage),
                        feature: 'businessFeatureAwayMessage',
                      ),
                    ),
                  ],
                  if ((_supports('businessFeatureQuickReplies') ||
                          _supports('businessFeatureGreetingMessage') ||
                          _supports('businessFeatureAwayMessage')) &&
                      _supports('businessFeatureAccountLinks'))
                    const SettingsDivider(),
                  if (_supports('businessFeatureAccountLinks'))
                    _row(
                      HeroAppIcons.link,
                      const Color(0xFF9B63F6),
                      AppStringKeys.businessSettingsChatLinks,
                      AppStrings.t(
                        AppStringKeys.businessSettingsChatLinksSubtitle,
                      ),
                      () => _open(
                        const _BusinessChatLinksView(),
                        feature: 'businessFeatureAccountLinks',
                      ),
                    ),
                  if ((_supports('businessFeatureQuickReplies') ||
                          _supports('businessFeatureGreetingMessage') ||
                          _supports('businessFeatureAwayMessage') ||
                          _supports('businessFeatureAccountLinks')) &&
                      _supports('businessFeatureBots'))
                    const SettingsDivider(),
                  if (_supports('businessFeatureBots'))
                    _literalRow(
                      HeroAppIcons.bot,
                      const Color(0xFF3288D6),
                      AppStrings.t(AppStringKeys.businessToolsConnectedBot),
                      AppStrings.t(
                        AppStringKeys.businessSettingsConnectedBotDescription,
                      ),
                      () => _open(
                        const BusinessConnectedBotView(),
                        feature: 'businessFeatureBots',
                      ),
                    ),
                  if ((_supports('businessFeatureQuickReplies') ||
                          _supports('businessFeatureGreetingMessage') ||
                          _supports('businessFeatureAwayMessage') ||
                          _supports('businessFeatureAccountLinks') ||
                          _supports('businessFeatureBots')) &&
                      _supports('businessFeatureEmojiStatus'))
                    const SettingsDivider(),
                  if (_supports('businessFeatureEmojiStatus'))
                    _row(
                      HeroAppIcons.star,
                      const Color(0xFF6D73F5),
                      AppStringKeys.businessSettingsEmojiStatus,
                      _emojiStatusId == 0
                          ? AppStrings.t(AppStringKeys.businessSettingsNotSet)
                          : AppStrings.t(
                              AppStringKeys.businessSettingsEmojiStatusSet,
                            ),
                      () async {
                        final capabilities = _capabilities;
                        if (capabilities?.canUse(
                              'businessFeatureEmojiStatus',
                            ) !=
                            true) {
                          showToast(
                            context,
                            AppStrings.t(
                              AppStringKeys
                                  .businessSettingsTelegramPremiumIsRequiredForBusinessTools,
                            ),
                          );
                          return;
                        }
                        await showEmojiStatusPicker(
                          context,
                          currentStatusId: _emojiStatusId,
                        );
                        await _load();
                      },
                    ),
                ]),
                if ((_capabilities?.features.isEmpty ?? true)) ...[
                  const SizedBox(height: 14),
                  Text(
                    AppStrings.t(
                      AppStringKeys
                          .businessSettingsBusinessCapabilitiesCouldNotBeLoadedForThis,
                    ),
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _card(List<Widget> children) => SettingsCard(children: children);

  Widget _row(
    AppIconData icon,
    Color iconColor,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => SettingsRow(
    title: title,
    subtitle: subtitle,
    leading: SettingsLeadingIcon(icon: icon),
    onTap: onTap,
  );

  Widget _literalRow(
    AppIconData icon,
    Color iconColor,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => SettingsRow(
    title: title,
    subtitle: subtitle,
    leading: SettingsLeadingIcon(icon: icon),
    onTap: onTap,
  );
}

const _minutesPerDay = 24 * 60;
const _minutesPerWeek = 7 * _minutesPerDay;

class _BusinessLocationView extends StatefulWidget {
  const _BusinessLocationView({this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<_BusinessLocationView> createState() => _BusinessLocationViewState();
}

class _BusinessLocationViewState extends State<_BusinessLocationView> {
  late final TextEditingController _address = TextEditingController(
    text: widget.initial?.str('address') ?? '',
  );
  double? _latitude;
  double? _longitude;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final point = widget.initial?.obj('location');
    _latitude = point?.dbl('latitude');
    _longitude = point?.dbl('longitude');
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _pickOnMap() async {
    final initial = _latitude != null && _longitude != null
        ? LatLng(_latitude!, _longitude!)
        : await resolveLocationPickerStart();
    if (!mounted) return;
    final selected = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(builder: (_) => LocationPickerView(initial: initial)),
    );
    if (selected != null && mounted) {
      setState(() {
        _latitude = selected.latitude;
        _longitude = selected.longitude;
      });
    }
  }

  Future<void> _save({bool remove = false}) async {
    if (_saving) return;
    final address = _address.text.trim();
    if (!remove && address.isEmpty) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessSettingsLocationAddressRequired),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await TdClient.shared.query({
        '@type': 'setBusinessLocation',
        'location': remove
            ? null
            : {
                '@type': 'businessLocation',
                'location': _latitude == null || _longitude == null
                    ? null
                    : {
                        '@type': 'location',
                        'latitude': _latitude,
                        'longitude': _longitude,
                      },
                'address': address,
              },
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessSettingsSaveFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStringKeys.businessSettingsLocation,
      onBack: () => Navigator.of(context).pop(),
      trailing: ListenableBuilder(
        listenable: _address,
        builder: (context, _) => SettingsHeaderAction(
          label: AppStringKeys.addMembersDone,
          working: _saving,
          enabled: _address.text.trim().isNotEmpty,
          onTap: _save,
        ),
      ),
      child: SettingsListView(
        children: [
          _editorCard(
            child: SettingsTextBox(
              controller: _address,
              hint: AppStrings.t(
                AppStringKeys.businessSettingsLocationAddressHint,
              ),
              maxLength: 96,
            ),
          ),
          const SizedBox(height: 12),
          AppInteractiveSurface(
            onTap: _pickOnMap,
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: _editorCard(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    AppIcon(
                      HeroAppIcons.locationDot,
                      size: 19,
                      color: AppTheme.brand,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _latitude == null
                            ? AppStrings.t(
                                AppStringKeys.businessSettingsSetOnMap,
                              )
                            : '${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}',
                        style: SettingsMetrics.title(c.textPrimary),
                      ),
                    ),
                    AppIcon(
                      HeroAppIcons.chevronRight,
                      size: 17,
                      color: c.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (widget.initial != null) ...[
            const SizedBox(height: 16),
            SettingsButton(
              label: AppStringKeys.businessSettingsRemoveLocation,
              kind: SettingsButtonKind.destructive,
              onTap: () async {
                final confirmed = await confirmDialog(
                  context,
                  title: AppStringKeys.businessSettingsRemoveLocation,
                  message: AppStringKeys.chatDeleteFinalWarning,
                  confirmText: AppStringKeys.businessSettingsRemoveLocation,
                  destructive: true,
                );
                if (confirmed && mounted) await _save(remove: true);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _BusinessOpeningHoursView extends StatefulWidget {
  const _BusinessOpeningHoursView({this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<_BusinessOpeningHoursView> createState() =>
      _BusinessOpeningHoursViewState();
}

class _BusinessOpeningHoursViewState extends State<_BusinessOpeningHoursView> {
  late final List<_BusinessDayHours> _days;
  final List<_BusinessTimeZone> _zones = List.of(_fallbackTimeZones);
  String _timeZoneId = 'Etc/UTC';
  bool _alwaysOpen = false;
  bool _timeZoneChosen = false;
  bool _saving = false;

  static const _dayKeys = [
    AppStringKeys.businessSettingsMonday,
    AppStringKeys.businessSettingsTuesday,
    AppStringKeys.businessSettingsWednesday,
    AppStringKeys.businessSettingsThursday,
    AppStringKeys.businessSettingsFriday,
    AppStringKeys.businessSettingsSaturday,
    AppStringKeys.businessSettingsSunday,
  ];

  @override
  void initState() {
    super.initState();
    _days = List.generate(7, (_) => _BusinessDayHours());
    final initial = widget.initial;
    final intervals = initial?.objects('opening_hours') ?? const [];
    _timeZoneId = initial?.str('time_zone_id') ?? _deviceTimeZoneId();
    _alwaysOpen =
        intervals.length == 1 &&
        intervals.first.integer('start_minute') == 0 &&
        intervals.first.integer('end_minute') == _minutesPerWeek;
    if (!_alwaysOpen) _applyIntervals(intervals);
    _loadTimeZones();
  }

  Future<void> _loadTimeZones() async {
    try {
      final result = await TdClient.shared.query({'@type': 'getTimeZones'});
      final offset = DateTime.now().timeZoneOffset.inSeconds;
      final zones = (result.objects('time_zones') ?? const [])
          .map(
            (zone) => _BusinessTimeZone(
              zone.str('id') ?? '',
              zone.str('name') ?? zone.str('id') ?? '',
              zone.integer('utc_time_offset') ?? 0,
            ),
          )
          .where((zone) => zone.id.isNotEmpty)
          .toList();
      if (!mounted || zones.isEmpty) return;
      setState(() {
        _zones
          ..clear()
          ..addAll(zones);
        if (widget.initial == null && !_timeZoneChosen) {
          // This computer's own zone, or else one with the same clock.
          final same = zones.where((zone) => zone.offset == offset);
          final own = same.where((zone) => zone.id == _timeZoneId);
          _timeZoneId =
              own.firstOrNull?.id ?? same.firstOrNull?.id ?? _timeZoneId;
        }
      });
    } catch (_) {}
  }

  void _applyIntervals(List<Map<String, dynamic>> intervals) {
    for (final interval in intervals) {
      final start = interval.integer('start_minute') ?? -1;
      final end = interval.integer('end_minute') ?? -1;
      if (start < 0 || end <= start) continue;
      final day = start ~/ _minutesPerDay;
      if (day < 0 || day > 6) continue;
      final startInDay = start % _minutesPerDay;
      final endInDay = end == _minutesPerWeek
          ? _minutesPerDay
          : end % _minutesPerDay;
      final normalizedEnd = endInDay == 0 ? _minutesPerDay : endInDay;
      if (!_days[day].enabled) {
        _days[day] = _BusinessDayHours(
          enabled: true,
          start: startInDay,
          end: normalizedEnd,
        );
      } else {
        _days[day].ranges.add(_BusinessTimeRange(startInDay, normalizedEnd));
      }
    }
  }

  Future<void> _chooseTimeZone() async {
    if (_zones.isEmpty) {
      await _loadTimeZones();
      if (!mounted) return;
      if (_zones.isEmpty) {
        showToast(context, AppStringKeys.errorGeneric);
        return;
      }
    }
    final selected = await showAppCupertinoModalPopup<_BusinessTimeZone>(
      context: context,
      builder: (context) =>
          _TimeZoneSheet(zones: _zones, selected: _timeZoneId),
    );
    if (selected != null && mounted) {
      setState(() {
        _timeZoneId = selected.id;
        _timeZoneChosen = true;
      });
    }
  }

  Future<void> _chooseMinute(int day, int rangeIndex, bool start) async {
    final value = _days[day];
    final range = value.ranges[rangeIndex];
    final current = start ? range.start : range.end;
    final selected = await showAppCupertinoModalPopup<int>(
      context: context,
      builder: (_) => _MinutePicker(initial: current, isEnd: !start),
    );
    if (selected == null || !mounted) return;
    setState(() {
      final updated = _days[day].ranges[rangeIndex];
      if (start) {
        updated.start = selected >= updated.end ? updated.end - 30 : selected;
      } else {
        updated.end = selected <= updated.start ? updated.start + 30 : selected;
      }
    });
  }

  void _addInterval(int day) {
    final value = _days[day];
    if (value.ranges.length >= 4) return;
    final last = value.ranges.last;
    final start = last.end <= _minutesPerDay - 60 ? last.end : 9 * 60;
    final end = (start + 60).clamp(30, _minutesPerDay);
    setState(() {
      value.enabled = true;
      value.ranges.add(_BusinessTimeRange(start, end));
    });
  }

  void _removeInterval(int day, int rangeIndex) {
    final value = _days[day];
    setState(() {
      if (value.ranges.length == 1) {
        value.enabled = false;
      } else {
        value.ranges.removeAt(rangeIndex);
      }
    });
  }

  Future<void> _save({bool remove = false}) async {
    if (_saving) return;
    final intervals = <Map<String, dynamic>>[];
    if (!remove && !_alwaysOpen) {
      for (var day = 0; day < _days.length; day++) {
        final value = _days[day];
        if (!value.enabled) continue;
        final ranges = [...value.ranges]
          ..sort((left, right) => left.start.compareTo(right.start));
        for (var index = 0; index < ranges.length; index++) {
          final range = ranges[index];
          if (range.end <= range.start ||
              (index > 0 && ranges[index - 1].end > range.start)) {
            showToast(
              context,
              AppStrings.t(
                AppStringKeys
                    .businessSettingsBusinessHourIntervalsCannotOverlap,
              ),
            );
            return;
          }
          intervals.add({
            '@type': 'businessOpeningHoursInterval',
            'start_minute': day * _minutesPerDay + range.start,
            'end_minute': day * _minutesPerDay + range.end,
          });
        }
      }
    }
    setState(() => _saving = true);
    try {
      if (_alwaysOpen) {
        intervals.add({
          '@type': 'businessOpeningHoursInterval',
          'start_minute': 0,
          'end_minute': _minutesPerWeek,
        });
      }
      await TdClient.shared.query({
        '@type': 'setBusinessOpeningHours',
        'opening_hours': remove
            ? null
            : {
                '@type': 'businessOpeningHours',
                'time_zone_id': _timeZoneId,
                'opening_hours': intervals,
              },
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessSettingsSaveFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStringKeys.businessSettingsOpeningHours,
      onBack: () => Navigator.of(context).pop(),
      trailing: SettingsHeaderAction(
        label: AppStringKeys.addMembersDone,
        working: _saving,
        onTap: _save,
      ),
      child: SettingsListView(
        children: [
          _editorCard(
            child: Column(
              children: [
                _hoursRow(
                  AppStrings.t(AppStringKeys.businessSettingsAlwaysOpen),
                  AppSwitch(
                    value: _alwaysOpen,
                    onChanged: (value) => setState(() => _alwaysOpen = value),
                  ),
                ),
                const InsetDivider(leadingInset: 14),
                AppInteractiveSurface(
                  onTap: _chooseTimeZone,
                  child: _hoursRow(
                    AppStrings.t(AppStringKeys.businessSettingsTimeZone),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _timeZoneId,
                          style: TextStyle(
                            fontSize: 14,
                            color: c.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        AppIcon(
                          HeroAppIcons.chevronRight,
                          size: 16,
                          color: c.textTertiary,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!_alwaysOpen) ...[
            const SizedBox(height: 14),
            _editorCard(
              child: Column(
                children: [
                  for (var day = 0; day < _days.length; day++) ...[
                    _dayRow(day),
                    if (day < _days.length - 1)
                      const InsetDivider(leadingInset: 14),
                  ],
                ],
              ),
            ),
          ],
          if (widget.initial != null) ...[
            const SizedBox(height: 16),
            SettingsButton(
              label: AppStringKeys.businessSettingsRemoveHours,
              kind: SettingsButtonKind.destructive,
              onTap: () async {
                final confirmed = await confirmDialog(
                  context,
                  title: AppStringKeys.businessSettingsRemoveHours,
                  message: AppStringKeys.chatDeleteFinalWarning,
                  confirmText: AppStringKeys.businessSettingsRemoveHours,
                  destructive: true,
                );
                if (confirmed && mounted) await _save(remove: true);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _hoursRow(String title, Widget trailing) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: SettingsMetrics.title(context.colors.textPrimary),
          ),
        ),
        const SizedBox(width: 12),
        trailing,
      ],
    ),
  );

  Widget _dayRow(int day) {
    final c = context.colors;
    final value = _days[day];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t(_dayKeys[day]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SettingsMetrics.title(c.textPrimary),
                ),
              ),
              AppSwitch(
                value: value.enabled,
                onChanged: (enabled) => setState(() => value.enabled = enabled),
              ),
            ],
          ),
          if (value.enabled) ...[
            const SizedBox(height: 5),
            for (var index = 0; index < value.ranges.length; index++)
              Row(
                children: [
                  const SizedBox(width: 12),
                  AppIcon(HeroAppIcons.clock, size: 15, color: c.textTertiary),
                  const SizedBox(width: 8),
                  _timeButton(
                    _formatMinute(value.ranges[index].start),
                    () => _chooseMinute(day, index, true),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('-', style: TextStyle(color: c.textTertiary)),
                  ),
                  _timeButton(
                    _formatMinute(value.ranges[index].end),
                    () => _chooseMinute(day, index, false),
                  ),
                  const Spacer(),
                  LabeledTap(
                    label: AppStrings.t(AppStringKeys.chatInfoRemove),
                    onTap: () => _removeInterval(day, index),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: AppIcon(
                        HeroAppIcons.xmark,
                        size: 14,
                        color: c.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            if (value.ranges.length < 4)
              AppInteractiveSurface(
                onTap: () => _addInterval(day),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 8, 3),
                  child: Text(
                    AppStrings.t(AppStringKeys.businessSettingsAddInterval),
                    style: TextStyle(fontSize: 13, color: AppTheme.brand),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _timeButton(String value, VoidCallback onTap) => AppInteractiveSurface(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Text(value, style: SettingsMetrics.title(AppTheme.brand)),
    ),
  );
}

class _BusinessStartPageView extends StatefulWidget {
  const _BusinessStartPageView({this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<_BusinessStartPageView> createState() => _BusinessStartPageViewState();
}

class _BusinessStartPageViewState extends State<_BusinessStartPageView> {
  late final TextEditingController _title = TextEditingController(
    text: widget.initial?.str('title') ?? '',
  );
  late final TextEditingController _message = TextEditingController(
    text: widget.initial?.str('message') ?? '',
  );
  late int? _stickerFileId = widget.initial
      ?.obj('sticker')
      ?.obj('sticker')
      ?.integer('id');
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    if (_saving) return;
    final title = _title.text.trim();
    final message = _message.text.trim();
    if (!remove && title.isEmpty && message.isEmpty) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessSettingsStartPageRequired),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await TdClient.shared.query({
        '@type': 'setBusinessStartPage',
        'start_page': remove
            ? null
            : {
                '@type': 'inputBusinessStartPage',
                'title': title,
                'message': message,
                'sticker': _stickerFileId == null
                    ? null
                    : {'@type': 'inputFileId', 'id': _stickerFileId},
              },
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessSettingsSaveFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseSticker() async {
    final sticker = await Navigator.of(context).push<StickerItem>(
      MaterialPageRoute(builder: (_) => const BusinessIntroStickerPickerView()),
    );
    if (sticker != null && mounted) {
      setState(() => _stickerFileId = sticker.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStringKeys.businessSettingsStartPage,
      onBack: () => Navigator.of(context).pop(),
      trailing: ListenableBuilder(
        listenable: Listenable.merge([_title, _message]),
        builder: (context, _) => SettingsHeaderAction(
          label: AppStringKeys.addMembersDone,
          working: _saving,
          // A chosen sticker keeps the button on: pressing it then says that
          // a title or a message is needed too.
          enabled:
              _title.text.trim().isNotEmpty ||
              _message.text.trim().isNotEmpty ||
              _stickerFileId != null,
          onTap: _save,
        ),
      ),
      child: SettingsListView(
        children: [
          _fieldLabel(AppStringKeys.businessSettingsStartPageTitle),
          _editorCard(
            child: SettingsTextBox(
              controller: _title,
              maxLength: 64,
              hint: AppStrings.t(
                AppStringKeys.businessSettingsStartPageTitleHint,
              ),
            ),
          ),
          const SizedBox(height: 16),
          _fieldLabel(AppStringKeys.businessSettingsStartPageMessage),
          _editorCard(
            child: SettingsTextBox(
              controller: _message,
              maxLength: 512,
              minLines: 4,
              maxLines: 7,
              hint: AppStrings.t(
                AppStringKeys.businessSettingsStartPageMessageHint,
              ),
            ),
          ),
          const SizedBox(height: 16),
          _fieldLabel(AppStringKeys.businessSettingsGreetingSticker),
          AppInteractiveSurface(
            onTap: _chooseSticker,
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: _editorCard(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    AppIcon(
                      HeroAppIcons.faceSmile,
                      size: 19,
                      color: AppTheme.brand,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _stickerFileId == null
                            ? AppStrings.t(
                                AppStringKeys
                                    .businessSettingsChooseOptionalGreetingSticker,
                              )
                            : AppStrings.t(
                                AppStringKeys
                                    .businessSettingsGreetingStickerSelected,
                              ),
                        style: SettingsMetrics.title(c.textPrimary),
                      ),
                    ),
                    if (_stickerFileId != null)
                      LabeledTap(
                        label: AppStrings.t(AppStringKeys.chatInfoRemove),
                        onTap: () => setState(() => _stickerFileId = null),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: AppIcon(
                            HeroAppIcons.xmark,
                            size: 16,
                            color: c.textTertiary,
                          ),
                        ),
                      )
                    else
                      AppIcon(
                        HeroAppIcons.chevronRight,
                        size: 17,
                        color: c.textTertiary,
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (widget.initial != null) ...[
            const SizedBox(height: 16),
            SettingsButton(
              label: AppStringKeys.businessSettingsRemoveStartPage,
              kind: SettingsButtonKind.destructive,
              onTap: () async {
                final confirmed = await confirmDialog(
                  context,
                  title: AppStringKeys.businessSettingsRemoveStartPage,
                  message: AppStringKeys.chatDeleteFinalWarning,
                  confirmText: AppStringKeys.businessSettingsRemoveStartPage,
                  destructive: true,
                );
                if (confirmed && mounted) await _save(remove: true);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _BusinessChatLinksView extends StatefulWidget {
  const _BusinessChatLinksView();

  @override
  State<_BusinessChatLinksView> createState() => _BusinessChatLinksViewState();
}

class _BusinessChatLinksViewState extends State<_BusinessChatLinksView> {
  List<Map<String, dynamic>> _links = const [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await TdClient.shared.query({
        '@type': 'getBusinessChatLinks',
      });
      if (mounted) {
        setState(() => _links = result.objects('links') ?? const []);
      }
      _everLoaded = true;
    } catch (_) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessSettingsSaveFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _edit(Map<String, dynamic>? link) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _BusinessChatLinkEditor(initial: link)),
    );
    if (changed == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.businessSettingsChatLinks),
      onBack: () => Navigator.of(context).pop(),
      trailing: HeaderIconAction(
        icon: HeroAppIcons.plus,
        label: AppStringKeys.chatInfoCreate,
        onTap: () => _edit(null),
      ),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : _links.isEmpty
          ? AppEmptyState(
              icon: HeroAppIcons.link,
              title: AppStringKeys.businessSettingsChatLinksEmpty,
              message: AppStringKeys.businessSettingsChatLinksSubtitle,
              action: AppStringKeys.chatInfoCreate,
              onAction: () => _edit(null),
            )
          : ListView.separated(
              padding: AppInsets.screen,
              itemCount: _links.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, index) {
                final link = _links[index];
                return AppInteractiveSurface(
                  onTap: () => _edit(link),
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  child: _editorCard(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          AppIcon(
                            HeroAppIcons.link,
                            size: 19,
                            color: AppTheme.brand,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  switch (link.str('title')?.trim()) {
                                    final title? when title.isNotEmpty => title,
                                    _ => AppStrings.t(
                                      AppStringKeys.businessSettingsChatLink,
                                    ),
                                  },
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: SettingsMetrics.title(c.textPrimary),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  link.str('link') ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: c.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  AppStrings.t(
                                    AppStringKeys.businessSettingsLinkOpenCount,
                                    {'value1': link.integer('view_count') ?? 0},
                                  ),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.textTertiary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AppIcon(
                            HeroAppIcons.chevronRight,
                            size: 17,
                            color: c.textTertiary,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _BusinessChatLinkEditor extends StatefulWidget {
  const _BusinessChatLinkEditor({this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<_BusinessChatLinkEditor> createState() =>
      _BusinessChatLinkEditorState();
}

class _BusinessChatLinkEditorState extends State<_BusinessChatLinkEditor> {
  late final TextEditingController _title = TextEditingController(
    text: widget.initial?.str('title') ?? '',
  );
  late final String _savedDraft =
      widget.initial?.obj('text')?.str('text') ?? '';
  late final TextEditingController _draft = TextEditingController(
    text: _savedDraft,
  );
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final info = {
      '@type': 'inputBusinessChatLink',
      'text': editedFormattedText(
        widget.initial?.obj('text'),
        _draft.text.trim(),
      ),
      'title': _title.text.trim(),
    };
    try {
      final link = widget.initial?.str('link');
      await TdClient.shared.query(
        link == null
            ? {'@type': 'createBusinessChatLink', 'link_info': info}
            : {
                '@type': 'editBusinessChatLink',
                'link': link,
                'link_info': info,
              },
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessSettingsSaveFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copy(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) showToast(context, AppStringKeys.messageLinkCopied);
  }

  Future<void> _delete() async {
    final link = widget.initial?.str('link');
    if (link == null || _saving) return;
    setState(() => _saving = true);
    try {
      await TdClient.shared.query({
        '@type': 'deleteBusinessChatLink',
        'link': link,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessSettingsSaveFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final link = widget.initial?.str('link');
    return SettingsPageScaffold(
      title: AppStringKeys.businessSettingsChatLink,
      onBack: () => Navigator.of(context).pop(),
      trailing: ListenableBuilder(
        listenable: Listenable.merge([_title, _draft]),
        builder: (context, _) => SettingsHeaderAction(
          label: AppStringKeys.addMembersDone,
          working: _saving,
          enabled:
              link != null ||
              _title.text.trim().isNotEmpty ||
              _draft.text.trim().isNotEmpty,
          onTap: _save,
        ),
      ),
      child: SettingsListView(
        children: [
          if (link != null) ...[
            SettingsCard(
              children: [
                SettingsRow(
                  title: AppStrings.t(AppStringKeys.profileDetailCopyLink),
                  subtitle: link,
                  showChevron: false,
                  trailing: AppIcon(
                    HeroAppIcons.clipboard,
                    size: 19,
                    color: c.textSecondary,
                  ),
                  onTap: () => _copy(link),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          _fieldLabel(AppStringKeys.businessSettingsLinkTitle),
          _editorCard(
            child: SettingsTextBox(
              controller: _title,
              maxLength: 32,
              hint: AppStrings.t(AppStringKeys.businessSettingsLinkTitleHint),
            ),
          ),
          const SizedBox(height: 16),
          _fieldLabel(AppStringKeys.businessSettingsLinkDraft),
          _editorCard(
            child: SettingsTextBox(
              controller: _draft,
              // A link made in another app can carry a longer message; the
              // field must not cut it.
              maxLength: math.max(256, _savedDraft.length),
              minLines: 3,
              maxLines: 5,
              hint: AppStrings.t(AppStringKeys.businessSettingsLinkDraftHint),
            ),
          ),
          if (widget.initial != null) ...[
            const SizedBox(height: 16),
            SettingsButton(
              label: AppStringKeys.businessSettingsDeleteLink,
              kind: SettingsButtonKind.destructive,
              onTap: () async {
                final confirmed = await confirmDialog(
                  context,
                  title: AppStringKeys.businessSettingsDeleteLink,
                  message: AppStringKeys.chatDeleteFinalWarning,
                  confirmText: AppStringKeys.businessSettingsDeleteLink,
                  destructive: true,
                );
                if (confirmed && mounted) await _delete();
              },
            ),
          ],
        ],
      ),
    );
  }
}

Widget _editorCard({required Widget child}) =>
    Builder(builder: (context) => SettingsPanel(child: child));

Widget _fieldLabel(String value) => Builder(
  builder: (context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      AppStrings.t(value),
      style: TextStyle(fontSize: 13, color: context.colors.textSecondary),
    ),
  ),
);

String _formatMinute(int minute) {
  final value = minute.clamp(0, _minutesPerDay);
  final hour = value ~/ 60;
  final rest = value % 60;
  return '${hour.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
}

class _BusinessDayHours {
  _BusinessDayHours({
    this.enabled = false,
    int start = 9 * 60,
    int end = 17 * 60,
  }) : ranges = [_BusinessTimeRange(start, end)];

  bool enabled;
  final List<_BusinessTimeRange> ranges;
}

class _BusinessTimeRange {
  _BusinessTimeRange(this.start, this.end);

  int start;
  int end;
}

class _BusinessTimeZone {
  const _BusinessTimeZone(this.id, this.name, this.offset);

  final String id;
  final String name;
  final int offset;
}

const _fallbackTimeZones = <_BusinessTimeZone>[
  _BusinessTimeZone('Pacific/Honolulu', 'Honolulu', -10 * 60 * 60),
  _BusinessTimeZone('America/Los_Angeles', 'Los Angeles', -8 * 60 * 60),
  _BusinessTimeZone('America/Denver', 'Denver', -7 * 60 * 60),
  _BusinessTimeZone('America/Chicago', 'Chicago', -6 * 60 * 60),
  _BusinessTimeZone('America/New_York', 'New York', -5 * 60 * 60),
  _BusinessTimeZone('America/Sao_Paulo', 'Sao Paulo', -3 * 60 * 60),
  _BusinessTimeZone('Europe/London', 'London', 0),
  _BusinessTimeZone('Europe/Paris', 'Paris', 1 * 60 * 60),
  _BusinessTimeZone('Europe/Athens', 'Athens', 2 * 60 * 60),
  _BusinessTimeZone('Europe/Moscow', 'Moscow', 3 * 60 * 60),
  _BusinessTimeZone('Asia/Dubai', 'Dubai', 4 * 60 * 60),
  _BusinessTimeZone('Asia/Karachi', 'Karachi', 5 * 60 * 60),
  _BusinessTimeZone('Asia/Dhaka', 'Dhaka', 6 * 60 * 60),
  _BusinessTimeZone('Asia/Bangkok', 'Bangkok', 7 * 60 * 60),
  _BusinessTimeZone('Asia/Shanghai', 'Shanghai', 8 * 60 * 60),
  _BusinessTimeZone('Asia/Hong_Kong', 'Hong Kong', 8 * 60 * 60),
  _BusinessTimeZone('Asia/Tokyo', 'Tokyo', 9 * 60 * 60),
  _BusinessTimeZone('Asia/Seoul', 'Seoul', 9 * 60 * 60),
  _BusinessTimeZone('Australia/Sydney', 'Sydney', 10 * 60 * 60),
  _BusinessTimeZone('Pacific/Auckland', 'Auckland', 12 * 60 * 60),
  _BusinessTimeZone('Etc/UTC', 'UTC', 0),
];

String _deviceTimeZoneId() {
  switch (DateTime.now().timeZoneName) {
    case 'JST':
      return 'Asia/Tokyo';
    case 'KST':
      return 'Asia/Seoul';
    case 'HKT':
      return 'Asia/Hong_Kong';
    case 'SGT':
      return 'Asia/Singapore';
    case 'ICT':
      return 'Asia/Bangkok';
    case 'IST':
      return 'Asia/Kolkata';
    case 'GST':
      return 'Asia/Dubai';
    case 'AEST':
    case 'AEDT':
      return 'Australia/Sydney';
    case 'NZST':
    case 'NZDT':
      return 'Pacific/Auckland';
    case 'PST':
    case 'PDT':
      return 'America/Los_Angeles';
    case 'MST':
    case 'MDT':
      return 'America/Denver';
    case 'CST':
    case 'CDT':
      return 'America/Chicago';
    case 'EST':
    case 'EDT':
      return 'America/New_York';
    case 'BRT':
      return 'America/Sao_Paulo';
    case 'CET':
    case 'CEST':
      return 'Europe/Paris';
    case 'EET':
    case 'EEST':
      return 'Europe/Athens';
    case 'MSK':
      return 'Europe/Moscow';
    case 'GMT':
    case 'UTC':
    default:
      return 'Etc/UTC';
  }
}

class _TimeZoneSheet extends StatelessWidget {
  const _TimeZoneSheet({required this.zones, required this.selected});

  final List<_BusinessTimeZone> zones;
  final String selected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        height: MediaQuery.sizeOf(context).height * 0.62,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: SafeArea(
          top: false,
          child: ListView.builder(
            itemCount: zones.length,
            itemBuilder: (_, index) {
              final zone = zones[index];
              return AppInteractiveSurface(
                onTap: () => Navigator.of(context).pop(zone),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          zone.name,
                          style: SettingsMetrics.title(c.textPrimary),
                        ),
                      ),
                      if (zone.id == selected)
                        AppIcon(
                          HeroAppIcons.check,
                          size: 18,
                          color: AppTheme.brand,
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MinutePicker extends StatefulWidget {
  const _MinutePicker({required this.initial, required this.isEnd});

  final int initial;
  final bool isEnd;

  @override
  State<_MinutePicker> createState() => _MinutePickerState();
}

class _MinutePickerState extends State<_MinutePicker> {
  late int _selected = widget.initial;

  @override
  Widget build(BuildContext context) => AppWheelSheet(
    onDone: () => Navigator.of(context).pop(_selected),
    wheels: [
      Expanded(
        child: AppWheel(
          labels: [
            for (var i = 0; i < (widget.isEnd ? 49 : 48); i++)
              _formatMinute(i * 30),
          ],
          initial: _selected ~/ 30,
          onChanged: (index) => _selected = index * 30,
        ),
      ),
    ],
  );
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
