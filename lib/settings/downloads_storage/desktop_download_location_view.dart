import 'package:flutter/widgets.dart';

import '../../components/app_icons.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import 'desktop_download_folder.dart';

class DesktopDownloadLocationView extends StatefulWidget {
  const DesktopDownloadLocationView({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<DesktopDownloadLocationView> createState() =>
      _DesktopDownloadLocationViewState();
}

class _DesktopDownloadLocationViewState
    extends State<DesktopDownloadLocationView> {
  late Future<String?> _folder = DesktopDownloadFolder.selected();
  bool _busy = false;

  Future<void> _change({bool reset = false}) async {
    setState(() => _busy = true);
    try {
      if (reset) {
        await DesktopDownloadFolder.reset();
      } else if (await DesktopDownloadFolder.pick() == null) {
        return;
      }
      if (mounted) {
        setState(() {
          _folder = DesktopDownloadFolder.selected();
        });
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.storageDownloadLocationFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
    title: AppStringKeys.storageDownloadLocation.l10n(context),
    showBackButton: widget.showBackButton,
    onBack: () => Navigator.of(context).pop(),
    child: FutureBuilder<String?>(
      future: _folder,
      builder: (context, snapshot) => SettingsListView(
        children: [
          SettingsCard(
            children: [
              SettingsRow(
                title: AppStringKeys.storageDownloadSaveFolder.l10n(context),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.solidFolder,
                ),
                subtitle: snapshot.hasError
                    ? AppStringKeys.storageDownloadLocationFailed.l10n(context)
                    : snapshot.data ??
                          AppStringKeys.emojiFontCatalogSystemDefault.l10n(
                            context,
                          ),
                height: 76,
                enabled:
                    !_busy && snapshot.connectionState == ConnectionState.done,
                onTap: _change,
              ),
              if (snapshot.hasData || snapshot.hasError)
                SettingsRow(
                  title: AppStringKeys.translationSettingsAiPromptReset.l10n(
                    context,
                  ),
                  enabled: !_busy,
                  onTap: () => _change(reset: true),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
