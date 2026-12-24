//
//  error_toast.dart
//
//  Says what went wrong in words. Screens used to show `error.toString()`,
//  which reads "TDLib error 400: PASSWORD_HASH_INVALID" or a Dart type name.
//

import 'package:flutter/widgets.dart';

import '../l10n/error_text.dart';
import 'toast.dart';

export '../l10n/error_text.dart' show friendlyErrorText;

/// Shows [error] as a readable toast and leaves the original in the log.
void showErrorToast(BuildContext context, Object error) {
  debugPrint('Shown to the user as an error: $error');
  showToast(
    context,
    friendlyErrorText(error),
    visibleFor: const Duration(milliseconds: 2800),
  );
}
