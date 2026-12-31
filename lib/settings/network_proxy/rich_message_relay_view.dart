import 'package:flutter/material.dart';

import '../../chat/composer/rich_message_bot_relay.dart';
import '../../chat/links_search/link_handler.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/app_text_selection_toolbar.dart';
import '../../components/confirm_dialog.dart';
import '../../components/error_toast.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import 'rich_message_relay_config.dart';

class RichMessageRelayView extends StatefulWidget {
  const RichMessageRelayView({super.key});

  @override
  State<RichMessageRelayView> createState() => _RichMessageRelayViewState();
}

class _RichMessageRelayViewState extends State<RichMessageRelayView> {
  final _token = TextEditingController();
  final _focusNode = FocusNode();
  bool _loading = true;
  bool _saving = false;
  bool _obscure = true;
  String _botLabel = '';

  @override
  void initState() {
    super.initState();
    _token.addListener(_tokenChanged);
    _load();
  }

  void _tokenChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _token.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = await RichMessageRelayConfig.readToken();
    if (!mounted) return;
    _token.text = token ?? '';
    setState(() => _loading = false);
  }

  Future<void> _save() async {
    final token = _token.text.trim();
    if (_saving || token.isEmpty) return;
    setState(() => _saving = true);
    final relay = RichMessageBotRelay();
    try {
      final bot = await relay.validateToken(token);
      await RichMessageRelayConfig.saveToken(token);
      if (!mounted) return;
      setState(() {
        _botLabel = bot.username.isEmpty ? bot.displayName : '@${bot.username}';
      });
      showToast(
        context,
        AppStrings.t(AppStringKeys.richTextRelayBotSaved, {
          'value1': _botLabel,
        }),
      );
    } on RichMessageRelayException catch (error) {
      if (mounted) showToast(context, error.message);
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      relay.close();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.richTextRelayBotRemove,
      message: AppStringKeys.chatDeleteFinalWarning,
      confirmText: AppStringKeys.richTextRelayBotRemove,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await RichMessageRelayConfig.clear();
    if (!mounted) return;
    _token.clear();
    setState(() => _botLabel = '');
    showToast(context, AppStringKeys.richTextRelayBotRemoved.l10n(context));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStringKeys.richTextRelayBotTitle,
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : SettingsListView(
              children: [
                const SettingsNote(
                  text: AppStringKeys.richTextRelayBotDescription,
                ),
                const SizedBox(height: AppSpacing.md),
                SettingsPanel(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xl,
                    vertical: AppSpacing.lg,
                  ),
                  child: Row(
                    children: [
                      AppIcon(
                        HeroAppIcons.key,
                        size: 20,
                        color: c.textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _token,
                          focusNode: _focusNode,
                          style: SettingsMetrics.title(c.textPrimary),
                          cursorColor: AppTheme.brand,
                          obscureText: _obscure,
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            hintText: AppStrings.t(AppStringKeys.loginBotToken),
                            hintStyle: AppTextStyle.body(
                              context.colors.textTertiary,
                            ),
                            border: InputBorder.none,
                            isCollapsed: true,
                          ),
                          contextMenuBuilder: (context, editableTextState) =>
                              AppTextSelectionToolbar.fromButtonItems(
                                context: context,
                                anchors: editableTextState.contextMenuAnchors,
                                items: editableTextState.contextMenuButtonItems,
                              ),
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      LabeledTap(
                        label: AppStrings.t(
                          _obscure
                              ? AppStringKeys.loginShowPassword
                              : AppStringKeys.loginHidePassword,
                        ),
                        onTap: () => setState(() => _obscure = !_obscure),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: AppIcon(
                            _obscure ? HeroAppIcons.eye : HeroAppIcons.eyeSlash,
                            size: 20,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                const SettingsNote(
                  text: AppStringKeys.richTextRelayBotCreateDescription,
                ),
                const SizedBox(height: AppSpacing.xs),
                _botFatherLink(),
                if (_botLabel.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    AppStrings.t(AppStringKeys.richTextRelayBotConnected, {
                      'value1': _botLabel,
                    }),
                    style: AppTextStyle.footnote(c.textPrimary),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                _actionButton(
                  AppStringKeys.richTextRelayBotSave.l10n(context),
                  enabled: !_saving && _token.text.trim().isNotEmpty,
                  onTap: _save,
                ),
                if (_token.text.trim().isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _actionButton(
                    AppStringKeys.richTextRelayBotRemove.l10n(context),
                    destructive: true,
                    onTap: _remove,
                  ),
                ],
              ],
            ),
    );
  }

  Widget _botFatherLink() {
    final c = context.colors;
    return Semantics(
      link: true,
      button: true,
      child: AppInteractiveSurface(
        key: const ValueKey('rich-message-open-botfather'),
        onTap: () => openLink(context, 'https://t.me/BotFather'),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(HeroAppIcons.paperPlane, size: 17, color: c.linkBlue),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  AppStringKeys.richTextRelayBotOpenBotFather.l10n(context),
                  style: AppTextStyle.footnote(c.linkBlue),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              AppIcon(HeroAppIcons.arrowTopRight, size: 14, color: c.linkBlue),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionButton(
    String label, {
    required VoidCallback onTap,
    bool enabled = true,
    bool destructive = false,
  }) => SettingsButton(
    label: label,
    onTap: enabled ? onTap : null,
    kind: destructive
        ? SettingsButtonKind.destructive
        : SettingsButtonKind.primary,
  );
}
