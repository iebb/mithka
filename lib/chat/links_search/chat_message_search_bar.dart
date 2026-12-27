//
//  chat_message_search_bar.dart
//
//  The surfaces in-chat search draws over an open conversation: the header
//  field that replaces the chat title, the compact navigator that replaces the
//  composer on a phone, and the results list a wide chat keeps beside the
//  transcript. None of them touch TDLib — they read and drive
//  `ChatMessageSearchController`.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../app/ipad_window_chrome.dart';
import '../../chats/search_token_suggestions.dart';
import '../../chats/search_token_views.dart';
import '../../components/app_date_picker.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/photo_avatar.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../platform/adaptive_platform.dart';
import '../../platform/keyboard_modifiers.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/date_text.dart';
import 'chat_message_search_controller.dart';

/// The chat header while search is on: back out of search, type, and — where
/// there is room for them — step between hits without leaving the field.
class ChatSearchHeaderBar extends StatelessWidget {
  const ChatSearchHeaderBar({
    super.key,
    required this.controller,
    required this.height,
    required this.onClose,
    this.backgroundColor,
    this.showDivider = true,
    this.showSteppers = false,
    this.onJumpToMessage,
    this.onDateJump,
  });

  final ChatMessageSearchController controller;
  final double height;
  final VoidCallback onClose;
  final Color? backgroundColor;
  final bool showDivider;

  /// Wide layouts keep the up/down controls in the header because the composer
  /// stays put; narrow ones get them in [ChatSearchNavigator] instead.
  final bool showSteppers;

  /// Moves the transcript to the message a picked calendar date resolves to.
  ///
  /// The date jump is not a search hit — nothing is marked, the counter is
  /// untouched — so the landing is the caller's plain scroll, not
  /// [ChatMessageSearchController.onActivateResult].
  final ValueChanged<ChatMessage>? onJumpToMessage;

  /// Owns the date lookup, waiting feedback, landing and failure reporting.
  /// When null, the header keeps its standalone lookup + [onJumpToMessage]
  /// fallback.
  final Future<void> Function(DateTime date)? onDateJump;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final c = context.colors;
    return Container(
      key: const ValueKey('chatSearchHeader'),
      padding: headerChromePaddingOf(context),
      decoration: BoxDecoration(
        color: backgroundColor ?? c.navBar,
        border: showDivider
            ? Border(bottom: BorderSide(color: c.divider, width: 0.5))
            : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
              child: _fieldRow(context, c),
            ),
          ),
          ChatSearchFilterStrip(controller: controller),
        ],
      ),
    );
  }

  Widget _fieldRow(BuildContext context, AppColors c) => Row(
    children: [
      AppInteractiveSurface(
        key: const ValueKey('chatSearchClose'),
        semanticLabel: AppStringKeys.navigationBack.l10n(context),
        onTap: onClose,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: SizedBox(
          width: AppMetric.hitTarget,
          height: AppMetric.hitTarget,
          child: Center(
            child: AppIcon(
              HeroAppIcons.chevronLeft,
              size: AppIconSize.nav,
              color: c.textPrimary,
            ),
          ),
        ),
      ),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: _ChatSearchField(controller: controller, onClose: onClose),
      ),
      if (onJumpToMessage != null || onDateJump != null) ...[
        const SizedBox(width: AppSpacing.xs),
        _ChatSearchDateJump(
          controller: controller,
          onJumpToMessage: onJumpToMessage,
          onDateJump: onDateJump,
        ),
      ],
      if (showSteppers) ...[
        const SizedBox(width: AppSpacing.sm),
        ChatSearchSteppers(controller: controller),
      ],
    ],
  );
}

/// The calendar affordance beside the search field: pick a date, land on the
/// first message of that day — the same jump the official clients keep behind
/// a calendar icon in search.
class _ChatSearchDateJump extends StatelessWidget {
  const _ChatSearchDateJump({
    required this.controller,
    required this.onJumpToMessage,
    required this.onDateJump,
  });

  final ChatMessageSearchController controller;
  final ValueChanged<ChatMessage>? onJumpToMessage;
  final Future<void> Function(DateTime date)? onDateJump;

