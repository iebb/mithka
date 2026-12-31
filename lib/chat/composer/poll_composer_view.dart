//
//  poll_composer_view.dart
//
//  Telegram poll composer. The result deliberately mirrors inputMessagePoll so
//  callers can send every server-supported poll mode without rebuilding UI
//  state in the chat view model.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/discard_guard.dart';
import '../../components/error_toast.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../media/app_asset_picker.dart';
import '../../platform/ohos_support.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';

class PollOptionDraft {
  const PollOptionDraft({required this.text, this.mediaPath});

  final String text;
  final String? mediaPath;
}

class PollComposerResult {
  const PollComposerResult({
    required this.question,
    required this.options,
    this.description = '',
    this.pollMediaPath,
    this.isAnonymous = true,
    this.allowsMultipleAnswers = false,
    this.allowsRevoting = false,
    this.allowAddingOptions = false,
    this.shuffleOptions = false,
    this.hideResultsUntilCloses = false,
    this.isQuiz = false,
    this.correctOptionIndexes = const <int>{},
    this.explanation = '',
    this.openPeriod = 0,
  });

  final String question;
  final List<PollOptionDraft> options;
  final String description;
  final String? pollMediaPath;
  final bool isAnonymous;
  final bool allowsMultipleAnswers;
  final bool allowsRevoting;
  final bool allowAddingOptions;
  final bool shuffleOptions;
  final bool hideResultsUntilCloses;
  final bool isQuiz;
  final Set<int> correctOptionIndexes;
  final String explanation;
  final int openPeriod;
}

class PollComposerView extends StatefulWidget {
  const PollComposerView({
    super.key,
    this.maxOptions = 30,
    this.showBackButton = true,
    this.onClose,
    this.onSubmit,
    this.forcedQuiz,
  });

  final int maxOptions;
  final bool showBackButton;
  final FutureOr<void> Function()? onClose;
  final FutureOr<void> Function(PollComposerResult result)? onSubmit;

  /// Only a quiz (true) or only an ordinary poll (false) will do.
  final bool? forcedQuiz;

  @override
  State<PollComposerView> createState() => _PollComposerViewState();
}

class _PollOptionController {
  _PollOptionController() : text = TextEditingController();

  final TextEditingController text;
  String? mediaPath;

  void dispose() => text.dispose();
}

class _PollComposerViewState extends State<PollComposerView> {
  final _question = TextEditingController();
  final _description = TextEditingController();
  final _explanation = TextEditingController();
  final List<_PollOptionController> _options = [
    _PollOptionController(),
    _PollOptionController(),
  ];
  final Set<int> _correct = <int>{};

  String? _pollMediaPath;
  bool _anonymous = true;
  bool _multiple = false;
  bool _revoting = false;
  bool _allowAdding = false;
  bool _shuffle = false;
  bool _hideResults = false;
  late bool _quiz = widget.forcedQuiz ?? false;
  int _openPeriod = 0;

  int get _maxOptions => widget.maxOptions.clamp(2, 100);

