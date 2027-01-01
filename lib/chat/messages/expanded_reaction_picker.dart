import 'dart:math' as math;

// The HarmonyOS SDK still exports ScrollCacheExtent only from rendering.
// ignore: unnecessary_import
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/labeled_tap.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../stickers/custom_emoji.dart';
import '../stickers/emoji_store.dart';
import 'message_action_menu.dart';
import 'message_reaction_availability.dart';
import 'quick_reaction_choice.dart';

/// The parent supplies the safe transcript area, with the message anchor
/// expressed in that area's coordinates.
class ExpandedReactionPicker extends StatefulWidget {
  const ExpandedReactionPicker({
    super.key,
    required this.availability,
    required this.packs,
    required this.anchor,
    required this.desktop,
    required this.outgoing,
    required this.onReaction,
    required this.onSettings,
  });

  final MessageReactionAvailability availability;
  final List<CustomEmojiPack> packs;
  final Offset? anchor;
  final bool desktop;
  final bool outgoing;
  final ValueChanged<QuickReactionChoice> onReaction;
  final VoidCallback onSettings;

  @override
  State<ExpandedReactionPicker> createState() => _ExpandedReactionPickerState();
}

class _ExpandedReactionPickerState extends State<ExpandedReactionPicker> {
  static const _cell = 40.0;
  static const _padding = 10.0;
  static const _tabHeight = 46.0;
  static const _maxRows = 6;
  static const _maxColumns = 7;
  int? _packId;

  @override
  void didUpdateWidget(ExpandedReactionPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.availability.allowArbitraryCustom ||
        !widget.packs.any((pack) => pack.id == _packId)) {
      _packId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MessageActionPalette.of(context);
    final packs = widget.availability.allowArbitraryCustom
        ? widget.packs
        : const <CustomEmojiPack>[];
    final pack = packs.where((p) => p.id == _packId).firstOrNull;
    final reactions = pack == null
        ? widget.availability.choices
        : [
            for (final item in pack.emoji)
              if (item.customEmojiId != 0)
                QuickReactionChoice.custom(item.customEmojiId),
          ];

    return LayoutBuilder(
      builder: (context, bounds) {
        // Keep the tabs available even when the keyboard shrinks the overlay.
        final capacity = ((bounds.maxWidth - 2 * _padding) / _cell)
            .floor()
            .clamp(1, _maxColumns);
        final columns = packs.isEmpty
            ? reactions.length.clamp(1, capacity)
            : capacity;
        final rows = (reactions.length / columns).ceil().clamp(1, _maxRows);
        final width = math.min(bounds.maxWidth, 2 * _padding + columns * _cell);
        final height = math.min(
          bounds.maxHeight,
          2 * _padding + _tabHeight + rows * _cell,
        );
        final maxLeft = bounds.maxWidth - width;
        final maxTop = bounds.maxHeight - height;
        final anchor = widget.anchor;
        final left = widget.desktop
            ? (anchor?.dx ?? 0.0).clamp(0.0, maxLeft)
            : widget.outgoing
            ? maxLeft
            : 0.0;
        final top = anchor == null
            ? maxTop / 2
            : (widget.desktop ? anchor.dy : anchor.dy - height - 8).clamp(
                0.0,
                maxTop,
              );
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: Container(
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  boxShadow: [BoxShadow(color: palette.shadow, blurRadius: 12)],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Expanded(
                      child: _grid(pack?.id, reactions, columns, palette),
                    ),
                    SizedBox(
                      height: math.min(height, _tabHeight),
                      child: _reactionTabStrip(packs, palette),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _grid(
    int? packId,
    List<QuickReactionChoice> reactions,
    int columns,
    MessageActionPalette palette,
  ) => GridView.builder(
    key: ValueKey(packId),
    primary: false,
    // Preload one row without animating a second screen of emoji.
    scrollCacheExtent: const ScrollCacheExtent.pixels(_cell),
    padding: const EdgeInsets.all(_padding),
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisExtent: _cell,
    ),
    itemCount: reactions.length,
    itemBuilder: (context, index) {
      final reaction = reactions[index];
      return AppInteractiveSurface(
        key: ValueKey('expanded-reaction-${reaction.storageValue}'),
        onTap: () => widget.onReaction(reaction),
        child: Center(
          child: reaction.isCustom
              ? CustomEmojiView(
                  id: reaction.customEmojiId,
                  size: 26,
                  color: palette.foreground,
                )
              : Text(reaction.emoji, style: const TextStyle(fontSize: 26)),
        ),
      );
    },
  );

  Widget _reactionTabStrip(
    List<CustomEmojiPack> packs,
    MessageActionPalette palette,
  ) {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.divider, width: 0.5)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        children: [
          _tab(
            null,
            AppStrings.t(AppStringKeys.composerEmoji),
            AppIcon(
              HeroAppIcons.faceSmile,
              size: 22,
              color: palette.foreground.withValues(alpha: 0.7),
            ),
          ),
          for (final pack in packs)
            _tab(
              pack.id,
              pack.title,
              pack.emoji.isNotEmpty && pack.emoji.first.customEmojiId != 0
                  ? CustomEmojiView(
                      id: pack.emoji.first.customEmojiId,
                      size: 26,
                      color: palette.foreground,
                    )
                  : AppIcon(
                      HeroAppIcons.objectGroup,
                      size: 20,
                      color: palette.foreground.withValues(alpha: 0.7),
                    ),
            ),
          LabeledTap(
            key: const ValueKey('quick-reaction-settings'),
            label: AppStrings.t(AppStringKeys.quickReactionsTitle),
            onTap: widget.onSettings,
            child: SizedBox(
              width: 40,
              height: 36,
              child: Center(
                child: AppIcon(
                  HeroAppIcons.gear,
                  size: 21,
                  color: palette.foreground.withValues(alpha: 0.7),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tab(int? id, String label, Widget child) {
    final selected = _packId == id;
    return LabeledTap(
      key: ValueKey('reaction-tab-${id ?? "standard"}'),
      label: label,
      selected: selected,
      onTap: () => setState(() => _packId = id),
      child: Container(
        width: 40,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppTheme.brand.withValues(alpha: 0.18) : null,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: SizedBox(width: 28, height: 28, child: Center(child: child)),
      ),
    );
  }
}