  Future<void> _pick(BuildContext context) async {
    final session = controller.sessionToken;
    if (session == 0) return;
    final now = DateTime.now();
    final date = await showAppDatePicker(
      context,
      title: AppStringKeys.chatSearchJumpToDate.l10n(context),
      initialDate: now,
      firstDate: DateTime(2009, 8),
      lastDate: now,
      allowUnprovenDays: true,
      selectableDayPredicate: (day) async {
        // `hasMessages` proves the day holds messages; `empty` proves it holds
        // none. `unresolved` (404, history not loaded, any error) proves
        // nothing — and "cannot prove" is not "proof of empty": an unresolved
        // day is still offered as tappable so the user can attempt the jump.
        // TDLib's anchor query loads history as a side effect, so the jump can
        // settle where the probe could not. Only a proven-empty day stays
        // rejected, keeping unproven days distinguishable from empty ones.
        final probe = await controller.probeDayMessages(day);
        return probe == DateDayProbe.empty
            ? AppDateDayProbe.rejected
            : AppDateDayProbe.proven;
      },
    );
    if (date == null || !context.mounted) return;
    if (!controller.isCurrentSession(session)) return;
    final onDateJump = this.onDateJump;
    if (onDateJump != null) {
      await onDateJump(date);
      return;
    }
    final lookup = await controller.messageAtDate(date);
    // A lookup superseded by a close/reopen (or a newer pick) must neither
    // land nor toast: the answer belongs to a session the user left behind.
    if (!lookup.current || !controller.isCurrentSession(session)) return;
    if (!context.mounted) return;
    final message = lookup.message;
    if (message == null) {
      // "No messages on that date" is only true when the day was proven
      // empty. A walk that failed or stopped moving must say so instead of
      // pretending the day had nothing.
      showToast(
        context,
        lookup.emptyDay
            ? AppStringKeys.chatSearchNoMessagesAtDate.l10n(context)
            : AppStringKeys.chatSearchDateJumpFailed.l10n(context),
      );
      return;
    }
    onJumpToMessage?.call(message);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      key: const ValueKey('chatSearchDateJump'),
      semanticLabel: AppStringKeys.chatSearchJumpToDate.l10n(context),
      onTap: () => unawaited(_pick(context)),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(
        width: AppMetric.hitTarget,
        height: AppMetric.hitTarget,
        child: Center(
          child: AppIcon(
            HeroAppIcons.calendarDays,
            size: AppIconSize.nav,
            color: c.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// The independent sender filter. Unset it reads as a plain "From" chip; once
/// a sender is picked it carries their name and its own clear affordance. It
/// sits beside the message-kind chips so the sender, the kind and the typed
/// text can all be combined.
class _ChatSearchFromFilter extends StatelessWidget {
  const _ChatSearchFromFilter({required this.controller});

  final ChatMessageSearchController controller;

  @override
  Widget build(BuildContext context) {
    final sender = controller.senderName;
    if (sender == null) {
      return SettingsFilterChip(
        key: const ValueKey('chatSearchFromFilter'),
        label: AppStringKeys.chatSearchFromFilter.l10n(context),
        icon: HeroAppIcons.circleUser,
        selected: false,
        onTap: () => unawaited(
          showChatSearchSenderPicker(context: context, controller: controller),
        ),
      );
    }
    final c = context.colors;
    final dense = isDesktopTargetPlatform();
    final radius = BorderRadius.circular(dense ? 8 : 18);
    final foreground = c.linkBlue;
    return AppInteractiveSurface(
      key: const ValueKey('chatSearchFromFilter'),
      semanticLabel: sender,
      selected: true,
      onTap: () => unawaited(
        showChatSearchSenderPicker(context: context, controller: controller),
      ),
      borderRadius: radius,
      child: Container(
        constraints: BoxConstraints(minHeight: dense ? 36 : 42),
        padding: const EdgeInsetsDirectional.only(start: 12, end: 2),
        decoration: BoxDecoration(
          color: foreground.withValues(alpha: 0.13),
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              HeroAppIcons.circleUser,
              size: dense ? 15 : 18,
              color: foreground,
            ),
            const SizedBox(width: AppSpacing.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Text(
                sender,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground,
                  fontSize: dense ? AppTextSize.footnote : AppTextSize.callout,
                  fontWeight: AppTextWeight.semibold,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xxs),
            AppInteractiveSurface(
              key: const ValueKey('chatSearchFromFilterRemove'),
              semanticLabel: AppStringKeys.chatSearchFromClear.l10n(context),
              onTap: controller.clearSender,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: SizedBox.square(
                dimension: 26,
                child: Center(
                  child: AppIcon(
                    HeroAppIcons.xmark,
                    size: AppIconSize.sm,
                    color: foreground,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Narrows a chat's search: the sender to narrow to, then the kind of message.
///
/// The strip stays out of the way until search is actually open, and scrolls
/// horizontally so a narrow phone never truncates the last chip.
class ChatSearchFilterStrip extends StatelessWidget {
  const ChatSearchFilterStrip({super.key, required this.controller});

  static const double height = 44;

  final ChatMessageSearchController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => SizedBox(
      key: const ValueKey('chatSearchFilterStrip'),
      height: height,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.xs,
        ),
        child: Row(
          children: [
            _ChatSearchFromFilter(controller: controller),
            Container(
              width: 0.5,
              height: 20,
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              color: context.colors.divider,
            ),
            for (var i = 0; i < ChatSearchFilter.values.length; i++) ...[
              if (i > 0) const SizedBox(width: AppSpacing.sm),
              SettingsFilterChip(
                key: ValueKey(
                  'chatSearchFilter-${ChatSearchFilter.values[i].name}',
                ),
                label: ChatSearchFilter.values[i].labelKey.l10n(context),
                selected: controller.filter == ChatSearchFilter.values[i],
                onTap: () => controller.setFilter(ChatSearchFilter.values[i]),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Lets the user pick the sender in-chat search narrows to. The chat's members
/// are listed with avatars and searchable by name, username or id; picking one
/// keeps the typed text and the kind filter untouched.
Future<void> showChatSearchSenderPicker({
  required BuildContext context,
  required ChatMessageSearchController controller,
}) {
  final c = context.colors;
  return showAppModalSheet<void>(
    context: context,
    backgroundColor: c.panelBackground,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.72,
    ),
    builder: (sheetContext) => _ChatSearchSenderPicker(controller: controller),
  );
}

class _ChatSearchSenderPicker extends StatefulWidget {
  const _ChatSearchSenderPicker({required this.controller});

  final ChatMessageSearchController controller;

  @override
  State<_ChatSearchSenderPicker> createState() =>
      _ChatSearchSenderPickerState();
}

class _ChatSearchSenderPickerState extends State<_ChatSearchSenderPicker> {
  static const Duration _debounceDelay = Duration(milliseconds: 220);

  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode();
  List<ChatSearchTokenSuggestion> _suggestions = const [];
  bool _loading = true;
  Timer? _debounce;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
    unawaited(_load(''));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () => unawaited(_load(_query.text)));
  }

  Future<void> _load(String query) async {
    final generation = ++_generation;
    if (mounted && !_loading) setState(() => _loading = true);
    List<ChatSearchTokenSuggestion> results;
    try {
      results = await widget.controller.suggestSenders(query);
    } catch (_) {
      results = const [];
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _suggestions = results;
      _loading = false;
    });
  }

  void _pick(ChatSearchTokenSuggestion suggestion) {
    widget.controller.setSender(userId: suggestion.id, name: suggestion.title);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppStringKeys.searchTokenFromTitle.l10n(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.callout(
                        c.textPrimary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Container(
                height: AppMetric.searchHeight,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                decoration: BoxDecoration(
                  color: c.searchFill,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  border: Border.all(
                    color: c.divider.withValues(alpha: 0.55),
                    width: 0.5,
                  ),
                ),
                child: Row(
                  children: [
                    AppIcon(
                      HeroAppIcons.magnifyingGlass,
                      size: AppMetric.searchIcon,
                      color: c.textTertiary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('chatSearchFromSearchField'),
                        controller: _query,
                        focusNode: _focus,
                        autocorrect: false,
                        style: AppTextStyle.body(c.textPrimary),
                        cursorColor: AppTheme.brand,
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          hintText: AppStringKeys.chatSearchFromSearchHint.l10n(
                            context,
                          ),
                          hintStyle: AppTextStyle.body(c.textTertiary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: _loading && _suggestions.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(AppSpacing.section),
                      child: Center(child: AppActivityIndicator(size: 22)),
                    )
                  : SearchTokenSuggestionList(
                      key: const ValueKey('chatSearchSenderList'),
                      suggestions: _suggestions,
                      onPick: _pick,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatSearchField extends StatelessWidget {
  const _ChatSearchField({required this.controller, required this.onClose});

  final ChatMessageSearchController controller;
  final VoidCallback onClose;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        keyboardModifiersPressed(
          allowShift:
              event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter,
        )) {
      return KeyEventResult.ignored;
    }
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final shift =
        pressed.contains(LogicalKeyboardKey.shiftLeft) ||
        pressed.contains(LogicalKeyboardKey.shiftRight);
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        // Enter walks back through time, matching the up control; shift
        // reverses it, the way a find bar behaves everywhere else.
        if (shift) {
          controller.stepNewer();
        } else {
          unawaited(controller.stepOlder());
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        onClose();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final counter = controller.hasResults
        ? AppStrings.t(AppStringKeys.chatSearchMatchCounter, {
            'value1': '${controller.matchPosition}',
            'value2': '${controller.matchCount}',
          })
        : null;
    return Container(
      height: AppMetric.searchHeight,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      decoration: BoxDecoration(
        color: c.insetFill,
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(
          color: controller.focusNode.hasFocus
              ? AppTheme.brand.withValues(alpha: 0.72)
              : c.divider.withValues(alpha: 0.55),
          width: controller.focusNode.hasFocus ? 1.25 : 0.5,
        ),
      ),
      child: Row(
        children: [
          AppIcon(
            HeroAppIcons.magnifyingGlass,
            size: AppMetric.searchIcon,
            color: c.textTertiary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Focus(
              onKeyEvent: _handleKey,
              child: TextField(
                key: const ValueKey('chatSearchField'),
                controller: controller.textController,
                focusNode: controller.focusNode,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                style: AppTextStyle.body(c.textPrimary),
                cursorColor: AppTheme.brand,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: AppStringKeys.chatSearchInThisChat.l10n(context),
                  hintStyle: AppTextStyle.body(c.textTertiary),
                ),
                onChanged: controller.updateQuery,
                onSubmitted: (_) => unawaited(controller.stepOlder()),
              ),
            ),
          ),
          if (counter != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Text(
              counter,
              key: const ValueKey('chatSearchCounter'),
              style: AppTextStyle.caption(c.textTertiary),
            ),
          ],
          if (controller.hasQuery) ...[
            const SizedBox(width: AppSpacing.xs),
            AppInteractiveSurface(
              key: const ValueKey('chatSearchClear'),
              semanticLabel: AppStringKeys.desktopSearchClear.l10n(context),
              onTap: controller.clear,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: SizedBox.square(
                dimension: 24,
                child: Center(
                  child: AppIcon(
                    HeroAppIcons.xmark,
                    size: AppIconSize.xs,
                    color: c.textTertiary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Up (older) / down (newer) hit controls, sized for both a header row and a
/// thumb-height navigator.
class ChatSearchSteppers extends StatelessWidget {
  const ChatSearchSteppers({super.key, required this.controller});

  final ChatMessageSearchController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ChatSearchStepper(
          key: const ValueKey('chatSearchStepOlder'),
          icon: HeroAppIcons.chevronUp,
          label: AppStringKeys.chatSearchOlderMatch.l10n(context),
          enabled: controller.canStepOlder,
          onTap: () => unawaited(controller.stepOlder()),
        ),
        _ChatSearchStepper(
          key: const ValueKey('chatSearchStepNewer'),
          icon: HeroAppIcons.chevronDown,
          label: AppStringKeys.chatSearchNewerMatch.l10n(context),
          enabled: controller.canStepNewer,
          onTap: controller.stepNewer,
        ),
      ],
    ),
  );
}

class _ChatSearchStepper extends StatelessWidget {
  const _ChatSearchStepper({
    super.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final AppIconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      semanticLabel: label,
      enabled: enabled,
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(
        width: AppMetric.hitTarget,
        height: AppMetric.hitTarget,
        child: Center(
          child: AppIcon(
            icon,
            size: AppIconSize.lg,
            color: enabled
                ? c.textPrimary
                : c.textTertiary.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

/// Replaces the composer while searching a narrow chat: how many hits there
/// are, a way to see them all, and the two stepper controls.
class ChatSearchNavigator extends StatelessWidget {
  const ChatSearchNavigator({
    super.key,
    required this.controller,
    required this.onShowResults,
  });

  static const double height = 48;

  final ChatMessageSearchController controller;
  final VoidCallback onShowResults;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final c = context.colors;
    final canShowResults = controller.hasResults;
    return Container(
      key: const ValueKey('chatSearchNavigator'),
      decoration: BoxDecoration(
        color: c.navBar,
        border: Border(top: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: AppInteractiveSurface(
                    key: const ValueKey('chatSearchShowResults'),
                    semanticLabel: AppStringKeys.chatSearchAllResults.l10n(
                      context,
                    ),
                    enabled: canShowResults,
                    onTap: canShowResults ? onShowResults : null,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              chatSearchStatusLabel(context, controller),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote(
                                canShowResults ? c.textPrimary : c.textTertiary,
                              ),
                            ),
                          ),
                          if (canShowResults) ...[
                            const SizedBox(width: AppSpacing.sm),
                            AppIcon(
                              HeroAppIcons.chevronUp,
                              size: AppIconSize.xs,
                              color: c.textTertiary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                ChatSearchSteppers(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One-line state for the navigator and the results header.
String chatSearchStatusLabel(
  BuildContext context,
  ChatMessageSearchController controller,
) {
  if (!controller.hasSearch) {
    return AppStringKeys.chatSearchMessagePlaceholder.l10n(context);
  }
  if (controller.hasResults) {
    return AppStrings.plural(
      AppStringKeys.chatSearchResultCount,
      controller.matchCount,
    );
  }
  return controller.isLoading
      ? AppStringKeys.chatSearchSearching.l10n(context)
      : AppStringKeys.chatSearchNoMessagesFound.l10n(context);
}

/// The hit list a wide chat keeps beside the transcript. The same list is what
/// a narrow chat shows in its results sheet.
class ChatSearchResultsPane extends StatefulWidget {
  const ChatSearchResultsPane({
    super.key,
    required this.controller,
    required this.peerTitle,
    required this.onSelect,
    this.showHeader = true,
    this.backgroundColor,
    this.revealActiveOnOpen = false,
  });

  final ChatMessageSearchController controller;
  final String peerTitle;
  final ValueChanged<ChatMessage> onSelect;
  final bool showHeader;

  /// Defaults to the trailing-pane wash. A full screen passes the page
  /// background so the list does not read as a pane floating on itself.
  final Color? backgroundColor;

  /// Reveals the active hit once when this list mounts. Inline panes leave this
  /// off so controller updates never move a list the user is reading.
  final bool revealActiveOnOpen;

  @override
  State<ChatSearchResultsPane> createState() => _ChatSearchResultsPaneState();
}

class _ChatSearchResultsPaneState extends State<ChatSearchResultsPane> {
  static const int _maxRevealPasses = 6;
  static const double _revealAlignment = 0.4;
  static const double _fallbackRowHeight = 88;

  final GlobalKey _listKey = GlobalKey();
  ScrollController? _scrollController;
  bool _revealCancelled = false;

  @override
  void initState() {
    super.initState();
    if (widget.revealActiveOnOpen) {
      _scrollController = ScrollController();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _revealCancelled) return;
        final results = widget.controller.results;
        final activeIndex = widget.controller.activeIndex;
        if (activeIndex <= 0 || activeIndex >= results.length) return;
        _revealStep(
          0,
          targetIndex: activeIndex,
          targetId: results[activeIndex].id,
        );
      });
    }
  }

  @override
  void dispose() {
    _revealCancelled = true;
    _scrollController?.dispose();
    super.dispose();
  }

  void _scheduleRevealStep(
    int nextPass, {
    required int targetIndex,
    required int targetId,
  }) {
    if (nextPass >= _maxRevealPasses) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _revealCancelled) return;
      _revealStep(nextPass, targetIndex: targetIndex, targetId: targetId);
    });
  }

  void _revealStep(
    int pass, {
    required int targetIndex,
    required int targetId,
  }) {
    final scrollController = _scrollController;
    final listContext = _listKey.currentContext;
    if (!mounted ||
        _revealCancelled ||
        scrollController == null ||
        !scrollController.hasClients ||
        listContext == null) {
      return;
    }
    final position = scrollController.position;
    if (!position.hasContentDimensions) {
      _scheduleRevealStep(
        pass + 1,
        targetIndex: targetIndex,
        targetId: targetId,
      );
      return;
    }
    final listRender = listContext.findRenderObject();
    if (listRender is! RenderBox ||
        !listRender.attached ||
        !listRender.hasSize) {
      _scheduleRevealStep(
        pass + 1,
        targetIndex: targetIndex,
        targetId: targetId,
      );
      return;
    }
    final viewportTop = listRender.localToGlobal(Offset.zero).dy;
    final viewportHeight = listRender.size.height;
    final rootElement = listContext is Element ? listContext : null;
    if (rootElement == null) return;

    final targetKey = ValueKey<String>('chatSearchResult-$targetId');
    final targetContext = _findElementContext(rootElement, targetKey);
    final targetRender = targetContext?.findRenderObject();
    if (targetContext != null &&
        targetContext.mounted &&
        targetRender is RenderBox &&
        targetRender.attached &&
        targetRender.hasSize) {
      final targetOrigin = targetRender.localToGlobal(Offset.zero);
      final rowTop = targetOrigin.dy;
      final rowBottom = rowTop + targetRender.size.height;
      final comfortablyVisible =
          rowTop >= viewportTop + 4 &&
          rowBottom <= viewportTop + viewportHeight - 4;
      if (comfortablyVisible) return;
      unawaited(
        Scrollable.ensureVisible(targetContext, alignment: _revealAlignment),
      );
    } else {
      final estimate = _estimateTargetOffset(
        position: position,
        rootElement: rootElement,
        targetIndex: targetIndex,
        viewportTop: viewportTop,
        viewportHeight: viewportHeight,
      );
      if ((estimate - position.pixels).abs() > 0.5) {
        position.jumpTo(estimate);
      }
    }

    _scheduleRevealStep(pass + 1, targetIndex: targetIndex, targetId: targetId);
  }

  double _estimateTargetOffset({
    required ScrollPosition position,
    required Element rootElement,
    required int targetIndex,
    required double viewportTop,
    required double viewportHeight,
  }) {
    final rowElements = <Element>[];
    void collectRows(Element element) {
      if (element.widget is ChatSearchResultRow) {
        rowElements.add(element);
        return;
      }
      element.visitChildElements(collectRows);
    }

    rootElement.visitChildElements(collectRows);

    var rowHeight = _fallbackRowHeight;
    int? anchorIndex;
    double? anchorTop;
    var measuredCount = 0;
    var measuredTotal = 0.0;
    var closestDistance = double.infinity;
    final results = widget.controller.results;

    for (final rowElement in rowElements) {
      final render = rowElement.findRenderObject();
      if (render is! RenderBox || !render.attached || !render.hasSize) continue;
      measuredCount++;
      measuredTotal += render.size.height;
      final top = render.localToGlobal(Offset.zero).dy;
      final center = top + render.size.height / 2;
      final distance = (center - (viewportTop + viewportHeight / 2)).abs();
      if (distance < closestDistance) {
        final message = (rowElement.widget as ChatSearchResultRow).message;
        final index = results.indexWhere((item) => item.id == message.id);
        if (index >= 0) {
          closestDistance = distance;
          anchorIndex = index;
          anchorTop = top;
        }
      }
    }
    if (measuredCount > 0) rowHeight = measuredTotal / measuredCount;

    final double estimate;
    if (anchorIndex != null && anchorTop != null) {
      final targetTopAtCurrentScroll =
          anchorTop + (targetIndex - anchorIndex) * rowHeight;
      final desiredTargetTop =
          viewportTop + (viewportHeight - rowHeight) * _revealAlignment;
      estimate =
          position.pixels + (targetTopAtCurrentScroll - desiredTargetTop);
    } else {
      estimate =
          targetIndex * rowHeight -
          (viewportHeight - rowHeight) * _revealAlignment;
    }
    return estimate
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
  }

  BuildContext? _findElementContext(Element root, Key key) {
    BuildContext? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget.key == key) {
        found = element;
        return;
      }
      element.visitChildElements(visit);
    }

    root.visitChildElements(visit);
    return found;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final controller = widget.controller;
    final c = context.colors;
    return ColoredBox(
      key: const ValueKey('chatSearchResultsPane'),
      color: widget.backgroundColor ?? c.panelBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHeader) ...[
            SizedBox(
              height: 40,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        chatSearchStatusLabel(context, controller),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.callout(
                          c.textPrimary,
                          weight: AppTextWeight.medium,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.divider),
          ],
          Expanded(child: _list(context)),
        ],
      ),
    );
  }

  Widget _list(BuildContext context) {
    final controller = widget.controller;
    final c = context.colors;
    if (!controller.hasResults) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.section),
          child: Text(
            chatSearchStatusLabel(context, controller),
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textTertiary),
          ),
        ),
      );
    }
    final results = controller.results;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        final metrics = notification.metrics;
        if (metrics.axis == Axis.vertical &&
            metrics.extentAfter < 320 &&
            controller.hasMore) {
          controller.loadMore();
        }
        return false;
      },
      child: KeyedSubtree(
        key: _listKey,
        child: ListView.builder(
          key: const ValueKey('chatSearchResultsList'),
          controller: _scrollController,
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          itemCount: results.length,
          itemBuilder: (context, index) {
            final message = results[index];
            return ChatSearchResultRow(
              message: message,
              query: controller.query,
              peerTitle: widget.peerTitle,
              selected: index == controller.activeIndex,
              onTap: () => widget.onSelect(message),
            );
          },
        ),
      ),
    );
  }
}

/// One hit: who said it, when, and the matched run inside the message.
class ChatSearchResultRow extends StatelessWidget {
  const ChatSearchResultRow({
    super.key,
    required this.message,
    required this.query,
    required this.peerTitle,
    required this.selected,
    required this.onTap,
  });

  final ChatMessage message;
  final String query;
  final String peerTitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // The row names the person who sent the hit (or the chat for a channel
    // post), never their custom title: the title rides as a small badge beside
    // the name, the same way a transcript bubble shows a sender tag.
    final name = message.senderName ?? peerTitle;
    final senderTitle = message.senderTitle?.trim();
    final showTitleBadge =
        !message.senderIsChat && (senderTitle?.isNotEmpty ?? false);
    final snippet = message.text.trim().isEmpty
        ? AppStringKeys.chatSearchMessageResultLabel.l10n(context)
        : message.text.replaceAll('\n', ' ');
    return AppInteractiveSurface(
      key: ValueKey('chatSearchResult-${message.id}'),
      onTap: onTap,
      selected: selected,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.quick),
        curve: AppMotion.standard,
        color: selected
            ? AppTheme.brand.withValues(alpha: 0.12)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhotoAvatar(
              title: name,
              photo: message.senderPhoto,
              size: 32,
              allowAnimation: false,
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.footnote(
                                  c.textPrimary,
                                  weight: AppTextWeight.medium,
                                ),
                              ),
                            ),
                            if (showTitleBadge) ...[
                              const SizedBox(width: AppSpacing.xs),
                              RoleTag(
                                role: message.senderRole ?? MemberRole.member,
                                title: senderTitle,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        DateText.listLabel(message.date),
                        style: AppTextStyle.tiny(c.textTertiary),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text.rich(
                    TextSpan(
                      children: chatSearchHighlightSpans(
                        text: snippet,
                        query: query,
                        matchStyle: TextStyle(
                          color: AppTheme.brand,
                          fontWeight: AppTextWeight.medium,
                        ),
                      ),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption(
                      c.textSecondary,
                    ).copyWith(height: 1.3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The narrow-layout equivalent of the results pane, presented as a sheet so
/// the transcript stays behind it.
Future<void> showChatSearchResultsSheet({
  required BuildContext context,
  required ChatMessageSearchController controller,
  required String peerTitle,
  required ValueChanged<ChatMessage> onSelect,
}) {
  final c = context.colors;
  return showAppModalSheet<void>(
    context: context,
    backgroundColor: c.panelBackground,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.62,
    ),
    builder: (sheetContext) => AnimatedBuilder(
      animation: controller,
      builder: (_, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: AppSpacing.lg,
              right: AppSpacing.lg,
              bottom: AppSpacing.md,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    chatSearchStatusLabel(sheetContext, controller),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.callout(
                      sheetContext.colors.textPrimary,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ChatSearchResultsPane(
              controller: controller,
              peerTitle: peerTitle,
              showHeader: false,
              revealActiveOnOpen: true,
              onSelect: (message) {
                Navigator.of(sheetContext).pop();
                onSelect(message);
              },
            ),
          ),
        ],
      ),
    ),
  );
}
