//
//  api_credentials_view.dart
//
//  Custom Telegram client identity. API credentials are opt-in; the TDLib
//  user-agent fields can be overridden independently. Saved values take effect
//  on the next authorization bootstrap.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import 'api_credentials_config.dart';

class ApiCredentialsView extends StatefulWidget {
  const ApiCredentialsView({super.key, this.onSaved});

  final VoidCallback? onSaved;

  @override
  State<ApiCredentialsView> createState() => _ApiCredentialsViewState();
}

class _ApiCredentialsViewState extends State<ApiCredentialsView> {
  final _apiId = TextEditingController();
  final _apiHash = TextEditingController();
  final _deviceModel = TextEditingController();
  final _systemVersion = TextEditingController();
  final _applicationVersion = TextEditingController();
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
    _apiId.addListener(() => setState(() {}));
    _apiHash.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _apiId.dispose();
    _apiHash.dispose();
    _deviceModel.dispose();
    _systemVersion.dispose();
    _applicationVersion.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await ApiCredentialsConfig.load();
    if (!mounted) return;
    if (config.apiId > 0) _apiId.text = '${config.apiId}';
    _apiHash.text = config.apiHash;
    _deviceModel.text = config.deviceModel;
    _systemVersion.text = config.systemVersion;
    _applicationVersion.text = config.applicationVersion;
    setState(() {
      _enabled = config.enabled;
      _loading = false;
    });
  }

  bool get _valid {
    if (!_enabled) return true;
    final apiId = int.tryParse(_apiId.text.trim()) ?? 0;
    return apiId > 0 && _apiHash.text.trim().isNotEmpty;
  }

  Future<void> _save() async {
    if (!_valid || _saving) return;
    setState(() => _saving = true);
    await ApiCredentialsConfig.save(
      ApiCredentialsConfig(
        configured: true,
        enabled: _enabled,
        apiId: int.tryParse(_apiId.text.trim()) ?? 0,
        apiHash: _apiHash.text.trim(),
        deviceModel: _deviceModel.text.trim(),
        systemVersion: _systemVersion.text.trim(),
        applicationVersion: _applicationVersion.text.trim(),
      ),
    );
    widget.onSaved?.call();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStringKeys.apiCredentialsTitle,
      onBack: () => Navigator.of(context).pop(),
      trailing: SettingsHeaderAction(
        label: AppStringKeys.accentColorPickerSave,
        enabled: _valid,
        working: _saving,
        onTap: _save,
      ),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : SettingsListView(
              children: [
                _card([_switchRow()]),
                const SizedBox(height: AppSpacing.lg),
                _card([
                  _field(
                    _apiId,
                    'api_id',
                    '123456',
                    fieldKey: const ValueKey('telegramApiIdField'),
                    number: true,
                    enabled: _enabled,
                  ),
                  const SettingsDivider.text(),
                  _field(
                    _apiHash,
                    'api_hash',
                    '0123456789abcdef',
                    fieldKey: const ValueKey('telegramApiHashField'),
                    enabled: _enabled,
                  ),
                ]),
                const SettingsSectionHeader(
                  AppStringKeys.apiCredentialsUserAgent,
                ),
                _card([
                  _field(
                    _deviceModel,
                    'device_model',
                    apiCredentialsDeviceModelHint(Theme.of(context).platform),
                    fieldKey: const ValueKey('tdlibDeviceModelField'),
                  ),
                  const SettingsDivider.text(),
                  _field(
                    _systemVersion,
                    'system_version',
                    apiCredentialsSystemVersionHint(),
                    fieldKey: const ValueKey('tdlibSystemVersionField'),
                  ),
                  const SettingsDivider.text(),
                  _field(
                    _applicationVersion,
                    'app_version',
                    '1.0',
                    fieldKey: const ValueKey('tdlibApplicationVersionField'),
                  ),
                ]),
                SettingsNote(
                  text: AppStrings.t(AppStringKeys.apiCredentialsDescription),
                ),
              ],
            ),
    );
  }

  Widget _card(List<Widget> children) {
    return SettingsCard(children: children);
  }

  Widget _switchRow() {
    return SettingsSwitchRow(
      title: AppStringKeys.apiCredentialsCustomClientApi,
      value: _enabled,
      onChanged: (value) => setState(() => _enabled = value),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    Key? fieldKey,
    bool number = false,
    bool enabled = true,
  }) {
    final c = context.colors;
    return SettingsFieldRow(
      label: label,
      field: TextField(
        key: fieldKey,
        controller: controller,
        enabled: enabled,
        keyboardType: number ? TextInputType.number : null,
        inputFormatters: number
            ? [FilteringTextInputFormatter.digitsOnly]
            : null,
        autocorrect: false,
        enableSuggestions: false,
        textAlign: TextAlign.right,
        style: SettingsMetrics.title(c.textPrimary),
        cursorColor: AppTheme.brand,
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: hint,
          hintStyle: SettingsMetrics.title(c.textTertiary),
        ),
      ),
    );
  }
}
