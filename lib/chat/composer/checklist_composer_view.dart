//
//  checklist_composer_view.dart
//
//  新建清单 — a full-page custom checklist composer (no Material dialog). A title
//  card + a tasks card of borderless rows (add / remove, 1–30), with a brand 发送
//  action. Returns (title, tasks) via Navigator.pop. (Creating checklists needs
//  Telegram Premium.)
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../auth/account_store.dart';
import '../../components/app_icons.dart';
import '../../components/discard_guard.dart';
import '../../components/labeled_tap.dart';
import '../../components/ui_components.dart';
import '../../theme/app_theme.dart';

class ChecklistComposerResult {
  const ChecklistComposerResult({
    required this.title,
    required this.tasks,
    required this.othersCanAddTasks,
    required this.othersCanMarkTasksAsDone,
  });

  final String title;
  final List<String> tasks;
  final bool othersCanAddTasks;
  final bool othersCanMarkTasksAsDone;
}

class ChecklistComposerView extends StatefulWidget {
  const ChecklistComposerView({
    super.key,
    this.initialTitle = '',
    this.initialTasks = const [],
    this.initialOthersCanAddTasks = false,
    this.initialOthersCanMarkTasksAsDone = true,
    this.showBackButton = true,
    this.onClose,
    this.onSubmit,
  });

  final String initialTitle;
  final List<String> initialTasks;
  final bool initialOthersCanAddTasks;
  final bool initialOthersCanMarkTasksAsDone;
  final bool showBackButton;
  final FutureOr<void> Function()? onClose;
  final FutureOr<void> Function(ChecklistComposerResult result)? onSubmit;

  @override
  State<ChecklistComposerView> createState() => _ChecklistComposerViewState();
}

