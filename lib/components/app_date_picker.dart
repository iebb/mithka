import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';

/// Project-owned calendar for picking a day — the search bar's "jump to date"
/// sheet. The framework's Material/Cupertino pickers are deliberately not used;
/// the grid, chrome and gestures here are app-owned like every other surface.
///
/// Resolves the picked day (local midnight) or null when dismissed. Days
/// before [firstDate] or after [lastDate] render dimmed and inert.
///
/// [selectableDayPredicate] optionally narrows which in-range days can be
/// picked (the search date-jump enables days proven to hold messages). It is
/// evaluated per visible day and never blocks the sheet: with a predicate,
/// every in-range day STARTS grey and inert — a day becomes tappable only
/// when the predicate has proven it selectable. A probe that has not settled
/// yet keeps the day grey and is retried, so a month whose history is still
/// loading fills in progressively as its days settle; a day the predicate
/// could not prove after the bounded retry rounds stays grey until the sheet
/// is reopened (or the month is revisited). Omitting the predicate keeps
/// every in-range day live.
///
/// [allowUnprovenDays] keeps days without a settled rejection tappable (only
/// proven-rejected and out-of-range days stay inert).
Future<DateTime?> showAppDatePicker(
  BuildContext context, {
  required String title,
  DateTime? initialDate,
  DateTime? firstDate,
  DateTime? lastDate,
  Future<AppDateDayProbe> Function(DateTime date)? selectableDayPredicate,
  bool allowUnprovenDays = false,
}) {
  final now = DateTime.now();
  return showGeneralDialog<DateTime>(
    context: context,
    barrierDismissible: true,
    barrierLabel: AppStrings.t(AppStringKeys.confirmCancel),
    barrierColor: const Color(0xFF000000).withValues(alpha: 0.52),
    transitionDuration: AppMotion.duration(context, AppMotion.responsive),
    transitionBuilder: AppMotion.dialogTransition,
    pageBuilder: (dialogContext, _, _) => _AppDatePickerDialog(
      title: title,
      initialDate: initialDate ?? now,
      firstDate: firstDate ?? DateTime(2009, 8),
      lastDate: lastDate ?? now,
      selectableDayPredicate: selectableDayPredicate,
      allowUnprovenDays: allowUnprovenDays,
    ),
  );
}

/// Whether a day can be picked, as far as a probe could prove it:
/// [AppDateDayProbe.proven] days are selectable, everything else — the day
/// was never probed, a probe is in flight, or the probe failed to settle —
/// is grey and inert until a retry proves it.
enum AppDateDayProbe {
  /// The predicate settled and the day CAN be picked.
  proven,

  /// The predicate settled and the day CANNOT be picked.
  rejected,

  /// No settled answer yet: never probed, in flight, or errored.
  pending,
}

class _AppDatePickerDialog extends StatefulWidget {
  const _AppDatePickerDialog({
    required this.title,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    this.selectableDayPredicate,
    this.allowUnprovenDays = false,
  });

  final String title;
  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;
  final Future<AppDateDayProbe> Function(DateTime date)? selectableDayPredicate;
  final bool allowUnprovenDays;

  @override
  State<_AppDatePickerDialog> createState() => _AppDatePickerDialogState();
}

class _AppDatePickerDialogState extends State<_AppDatePickerDialog> {
  late DateTime _shownMonth;
  DateTime? _selectedDate;

  /// Per-day predicate answers, cached so a settled day is only ever probed
  /// once. With a predicate, a day absent from the map is GREY and inert
  /// (pessimistic): a day becomes tappable only when a probe proved it. With
  /// no predicate the map is unused and every in-range day is live.
  final Map<DateTime, bool> _daySelectable = {};

  /// In-flight probes, so the month sweep, a re-probe round and a concurrent
  /// confirm share one query per day instead of stacking them.
  final Map<DateTime, Future<AppDateDayProbe>> _pendingProbes = {};

  /// How many probe attempts each day has consumed in this sheet: unsettled
  /// days are re-probed on a repeating tick, bounded so the sheet never spins
  /// queries forever while it is open. A day that stays unsettled after the
  /// bound keeps rendering grey (never enables on a failure).
  final Map<DateTime, int> _probeAttempts = {};
  Timer? _reprobeTick;

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Unsettled days are re-probed on this cadence while the sheet is open.
  static const Duration _reprobeInterval = Duration(milliseconds: 350);

  /// Upper bound of probe attempts per day per sheet: the initial sweep plus
  /// the retries on the tick. A day still unsettled afterwards stays grey
  /// until the sheet is reopened or the month is revisited.
  static const int _maxProbeAttemptsPerDay = 4;