  @override
  void initState() {
    super.initState();
    _question.addListener(_refresh);
    for (final option in _options) {
      option.text.addListener(_refresh);
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _question.dispose();
    _description.dispose();
    _explanation.dispose();
    for (final option in _options) {
      option.dispose();
    }
    super.dispose();
  }

  List<int> get _nonEmptyIndexes => [
    for (var index = 0; index < _options.length; index++)
      if (_options[index].text.text.trim().isNotEmpty) index,
  ];

  bool get _canSend {
    final nonEmpty = _nonEmptyIndexes;
    if (_question.text.trim().isEmpty || nonEmpty.length < 2) return false;
    if (!_quiz) return true;
    return _correct.any(nonEmpty.contains);
  }

  void _addOption() {
    if (_options.length >= _maxOptions) return;
    final option = _PollOptionController();
    option.text.addListener(_refresh);
    setState(() => _options.add(option));
  }

  void _removeOption(int index) {
    if (_options.length <= 2) return;
    setState(() {
      _options.removeAt(index).dispose();
      final shifted = <int>{};
      for (final correct in _correct) {
        if (correct < index) shifted.add(correct);
        if (correct > index) shifted.add(correct - 1);
      }
      _correct
        ..clear()
        ..addAll(shifted);
    });
  }

  Future<String?> _pickMedia() async {
    try {
      return (await AppAssetPicker.pickGalleryImage())?.path;
    } catch (error) {
      if (mounted) showToast(context, friendlyErrorText(error));
      return null;
    }
  }

  Future<void> _pickPollMedia() async {
    final path = await _pickMedia();
    if (!mounted || path == null) return;
    setState(() => _pollMediaPath = path);
  }

  Future<void> _pickOptionMedia(int index) async {
    final path = await _pickMedia();
    if (!mounted || path == null || index >= _options.length) return;
    setState(() => _options[index].mediaPath = path);
  }

  void _setQuiz(bool value) {
    setState(() {
      _quiz = value;
      if (value) {
        _multiple = false;
        _allowAdding = false;
      } else {
        _correct.clear();
      }
    });
  }

  void _toggleCorrect(int index) {
    if (!_quiz) return;
    setState(() {
      if (_correct.contains(index)) {
        _correct.remove(index);
      } else {
        _correct.add(index);
      }
    });
  }

  void _send() {
    if (!_canSend) return;
    final oldToNew = <int, int>{};
    final options = <PollOptionDraft>[];
    for (var index = 0; index < _options.length; index++) {
      final text = _options[index].text.text.trim();
      if (text.isEmpty) continue;
      oldToNew[index] = options.length;
      options.add(
        PollOptionDraft(text: text, mediaPath: _options[index].mediaPath),
      );
    }
    final result = PollComposerResult(
      question: _question.text.trim(),
      description: _description.text.trim(),
      options: options,
      pollMediaPath: _pollMediaPath,
      isAnonymous: _anonymous,
      allowsMultipleAnswers: !_quiz && _multiple,
      allowsRevoting: _revoting,
      allowAddingOptions: !_quiz && _allowAdding,
      shuffleOptions: _shuffle,
      hideResultsUntilCloses: _hideResults,
      isQuiz: _quiz,
      correctOptionIndexes: {for (final index in _correct) ?oldToNew[index]},
      explanation: _quiz ? _explanation.text.trim() : '',
      openPeriod: _openPeriod,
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

  bool get _hasContent =>
      _pollMediaPath != null ||
      [
        _question,
        _description,
        _explanation,
        for (final option in _options) option.text,
      ].any((field) => field.text.trim().isNotEmpty);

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
              title: AppStrings.t(AppStringKeys.pollComposerCreatePollTitle),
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
                  _card([
                    _field(
                      _question,
                      AppStrings.t(AppStringKeys.pollComposerQuestionRequired),
                      autofocus: true,
                      multiline: true,
                    ),
                    _field(
                      _description,
                      AppStrings.t(
                        AppStringKeys.pollComposerDescriptionOptional,
                      ),
                      multiline: true,
                    ),
                    if (!isOhos) ...[
                      _mediaRow(
                        title: AppStrings.t(
                          _pollMediaPath == null
                              ? AppStringKeys.pollComposerAddPollMedia
                              : AppStringKeys.pollComposerPollMediaAttached,
                        ),
                        path: _pollMediaPath,
                        onTap: _pickPollMedia,
                        onRemove: _pollMediaPath == null
                            ? null
                            : () => setState(() => _pollMediaPath = null),
                      ),
                    ],
                  ]),
                  const SizedBox(height: AppSpacing.lg),
                  _card([
                    for (var index = 0; index < _options.length; index++) ...[
                      if (index > 0) const InsetDivider(leadingInset: 16),
                      _optionRow(index),
                    ],
                    _addRow(),
                  ]),
                  SettingsNote(
                    text: AppStrings.t(
                      AppStringKeys.pollComposerModeAndOptionLimit,
                      {
                        'value1': AppStrings.t(
                          _quiz
                              ? AppStringKeys.pollComposerQuiz
                              : _multiple
                              ? AppStringKeys.pollComposerMultipleAnswers
                              : AppStringKeys.pollComposerSingleChoice,
                        ),
                        'value2': _maxOptions,
                      },
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _card([
                    if (widget.forcedQuiz == null)
                      _toggleRow(
                        AppStrings.t(AppStringKeys.pollComposerQuizMode),
                        _quiz,
                        _setQuiz,
                      ),
                    if (!isOhos) ...[
                      _toggleRow(
                        AppStrings.t(
                          AppStringKeys.pollComposerMultipleAnswersToggle,
                        ),
                        _multiple,
                        _quiz
                            ? null
                            : (value) => setState(() => _multiple = value),
                      ),
                    ],
                    _toggleRow(
                      AppStrings.t(AppStringKeys.pollComposerAnonymousVoting),
                      _anonymous,
                      (value) => setState(() {
                        _anonymous = value;
                        if (value) _allowAdding = false;
                      }),
                    ),
                    _toggleRow(
                      AppStrings.t(AppStringKeys.pollComposerAllowRevoting),
                      _revoting,
                      (value) => setState(() => _revoting = value),
                    ),
                    _toggleRow(
                      AppStrings.t(
                        AppStringKeys.pollComposerAllowAddingOptions,
                      ),
                      _allowAdding,
                      _quiz || _anonymous
                          ? null
                          : (value) => setState(() => _allowAdding = value),
                    ),
                    _toggleRow(
                      AppStrings.t(AppStringKeys.pollComposerShuffleOptions),
                      _shuffle,
                      (value) => setState(() => _shuffle = value),
                    ),
                    _toggleRow(
                      AppStrings.t(
                        AppStringKeys.pollComposerHideResultsUntilClosed,
                      ),
                      _hideResults,
                      (value) => setState(() => _hideResults = value),
                    ),
                    _durationRow(),
                  ]),
                  if (_quiz) ...[
                    const SizedBox(height: AppSpacing.lg),
                    _card([
                      _field(
                        _explanation,
                        AppStrings.t(
                          AppStringKeys
                              .pollComposerExplanationAfterIncorrectAnswer,
                        ),
                        multiline: true,
                      ),
                    ]),
                  ],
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
    bool multiline = false,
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
        maxLines: multiline ? 3 : 1,
        minLines: 1,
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

  Widget _optionRow(int index) {
    final c = context.colors;
    final option = _options[index];
    final isCorrect = _correct.contains(index);
    return Padding(
      padding: EdgeInsets.fromLTRB(SettingsMetrics.inset, 3, 4, 3),
      child: Row(
        children: [
          if (_quiz) ...[
            AppInteractiveSurface(
              semanticLabel: AppStrings.t(
                AppStringKeys.pollComposerCorrectAnswer,
              ),
              key: ValueKey('pollCorrect-$index'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _toggleCorrect(index),
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isCorrect ? AppTheme.brand : Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isCorrect ? AppTheme.brand : c.textTertiary,
                  ),
                ),
                child: isCorrect
                    ? const AppIcon(
                        HeroAppIcons.check,
                        size: 14,
                        color: Colors.white,
                      )
                    : null,
              ),
            ),
            const SizedBox(width: 10),
          ],
          if (option.mediaPath != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Image.file(
                File(option.mediaPath!),
                width: 38,
                height: 38,
                // A picked camera photo is tens of megabytes decoded.
                cacheWidth: 256,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: TextField(
              controller: option.text,
              maxLength: 100,
              buildCounter:
                  (
                    _, {
                    required currentLength,
                    required isFocused,
                    maxLength,
                  }) => null,
              style: SettingsMetrics.title(c.textPrimary),
              cursorColor: AppTheme.brand,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: AppStrings.t(AppStringKeys.pollComposerOptionLabel, {
                  'value1': index + 1,
                }),
                hintStyle: TextStyle(color: c.textTertiary),
              ),
            ),
          ),
          if (!isOhos)
            LabeledTap(
              label: AppStrings.t(
                option.mediaPath == null
                    ? AppStringKeys.editProfileAddPhoto
                    : AppStringKeys.chatInfoRemove,
              ),
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => option.mediaPath == null
                  ? _pickOptionMedia(index)
                  : setState(() => option.mediaPath = null),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  option.mediaPath == null
                      ? HeroAppIcons.image
                      : HeroAppIcons.circleXmark,
                  size: 19,
                  color: c.textSecondary,
                ),
              ),
            ),
          if (_options.length > 2)
            LabeledTap(
              label: AppStrings.t(AppStringKeys.chatInfoRemove),
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => _removeOption(index),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  HeroAppIcons.circleMinus,
                  size: 20,
                  color: AppTheme.tagRed.withValues(alpha: 0.8),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _addRow() {
    final enabled = !(_options.length >= _maxOptions);
    final color = AppTheme.brand.withValues(alpha: enabled ? 1 : 0.4);
    return SettingsRow(
      title: AppStringKeys.pollComposerAddOption,
      titleColor: color,
      leading: AppIcon(HeroAppIcons.plus, size: AppIconSize.xl, color: color),
      showChevron: false,
      onTap: enabled ? _addOption : null,
    );
  }

  Widget _toggleRow(String title, bool value, ValueChanged<bool>? onChanged) =>
      SettingsSwitchRow(
        title: title,
        value: value,
        enabled: onChanged != null,
        onChanged: (next) => onChanged?.call(next),
      );

  static const _durations = <(int, String)>[
    (0, AppStringKeys.pollComposerTimerNone),
    (300, AppStringKeys.pollComposerTimerFiveMinutes),
    (3600, AppStringKeys.pollComposerTimerOneHour),
    (86400, AppStringKeys.pollComposerTimerOneDay),
    (604800, AppStringKeys.pollComposerTimerOneWeek),
  ];

  Widget _durationRow() => SettingsRow(
    title: AppStringKeys.pollComposerClosePollAutomatically,
    value: _durations.firstWhere((duration) => duration.$1 == _openPeriod).$2,
    onTap: () async {
      final value = await _showDurationPicker();
      if (mounted && value != null) setState(() => _openPeriod = value);
    },
  );

  Future<int?> _showDurationPicker() => showAppModalSheet<int>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final c = sheetContext.colors;
      return SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.all(10),
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 20,
                offset: Offset(0, 7),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                child: Text(
                  AppStrings.t(
                    AppStringKeys.pollComposerClosePollAutomatically,
                  ),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
              for (final value in _durations)
                AppInteractiveSurface(
                  onTap: () => Navigator.of(sheetContext).pop(value.$1),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            value.$2,
                            style: TextStyle(
                              fontSize: 16,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        if (value.$1 == _openPeriod)
                          AppIcon(
                            HeroAppIcons.check,
                            size: 18,
                            color: AppTheme.brand,
                          ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _mediaRow({
    required String title,
    required String? path,
    required VoidCallback onTap,
    required VoidCallback? onRemove,
  }) => SettingsRow(
    title: title,
    leading: path == null
        ? const SettingsLeadingIcon(icon: HeroAppIcons.image)
        : ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Image.file(
              File(path),
              width: 28,
              height: 28,
              cacheWidth: 256,
              fit: BoxFit.cover,
            ),
          ),
    showChevron: false,
    // With a picture attached only the cross acts, so a stray click on the
    // row cannot drop it.
    onTap: onRemove == null ? onTap : null,
    trailing: onRemove == null
        ? null
        : LabeledTap(
            label: AppStrings.t(AppStringKeys.chatInfoRemove),
            onTap: onRemove,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: AppIcon(
                HeroAppIcons.circleXmark,
                size: AppIconSize.lg,
                color: context.colors.textTertiary,
              ),
            ),
          ),
  );
}
