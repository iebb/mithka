import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../chat/chat_view.dart';
import '../../chat/links_search/link_handler.dart';
import '../../chat/messages/message_bubble_chat_preview.dart';
import '../../chat/messages/message_bubble_repository_view.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../theme/app_theme.dart';
import '../../theme/custom_message_bubble_background.dart';
import '../../theme/message_bubble_background.dart';
import '../../theme/theme_controller.dart';

typedef CustomMessageBubblePngPicker = Future<Uint8List?> Function();

class MessageBubbleSettingsView extends StatefulWidget {
  const MessageBubbleSettingsView({
    super.key,
    this.importer,
    this.pickCustomPng,
  });

  // Retained for source compatibility with embedders while the public channel
  // replaces the old local file picker.
  final CustomMessageBubbleImporter? importer;
  final CustomMessageBubblePngPicker? pickCustomPng;

  @override
  State<MessageBubbleSettingsView> createState() =>
      _MessageBubbleSettingsViewState();
}

class _MessageBubbleSettingsViewState extends State<MessageBubbleSettingsView> {
  bool _opening = false;

  Future<void> _openRepository() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final chat = await TdClient.shared.query({
        '@type': 'searchPublicChat',
        'username': messageBubbleRepositoryUsername,
      });
      final chatId = chat.int64('id');
      if (chatId == null || chatId == 0) throw StateError('Channel not found');
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatView(
            chatId: chatId,
            title:
                chat.str('title') ??
                AppStrings.t(AppStringKeys.messageBubbleRepoTitle),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.messageBubbleSettingsOpenFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final custom = theme.customMessageBubbleBackground;
    final sourceLink =
        custom?.sourceMessageLink ??
        theme.messageBubbleBackground.repositoryLink;
    final brightness = Theme.of(context).brightness;
    final cloudTheme = theme.cloudThemeFor(brightness);
    final incomingBackground = theme.effectiveMessageBubbleBackgroundSpecFor(
      outgoing: false,
    );
    final outgoingBackground = theme.effectiveMessageBubbleBackgroundSpecFor(
      outgoing: true,
    );
    final showIncomingSurface = theme.shouldRenderMessageBubbleSurface(
      outgoing: false,
      brightness: brightness,
    );
    final showOutgoingSurface = theme.shouldRenderMessageBubbleSurface(
      outgoing: true,
      brightness: brightness,
    );
    final showBubbleCustomization =
        theme.messageBubblesEnabled ||
        incomingBackground.isDecorative ||
        outgoingBackground.isDecorative;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceMessageBubbles),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsCard.rows(
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('message-bubbles-enabled'),
                title: AppStrings.t(AppStringKeys.appearanceShowMessageBubbles),
                value: theme.messageBubblesEnabled,
                onChanged: (value) => theme.messageBubblesEnabled = value,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.message),
              ),
            ],
          ),
          SettingsNote(
            text: AppStrings.t(
              AppStringKeys.appearanceShowMessageBubblesDescription,
            ),
          ),
          const SizedBox(height: 16),
          MessageBubbleChatPreview(
            incomingBackground: incomingBackground,
            outgoingBackground: outgoingBackground,
            showIncomingSurface: showIncomingSurface,
            showOutgoingSurface: showOutgoingSurface,
            incomingSurfaceColor: cloudTheme?.incomingColor,
            outgoingSurfaceColor: cloudTheme?.outgoingColor,
            incomingTextColor: cloudTheme?.incomingTextColor,
            outgoingTextColor: cloudTheme?.outgoingTextColor,
          ),
          if (showBubbleCustomization) ...[
            _applicationScopeCard(context, theme),
            const SizedBox(height: 16),
            SettingsPanel(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const SettingsLeadingIcon(icon: HeroAppIcons.palette),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '@msgbubble repository',
                          style: SettingsMetrics.title(c.textPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppStrings.t(
                      AppStringKeys.messageBubbleSettingsRepoDescription,
                    ),
                    style: TextStyle(
                      color: c.textSecondary,
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                  if (sourceLink != null) ...[
                    const SizedBox(height: 10),
                    AppInteractiveSurface(
                      onTap: () => openLink(context, sourceLink),
                      child: Text(
                        sourceLink,
                        style: TextStyle(
                          color: AppTheme.brand,
                          fontSize: 13,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 15),
                  SettingsButton(
                    key: const ValueKey('messageBubbleOpenRepository'),
                    label: AppStringKeys.messageBubbleSettingsOpenRepo,
                    busy: _opening,
                    onTap: _openRepository,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _applicationScopeCard(BuildContext context, ThemeController theme) {
    SettingsChoiceRow choice(
      String label,
      MessageBubbleApplicationScope scope,
    ) => SettingsChoiceRow(
      key: ValueKey('message-bubble-scope-${scope.name}'),
      title: label,
      selected: theme.messageBubbleApplicationScope == scope,
      onTap: () => theme.messageBubbleApplicationScope = scope,
    );

    return SettingsSection(
      titleKey: AppStringKeys.messageBubbleSettingsApplyTo,
      rows: [
        choice(
          AppStringKeys.messageBubbleSettingsOwnMessages,
          MessageBubbleApplicationScope.ownMessages,
        ),
        choice(
          AppStringKeys.messageBubbleSettingsAllMessages,
          MessageBubbleApplicationScope.allMessages,
        ),
      ],
    );
  }
}
