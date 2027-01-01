import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/error_log_service.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

typedef ErrorLogFileSaver =
    Future<String?> Function(String fileName, Uint8List bytes);

enum _ExportOutcome { done, cancelled, failed }

/// Device-local crash/exception records viewer (About → Error logs).
///
/// This view only reads, copies, exports, or clears the app's own local log
/// files; separate crash reporting configured in the build is unaffected.
class ErrorLogsView extends StatefulWidget {
  const ErrorLogsView({super.key, this.service, this.saveLogFile});

  final ErrorLogService? service;
  final ErrorLogFileSaver? saveLogFile;

  @override
  State<ErrorLogsView> createState() => _ErrorLogsViewState();
}

class _ErrorLogsViewState extends State<ErrorLogsView> {
  List<ErrorLogEntry>? _entries;
  bool _busy = false;
  bool _working = false;

  ErrorLogService get _service => widget.service ?? ErrorLogService.shared;

  bool get _actionsBusy => _busy || _working;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    if (_busy) return;
    if (mounted) setState(() => _busy = true);
    try {
      final entries = await _service.loadEntries();
      if (!mounted) return;
      setState(() => _entries = entries);
    } catch (_) {
      if (!mounted) return;
      setState(() => _entries = _entries ?? const <ErrorLogEntry>[]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyAll() async {
    final entries = _entries;
    if (entries == null || entries.isEmpty || _actionsBusy) return;
    final text = _service.formatEntriesForExport(entries);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showToast(context, AppStrings.t(AppStringKeys.profileDetailCopied));
  }

  Future<void> _export() async {
    final entries = _entries;
    if (entries == null || entries.isEmpty || _actionsBusy) return;
    setState(() => _working = true);
    try {
      final outcome = await _exportErrorLogs(
        entries,
        _service,
        widget.saveLogFile,
      );
      if (!mounted) return;
      if (outcome == _ExportOutcome.done) {
        showToast(context, AppStrings.t(AppStringKeys.errorLogsExportDone));
      } else if (outcome == _ExportOutcome.failed) {
        showToast(context, AppStrings.t(AppStringKeys.errorLogsExportFailed));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _clear() async {
    if (_actionsBusy || (_entries?.isEmpty ?? true)) return;
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.errorLogsClearConfirmTitle,
      message: AppStringKeys.errorLogsClearConfirmMessage,
      confirmText: AppStringKeys.errorLogsClear,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _working = true);
    try {
      await _service.clear();
      if (!mounted) return;
      setState(() => _entries = const <ErrorLogEntry>[]);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final hasEntries = entries != null && entries.isNotEmpty;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.errorLogsTitle),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsCard.rows(
            rows: [
              SettingsRow(
                key: const ValueKey('error-logs-refresh'),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.arrowsRotate,
                ),
                title: AppStrings.t(AppStringKeys.errorLogsRefresh),
                showChevron: false,
                enabled: !_actionsBusy,
                onTap: _busy ? null : () => unawaited(_reload()),
              ),
              SettingsRow(
                key: const ValueKey('error-logs-copy-all'),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.clipboard,
                ),
                title: AppStrings.t(AppStringKeys.errorLogsCopyAll),
                showChevron: false,
                enabled: hasEntries && !_actionsBusy,
                onTap: hasEntries && !_actionsBusy
                    ? () => unawaited(_copyAll())
                    : null,
              ),
              SettingsRow(
                key: const ValueKey('error-logs-export'),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.share),
                title: AppStrings.t(AppStringKeys.errorLogsExport),
                showChevron: false,
                enabled: hasEntries && !_actionsBusy,
                onTap: hasEntries && !_actionsBusy
                    ? () => unawaited(_export())
                    : null,
              ),
              SettingsRow(
                key: const ValueKey('error-logs-clear'),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.trash),
                title: AppStrings.t(AppStringKeys.errorLogsClear),
                titleColor: AppTheme.tagRed,
                showChevron: false,
                enabled: hasEntries && !_actionsBusy,
                onTap: hasEntries && !_actionsBusy
                    ? () => unawaited(_clear())
                    : null,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          if (entries == null)
            Padding(
              key: const ValueKey('error-logs-loading'),
              padding: const EdgeInsets.all(AppSpacing.section),
              child: Center(
                child: AppActivityIndicator(
                  color: context.colors.textSecondary,
                ),
              ),
            )
          else if (entries.isEmpty)
            KeyedSubtree(
              key: const ValueKey('error-logs-empty'),
              child: SettingsNote(
                text: AppStrings.t(AppStringKeys.errorLogsEmpty),
              ),
            )
          else
            SettingsCard.rows(
              rows: [
                for (final entry in entries)
                  SettingsRow(
                    key: ValueKey('error-log-item-${entry.id}'),
                    title: _rowTitleFor(entry),
                    subtitle: _metaLineFor(entry),
                    leading: const SettingsLeadingIcon(icon: HeroAppIcons.bug),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        settings: const RouteSettings(
                          name: '/settings/error-log-detail',
                        ),
                        builder: (_) => ErrorLogDetailView(
                          entry: entry,
                          service: _service,
                          saveLogFile: widget.saveLogFile,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          SettingsNote(text: AppStrings.t(AppStringKeys.errorLogsPrivacyNote)),
        ],
      ),
    );
  }
}

class ErrorLogDetailView extends StatefulWidget {
  const ErrorLogDetailView({
    super.key,
    required this.entry,
    this.service,
    this.saveLogFile,
  });

  final ErrorLogEntry entry;
  final ErrorLogService? service;
  final ErrorLogFileSaver? saveLogFile;

  @override
  State<ErrorLogDetailView> createState() => _ErrorLogDetailViewState();
}

class _ErrorLogDetailViewState extends State<ErrorLogDetailView> {
  bool _exporting = false;

  ErrorLogService get _service => widget.service ?? ErrorLogService.shared;

  String get _formatted => _service.formatEntriesForExport([widget.entry]);

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _formatted));
    if (!mounted) return;
    showToast(context, AppStrings.t(AppStringKeys.profileDetailCopied));
  }

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final outcome = await _exportErrorLogs(
        [widget.entry],
        _service,
        widget.saveLogFile,
      );
      if (!mounted) return;
      if (outcome == _ExportOutcome.done) {
        showToast(context, AppStrings.t(AppStringKeys.errorLogsExportDone));
      } else if (outcome == _ExportOutcome.failed) {
        showToast(context, AppStrings.t(AppStringKeys.errorLogsExportFailed));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.errorLogsTitle),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsPanel(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: SelectableText(
              _formatted,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: AppTextSize.footnote,
                height: 1.4,
                color: c.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          SettingsButton(
            key: const ValueKey('error-log-detail-copy'),
            label: AppStrings.t(AppStringKeys.errorLogsCopy),
            icon: HeroAppIcons.clipboard,
            onTap: () => unawaited(_copy()),
          ),
          const SizedBox(height: AppSpacing.md),
          SettingsButton(
            key: const ValueKey('error-log-detail-export'),
            label: AppStrings.t(AppStringKeys.errorLogsExport),
            kind: SettingsButtonKind.secondary,
            icon: HeroAppIcons.share,
            busy: _exporting,
            onTap: _exporting ? null : () => unawaited(_export()),
          ),
        ],
      ),
    );
  }
}