  @override
  void initState() {
    super.initState();
    final first = _dateOnly(widget.firstDate);
    final last = _dateOnly(widget.lastDate);
    var seed = _dateOnly(widget.initialDate);
    if (seed.isBefore(first)) seed = first;
    if (seed.isAfter(last)) seed = last;
    _shownMonth = DateTime(seed.year, seed.month);
    _selectedDate = _inRange(seed) ? seed : null;
    _evaluateMonth();
    if (widget.selectableDayPredicate != null) {
      _reprobeTick = Timer.periodic(_reprobeInterval, (_) => _retryPending());
    }
  }

  @override
  void dispose() {
    _reprobeTick?.cancel();
    super.dispose();
  }

  /// Probes every in-range day of the shown month through the predicate, once
  /// per day. Answers arrive asynchronously; a day enables only when its
  /// probe proves it selectable, and an unsettled answer leaves it grey for
  /// the tick to retry.
  void _evaluateMonth() {
    if (widget.selectableDayPredicate == null) return;
    final dayCount = DateTime(_shownMonth.year, _shownMonth.month + 1, 0).day;
    for (var day = 1; day <= dayCount; day++) {
      final date = DateTime(_shownMonth.year, _shownMonth.month, day);
      if (!_inRange(date)) continue;
      unawaited(_probeDay(_dateOnly(date)));
    }
  }

  /// One tick of the progressive load: every in-range day of the shown month
  /// that has not settled and has not exhausted its attempts is re-probed.
  /// A probe that lands `proven` enables the day on the spot.
  void _retryPending() {
    if (!mounted || widget.selectableDayPredicate == null) return;
    final dayCount = DateTime(_shownMonth.year, _shownMonth.month + 1, 0).day;
    for (var day = 1; day <= dayCount; day++) {
      final date = _dateOnly(
        DateTime(_shownMonth.year, _shownMonth.month, day),
      );
      if (!_inRange(date)) continue;
      if (_daySelectable.containsKey(date)) continue;
      if ((_probeAttempts[date] ?? 0) >= _maxProbeAttemptsPerDay) continue;
      unawaited(_probeDay(date));
    }
  }

  /// The cached answer for [normalized], the in-flight probe, or a fresh one.
  /// A settled answer (either way) is cached; a pending or failed probe is
  /// not, so a later round can retry it after the underlying history loads.
  Future<AppDateDayProbe> _probeDay(DateTime normalized) {
    final cached = _daySelectable[normalized];
    if (cached != null) {
      return Future.value(
        cached ? AppDateDayProbe.proven : AppDateDayProbe.rejected,
      );
    }
    final pending = _pendingProbes[normalized];
    if (pending != null) return pending;
    _probeAttempts[normalized] = (_probeAttempts[normalized] ?? 0) + 1;
    final probe =
        Future<AppDateDayProbe>.sync(
              () => widget.selectableDayPredicate!(normalized),
            )
            .then((answer) {
              _settleProbe(normalized, answer);
              return answer;
            })
            .catchError((Object _) {
              // A failed probe settles nothing: the day stays grey (never enables on
              // a failure) and a later round may retry it.
              _settleProbe(normalized, AppDateDayProbe.pending);
              return AppDateDayProbe.pending;
            });
    _pendingProbes[normalized] = probe;
    return probe;
  }

  void _settleProbe(DateTime normalized, AppDateDayProbe answer) {
    if (!mounted) return;
    if (answer == AppDateDayProbe.pending) {
      _pendingProbes.remove(normalized);
      // Not a settled answer: repaint (the day stays grey) without caching,
      // so the tick keeps retrying the day until it settles or exhausts its
      // attempts.
      setState(() {});
      return;
    }
    setState(() {
      _pendingProbes.remove(normalized);
      _daySelectable[normalized] = answer == AppDateDayProbe.proven;
    });
  }

  bool _inRange(DateTime day) {
    final normalized = _dateOnly(day);
    final first = _dateOnly(widget.firstDate);
    final last = _dateOnly(widget.lastDate);
    return !normalized.isBefore(first) && !normalized.isAfter(last);
  }

  /// Without [allowUnprovenDays] a day is pickable only when it is in range
  /// and the predicate has PROVEN it selectable. With it, only a settled
  /// rejection (or an out-of-range day) disables the cell.
  bool _isDayEnabled(DateTime day) {
    if (!_inRange(day)) return false;
    if (widget.selectableDayPredicate == null) return true;
    final selectable = _daySelectable[_dateOnly(day)];
    if (widget.allowUnprovenDays) return selectable ?? true;
    return selectable ?? false;
  }

  DateTime? get _validSelectedDate {
    final selected = _selectedDate;
    if (selected == null) return null;
    final normalized = _dateOnly(selected);
    if (normalized.year != _shownMonth.year ||
        normalized.month != _shownMonth.month) {
      return null;
    }
    return _isDayEnabled(normalized) ? normalized : null;
  }