class _ChecklistComposerViewState extends State<ChecklistComposerView> {
  late final TextEditingController _title;
  late final List<TextEditingController> _tasks;
  late bool _othersCanAddTasks;
  late bool _othersCanMarkTasksAsDone;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.initialTitle);
    _tasks =
        (widget.initialTasks.isEmpty ? const <String>[''] : widget.initialTasks)
            .map((text) => TextEditingController(text: text))
            .toList();
    _othersCanAddTasks = widget.initialOthersCanAddTasks;
    _othersCanMarkTasksAsDone = widget.initialOthersCanMarkTasksAsDone;
    _title.addListener(_refresh);
    for (final t in _tasks) {
      t.addListener(_refresh);
    }
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _title.dispose();
    for (final t in _tasks) {
      t.dispose();
    }
    super.dispose();
  }

  /// Unknown counts as yes: the server has the last word either way.
  bool _hasPremium = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hasPremium = context.watch<AccountStore?>()?.activeIsPremium ?? true;
  }

  bool get _canSend =>
      _hasPremium &&
      _title.text.trim().isNotEmpty &&
      _tasks.any((t) => t.text.trim().isNotEmpty);

  void _addTask() {
    if (_tasks.length >= 30) return;
    setState(() => _tasks.add(TextEditingController()..addListener(_refresh)));
  }

  void _removeTask(int i) {
    if (_tasks.length <= 1) return;
    setState(() {
      _tasks[i].dispose();
      _tasks.removeAt(i);
    });
  }

  void _send() {
    if (!_canSend) return;
    final title = _title.text.trim();
    final tasks = _tasks
        .map((t) => t.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    final result = ChecklistComposerResult(
      title: title,
      tasks: tasks,
      othersCanAddTasks: _othersCanAddTasks,
      othersCanMarkTasksAsDone: _othersCanMarkTasksAsDone,
    );
    final callback = widget.onSubmit;
    if (callback != null) {
      unawaited(Future<void>.sync(() => callback(result)));
      return;
    }
    Navigator.of(context).pop(result);
  }

  void _close() {
    final callback = widget.onClose;
    if (callback != null) {
      unawaited(Future<void>.sync(callback));
      return;
    }
    unawaited(Navigator.of(context).maybePop());
  }

  bool get _hasContent {
    final tasks = [
      for (final task in _tasks)
        if (task.text.trim().isNotEmpty) task.text,
    ];
    return (_title.text.trim().isNotEmpty || tasks.isNotEmpty) &&
        (_title.text != widget.initialTitle ||
            !listEquals(tasks, widget.initialTasks));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DiscardGuard(
      hasContent: () => _hasContent,
      child: Scaffold(
        backgroundColor: c.groupedBackground,
        body: Column(
          children: [
            NavHeader(
              title: AppStrings.t(
                AppStringKeys.checklistComposerNewChecklistTitle,
              ),
              onBack: widget.showBackButton ? _close : null,
              trailing: SettingsHeaderAction(
                label: AppStringKeys.composerSend,
                enabled: _canSend,
                onTap: _send,
              ),
            ),
            Expanded(
              child: SettingsListView(
                children: [
                  // Said before anyone fills the form in, not after it fails.
                  if (!_hasPremium)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        SettingsMetrics.inset,
                        0,
                        SettingsMetrics.inset,
                        AppSpacing.lg,
                      ),
                      child: Row(
                        children: [
                          AppIcon(
                            HeroAppIcons.star,
                            size: 18,
                            color: AppTheme.brand,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              AppStrings.t(
                                AppStringKeys.checklistComposerPremiumRequired,
                              ),
                              style: TextStyle(
                                fontSize: 14,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  _card([
                    _field(
                      _title,
                      AppStrings.t(AppStringKeys.checklistComposerTitleLabel),
                      autofocus: true,
                    ),
                  ]),
                  const SizedBox(height: AppSpacing.lg),
                  _card([
                    for (var i = 0; i < _tasks.length; i++) ...[
                      if (i > 0) const InsetDivider(leadingInset: 16),
                      _taskRow(i),
                    ],
                    _addRow(),
                  ]),
                  SettingsNote(
                    text: AppStrings.t(
                      AppStringKeys.checklistComposerPremiumLimitHint,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _card([
                    _permissionRow(
                      title: AppStrings.t(
                        AppStringKeys.checklistComposerAllowOthersToAddTasks,
                      ),
                      subtitle: AppStrings.t(
                        AppStringKeys
                            .checklistComposerAllowOthersToAddTasksDetail,
                      ),
                      value: _othersCanAddTasks,
                      onChanged: (value) =>
                          setState(() => _othersCanAddTasks = value),
                    ),
                    _permissionRow(
                      title: AppStrings.t(
                        AppStringKeys.checklistComposerAllowOthersToMarkTasks,
                      ),
                      subtitle: AppStrings.t(
                        AppStringKeys
                            .checklistComposerAllowOthersToMarkTasksDetail,
                      ),
                      value: _othersCanMarkTasksAsDone,
                      onChanged: (value) =>
                          setState(() => _othersCanMarkTasksAsDone = value),
                    ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) => SettingsCard.rows(rows: children);

  Widget _field(
    TextEditingController controller,
    String hint, {
    bool autofocus = false,
  }) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: SettingsMetrics.inset,
        vertical: 11,
      ),
      child: TextField(
        controller: controller,
        autofocus: autofocus,
        style: SettingsMetrics.title(c.textPrimary),
        cursorColor: AppTheme.brand,
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: hint,
          hintStyle: TextStyle(color: c.textTertiary),
        ),
      ),
    );
  }

  Widget _taskRow(int i) {
    final c = context.colors;
    return SizedBox(
      height: SettingsMetrics.rowHeight,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: SettingsMetrics.inset),
        child: Row(
          children: [
            AppIcon(HeroAppIcons.circle, size: 18, color: c.textTertiary),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _tasks[i],
                style: SettingsMetrics.title(c.textPrimary),
                cursorColor: AppTheme.brand,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: AppStrings.t(
                    AppStringKeys.checklistComposerTaskLabel,
                    {'value1': i + 1},
                  ),
                  hintStyle: TextStyle(color: c.textTertiary),
                ),
              ),
            ),
            if (_tasks.length > 1)
              LabeledTap(
                label: AppStrings.t(AppStringKeys.chatInfoRemove),
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: () => _removeTask(i),
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: AppIcon(
                    HeroAppIcons.circleMinus,
                    size: 20,
                    color: AppTheme.tagRed.withValues(alpha: 0.8),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _addRow() {
    final enabled = !(_tasks.length >= 30);
    final color = AppTheme.brand.withValues(alpha: enabled ? 1 : 0.4);
    return SettingsRow(
      title: AppStringKeys.checklistComposerAddTask,
      titleColor: color,
      leading: AppIcon(HeroAppIcons.plus, size: AppIconSize.xl, color: color),
      showChevron: false,
      onTap: enabled ? _addTask : null,
    );
  }

  Widget _permissionRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => SettingsSwitchRow(
    title: title,
    subtitle: subtitle,
    value: value,
    onChanged: onChanged,
  );
}