Future<_ExportOutcome> _exportErrorLogs(
  List<ErrorLogEntry> entries,
  ErrorLogService service,
  ErrorLogFileSaver? saveLogFile,
) async {
  try {
    final bytes = Uint8List.fromList(
      utf8.encode(service.formatEntriesForExport(entries)),
    );
    final fileName = 'error-logs-${_fileStamp(DateTime.now())}.log';
    final destination = await (saveLogFile ?? _defaultSaveLogFile)(
      fileName,
      bytes,
    );
    if (destination == null || destination.trim().isEmpty) {
      return _ExportOutcome.cancelled;
    }
    return _ExportOutcome.done;
  } catch (_) {
    return _ExportOutcome.failed;
  }
}

Future<String?> _defaultSaveLogFile(String fileName, Uint8List bytes) {
  return FilePicker.platform.saveFile(
    dialogTitle: AppStrings.t(AppStringKeys.errorLogsExportDialogTitle),
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: const ['log'],
    bytes: bytes,
  );
}

String _fileStamp(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  final year = time.year.toString().padLeft(4, '0');
  return '$year${two(time.month)}${two(time.day)}'
      '-${two(time.hour)}${two(time.minute)}${two(time.second)}';
}

String _rowTitleFor(ErrorLogEntry entry) {
  if (entry.source == 'android_exit') return _exitLabelFor(entry);
  return entry.summary.isNotEmpty ? entry.summary : _sourceLabelFor(entry);
}

String _metaLineFor(ErrorLogEntry entry) {
  return AppStrings.t(AppStringKeys.errorLogsEntryMeta, {
    'value1': ErrorLogService.formatTimestamp(entry.timestamp),
    'value2': _sourceLabelFor(entry),
  });
}

String _exitLabelFor(ErrorLogEntry entry) {
  return switch (entry.reasonCode) {
    'native_crash' => AppStrings.t(AppStringKeys.errorLogsExitNativeCrash),
    'java_crash' => AppStrings.t(AppStringKeys.errorLogsExitJavaCrash),
    'anr' => AppStrings.t(AppStringKeys.errorLogsExitAnr),
    'low_memory' => AppStrings.t(AppStringKeys.errorLogsExitLowMemory),
    _ => AppStrings.t(AppStringKeys.errorLogsSourceNative),
  };
}

String _sourceLabelFor(ErrorLogEntry entry) {
  return switch (entry.source) {
    'flutter' => AppStrings.t(AppStringKeys.errorLogsSourceFlutter),
    'platform' => AppStrings.t(AppStringKeys.errorLogsSourcePlatform),
    'android_uncaught' => AppStrings.t(AppStringKeys.errorLogsSourceNative),
    'android_exit' => _exitLabelFor(entry),
    _ => AppStrings.t(AppStringKeys.errorLogsSourcePlatform),
  };
}
