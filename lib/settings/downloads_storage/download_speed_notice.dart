import 'package:flutter/widgets.dart';

import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';

/// TDLib reports an account-wide limit, without a file ID or a retry time.
/// Only the visible download surface for the originating account should say so.
void showDownloadSpeedNotice(BuildContext context, TdObject update) {
  if (update.type != 'updateSpeedLimitNotification' ||
      update.boolean('is_upload') != false ||
      !context.mounted ||
      ModalRoute.of(context)?.isCurrent != true ||
      !TickerMode.valuesOf(context).enabled) {
    return;
  }
  showToast(
    context,
    AppStringKeys.downloadSpeedLimited,
    visibleFor: const Duration(seconds: 4),
  );
}
