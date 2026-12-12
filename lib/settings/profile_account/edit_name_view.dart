//
//  edit_name_view.dart
//
//  First and last name in one editor with a single 保存 action. The profile
//  edit page used to push a separate field editor per name part, so changing
//  both meant two round trips; one screen now carries the whole name.
//  Returns the pair via Navigator.pop, or null when cancelled.
//

import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

typedef EditNameResult = ({String first, String last});

class EditNameView extends StatefulWidget {
  const EditNameView({
    super.key,
    required this.firstName,
    required this.lastName,
    this.showLastName = true,
  });

  final String firstName;
  final String lastName;

  /// Bot-API accounts carry only a first name; the last-name field is hidden.
  final bool showLastName;

  @override
  State<EditNameView> createState() => _EditNameViewState();
}

class _EditNameViewState extends State<EditNameView> {
  late final TextEditingController _first = TextEditingController(
    text: widget.firstName,
  );
  late final TextEditingController _last = TextEditingController(
    text: widget.lastName,
  );
  final _firstFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _firstFocus.requestFocus(),
    );
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _firstFocus.dispose();
    super.dispose();
  }

  void _save() {
    final first = _first.text.trim();
    if (first.isEmpty) return;
    Navigator.of(context).pop((first: first, last: _last.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.editProfileChangeName),
      onBack: () => Navigator.of(context).pop(),
      trailing: AppInteractiveSurface(
        semanticLabel: AppStrings.t(AppStringKeys.accentColorPickerSave),
        onTap: _save,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Text(
            AppStrings.t(AppStringKeys.accentColorPickerSave),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppTheme.brand,
            ),
          ),
        ),
      ),
      child: SettingsListView(
        children: [
          _field(
            context,
            controller: _first,
            focusNode: _firstFocus,
            hint: AppStrings.t(AppStringKeys.loginFirstName),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: AppSpacing.section),
          if (widget.showLastName)
            _field(
              context,
              controller: _last,
              hint: AppStrings.t(AppStringKeys.loginLastNameOptional),
              onSubmitted: (_) => _save(),
            ),
          _footnote(
            context,
            AppStrings.t(AppStringKeys.editProfileNameFootnote),
          ),
        ],
      ),
    );
  }

  Widget _field(
    BuildContext context, {
    required TextEditingController controller,
    required String hint,
    FocusNode? focusNode,
    ValueChanged<String>? onSubmitted,
  }) {
    final c = context.colors;
    return SettingsPanel(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xxl,
        vertical: AppSpacing.xl,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              onSubmitted: onSubmitted,
              style: TextStyle(fontSize: 17, color: c.textPrimary),
              cursorColor: AppTheme.brand,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: TextStyle(color: c.textTertiary),
                counterText: '',
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : GestureDetector(
                    onTap: () => controller.clear(),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: AppIcon(
                        HeroAppIcons.xmark,
                        size: 17,
                        color: c.textTertiary,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _footnote(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.xxl,
      AppSpacing.md,
      AppSpacing.xxl,
      0,
    ),
    child: Text(text, style: AppTextStyle.caption(context.colors.textTertiary)),
  );
}
