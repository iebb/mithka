import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../../components/app_dialog.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../platform/image_text_recognition.dart';
import '../../settings/ai_translation/translation_api.dart';
import '../../theme/app_theme.dart';

Future<void> showImageTextDialog(BuildContext context, String path) =>
    _showResult(
      context,
      title: AppStringKeys.imageExtractText,
      failure: AppStringKeys.imageScanFailed,
      offerTranslation: true,
      load: () async {
        final lines = await ImageTextRecognition.readFile(path);
        return lines.map((line) => line.text).join('\n');
      },
    );

Future<void> _showResult(
  BuildContext context, {
  required String title,
  required String failure,
  required Future<String> Function() load,
  bool offerTranslation = false,
}) {
  late final result = load();
  late final available = NativeTranslationApi.availableProviders();
  String? selection;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: AppStringKeys.confirmCancel.l10n(context),
    pageBuilder: (dialog, _, _) => FutureBuilder<String>(
      future: result,
      builder: (_, snapshot) {
        final text = snapshot.data ?? '';
        String selectedText() =>
            selection?.isNotEmpty == true ? selection! : text;
        return AppDialogSurface(
          title: title.l10n(dialog),
          maxWidth: 540,
          content: snapshot.connectionState != ConnectionState.done
              ? const Center(child: AppActivityIndicator())
              : text.isEmpty
              ? Text(
                  (snapshot.hasError ? failure : AppStringKeys.imageNoText)
                      .l10n(dialog),
                )
              : SelectableRegion(
                  selectionControls: emptyTextSelectionControls,
                  onSelectionChanged: (content) =>
                      selection = content?.plainText,
                  child: DefaultSelectionStyle(
                    selectionColor: AppTheme.brand.withValues(alpha: .26),
                    child: Text(text),
                  ),
                ),
          actions: [
            AppDialogAction(
              label: AppStringKeys.desktopWindowClose.l10n(dialog),
              onTap: () => Navigator.of(dialog).pop(),
            ),
            if (text.isNotEmpty) ...[
              if (offerTranslation)
                FutureBuilder(
                  future: available,
                  builder: (_, providers) => providers.data?.isNotEmpty == true
                      ? AppDialogAction(
                          label: AppStringKeys.messageActionTranslate.l10n(
                            dialog,
                          ),
                          onTap: () {
                            final language = Localizations.localeOf(
                              dialog,
                            ).languageCode;
                            final input = selectedText();
                            _showResult(
                              dialog,
                              title: AppStringKeys.messageActionTranslate,
                              failure: AppStringKeys.chatTranslateFailed,
                              load: () => NativeTranslationApi.translate(
                                text: input,
                                sourceLanguageCode: 'auto',
                                targetLanguageCode: language,
                              ),
                            );
                          },
                        )
                      : const SizedBox.shrink(),
                ),
              AppDialogAction(
                label: AppStringKeys.messageActionCopy.l10n(dialog),
                primary: true,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: selectedText()));
                  if (dialog.mounted) Navigator.of(dialog).pop();
                },
              ),
            ],
          ],
        );
      },
    ),
  );
}