  void _shift(int months) {
    setState(() {
      final nextMonth = DateTime(_shownMonth.year, _shownMonth.month + months);
      _shownMonth = nextMonth;
      final selected = _selectedDate;
      if (selected != null) {
        final daysInNext = DateTime(nextMonth.year, nextMonth.month + 1, 0).day;
        final clampedDay = selected.day <= daysInNext
            ? selected.day
            : daysInNext;
        final candidate = DateTime(nextMonth.year, nextMonth.month, clampedDay);
        _selectedDate = _inRange(candidate) ? candidate : null;
      }
    });
    _evaluateMonth();
  }

  Future<void> _confirm() async {
    final target = _validSelectedDate;
    if (target == null) return;
    // Popping never waits on the network; the lookup runs after the pick.
    if (!mounted) return;
    Navigator.of(context).pop(target);
  }

  List<String> _weekdayLabels(BuildContext context) {
    final appLocale = Localizations.maybeLocaleOf(context);
    final locale = appLocale == null
        ? null
        : AppLocalizations.intlLocaleFor(appLocale);
    try {
      final formatter = DateFormat.E(locale);
      final monday = DateTime.utc(2024); // 2024-01-01 is a Monday.
      return [
        for (var day = 0; day < 7; day++)
          formatter.format(monday.add(Duration(days: day))),
      ];
    } catch (_) {
      return [
        AppStrings.t(AppStringKeys.businessSettingsMonday),
        AppStrings.t(AppStringKeys.businessSettingsTuesday),
        AppStrings.t(AppStringKeys.businessSettingsWednesday),
        AppStrings.t(AppStringKeys.businessSettingsThursday),
        AppStrings.t(AppStringKeys.businessSettingsFriday),
        AppStrings.t(AppStringKeys.businessSettingsSaturday),
        AppStrings.t(AppStringKeys.businessSettingsSunday),
      ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cancel = AppStrings.t(AppStringKeys.confirmCancel);
    final ok = AppStrings.t(AppStringKeys.confirmOk);
    final weekdays = _weekdayLabels(context);
    return AppDialogSurface(
      title: widget.title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _MonthChevron(
                key: const ValueKey('appDatePickerPrevMonth'),
                icon: HeroAppIcons.chevronLeft,
                onTap: () => _shift(-1),
              ),
              Expanded(
                child: Text(
                  '${_shownMonth.year} · ${_shownMonth.month}',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.bodyLarge(
                    c.dialogText,
                    weight: AppTextWeight.medium,
                  ),
                ),
              ),
              _MonthChevron(
                key: const ValueKey('appDatePickerNextMonth'),
                icon: HeroAppIcons.chevronRight,
                onTap: () => _shift(1),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final label in weekdays)
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    textAlign: TextAlign.center,
                    style: AppTextStyle.caption(c.textTertiary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          _buildGrid(c),
        ],
      ),
      actions: [
        AppDialogAction(
          label: cancel,
          onTap: () => Navigator.of(context).pop(),
        ),
        AppDialogAction(
          key: const ValueKey('appDatePickerConfirm'),
          label: ok,
          primary: true,
          onTap: () => unawaited(_confirm()),
        ),
      ],
    );
  }

  Widget _buildGrid(AppColors c) {
    final first = DateTime(_shownMonth.year, _shownMonth.month);
    final leadingBlanks = first.weekday - 1; // Monday-first grid.
    final dayCount = DateTime(_shownMonth.year, _shownMonth.month + 1, 0).day;
    final validSelected = _validSelectedDate;
    final rows = <Widget>[];
    var cells = <Widget>[];
    for (var i = 0; i < leadingBlanks; i++) {
      cells.add(const Expanded(child: SizedBox.shrink()));
    }
    for (var day = 1; day <= dayCount; day++) {
      final date = DateTime(_shownMonth.year, _shownMonth.month, day);
      final enabled = _isDayEnabled(date);
      final selected =
          enabled && validSelected != null && validSelected.day == day;
      cells.add(
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? () => setState(() => _selectedDate = date) : null,
            child: SizedBox.square(
              dimension: 34,
              child: Center(
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? AppTheme.brand : null,
                  ),
                  child: Text(
                    '$day',
                    style: AppTextStyle.bodyLarge(
                      selected
                          ? const Color(0xFFFFFFFF)
                          : enabled
                          ? c.dialogText
                          : c.textTertiary.withValues(alpha: 0.4),
                      weight: selected ? AppTextWeight.medium : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (cells.length == 7) {
        rows.add(Row(children: cells));
        cells = <Widget>[];
      }
    }
    if (cells.isNotEmpty) {
      while (cells.length < 7) {
        cells.add(const Expanded(child: SizedBox.shrink()));
      }
      rows.add(Row(children: cells));
    }
    return Column(children: rows);
  }
}

class _MonthChevron extends StatelessWidget {
  const _MonthChevron({super.key, required this.icon, required this.onTap});

  final AppIconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: SizedBox.square(
        dimension: 30,
        child: Center(
          child: AppIcon(icon, size: AppIconSize.xs, color: c.textSecondary),
        ),
      ),
    );
  }
}
