//
//  error_text.dart
//
//  Says what went wrong in words. `error.toString()` reads "TDLib error 400:
//  PASSWORD_HASH_INVALID" or names a Dart type, which helps nobody.
//

import 'dart:async';
import 'dart:io';

import '../tdlib/td_client.dart';
import 'app_localizations.dart';

/// [error] as something to show on its own.
String friendlyErrorText(Object error) =>
    errorDetail(error) ?? AppStrings.t(AppStringKeys.errorGeneric);

/// The part of [error] that helps the reader, or null when all it holds is a
/// code or an internal detail.
String? errorDetail(Object error) => switch (error) {
  TdError(:final code, :final message) => _telegramDetail(code, message),
  TimeoutException() ||
  SocketException() ||
  HttpException() => AppStrings.t(AppStringKeys.errorConnection),
  // The app's own exceptions may already carry a sentence for the user.
  Exception() => _sentence('$error'),
  _ => null,
};

/// Fills [placeholder] of [template] with [error]. Without a useful detail the
/// message stops before it: "Couldn't save", not "Couldn't save: error 400".
String fillInError(String template, String placeholder, Object error) {
  final detail = errorDetail(error);
  if (detail != null) return template.replaceAll(placeholder, detail);
  final text = template
      .replaceAll(
        RegExp('\\s*[:：,，–—-]?\\s*[(（]?${RegExp.escape(placeholder)}[)）]?'),
        '',
      )
      .trim();
  return text.isEmpty ? AppStrings.t(AppStringKeys.errorGeneric) : text;
}

String? _telegramDetail(int code, String message) {
  if (code == 429 || message.startsWith('FLOOD_WAIT')) {
    return AppStrings.t(AppStringKeys.errorRateLimited);
  }
  final known = switch (message) {
    'PASSWORD_HASH_INVALID' => AppStringKeys.authInvalidPassword,
    'PHONE_NUMBER_INVALID' => AppStringKeys.authInvalidPhoneNumber,
    'PHONE_CODE_INVALID' ||
    'EMAIL_VERIFY_EXPIRED' ||
    'CODE_INVALID' => AppStringKeys.authInvalidVerificationCode,
    'PHONE_CODE_EXPIRED' => AppStringKeys.authCodeExpiredRetry,
    _ => null,
  };
  // Telegram also answers in plain sentences ("Not enough rights to pin a
  // message"). Those help; constants and empty answers do not.
  return known != null ? AppStrings.t(known) : _sentence(message);
}

String? _sentence(String text) =>
    text.contains(' ') &&
        text.length < 140 &&
        RegExp(r'^[A-Z][^_]*$').hasMatch(text) &&
        !text.contains('Exception')
    ? text
    : null;
