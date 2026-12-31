//
//  account_notices.dart
//
//  What Telegram has to say about an account itself: a login somewhere else
//  that nobody confirmed yet, a message that must be shown, new terms of
//  service, or an account that was frozen. Kept for every signed-in account.
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

/// A login (or a connected business bot) waiting for a yes or a no.
class UnconfirmedLogin {
  const UnconfirmedLogin({
    required this.date,
    required this.device,
    required this.location,
    this.sessionId,
    this.botUserId,
  });

  final int? sessionId;
  final int? botUserId;
  final int date;
  final String device;
  final String location;

  static UnconfirmedLogin? parse(Map<String, dynamic>? session) {
    final type = session?.obj('type');
    if (session == null || type == null) return null;
    final sessionId = type.int64('session_id');
    final botUserId = type.int64('bot_user_id');
    if (sessionId == null && botUserId == null) return null;
    return UnconfirmedLogin(
      sessionId: sessionId,
      botUserId: botUserId,
      date: session.integer('date') ?? 0,
      device: session.str('device_model')?.trim() ?? '',
      location: session.str('location')?.trim() ?? '',
    );
  }
}

/// What Telegram asks the user to look after so the account is not lost.
/// Its other suggestions sell something or want a profile filled in.
enum SecurityReminder {
  loginEmail('suggestedActionSetLoginEmailAddress'),
  setPassword('suggestedActionSetPassword'),
  phoneNumber('suggestedActionCheckPhoneNumber'),
  password('suggestedActionCheckPassword');

  const SecurityReminder(this.type);

  final String type;
}

class FrozenAccount {
  const FrozenAccount({required this.deletionDate, required this.appealLink});

  final int deletionDate;
  final String appealLink;
}

/// Something the user has to see once, in the order it arrived.
sealed class AccountPopup {
  const AccountPopup(this.slot);

  final int slot;
}

class ServiceNotice extends AccountPopup {
  const ServiceNotice(super.slot, this.text, {required this.offersLogOut});

  final String text;

  /// Telegram dropped this login's key: the only way on is to sign out.
  final bool offersLogOut;
}

class TermsNotice extends AccountPopup {
  const TermsNotice(super.slot, this.id, this.text, {required this.minimumAge});

  final String id;
  final String text;
  final int minimumAge;
}

/// A website or an app where this account's phone number was typed.
class WebLoginNotice extends AccountPopup {
  const WebLoginNotice(super.slot, this.url, {required this.receivedAt});

  final String url;
  final DateTime receivedAt;

  /// Telegram keeps the request for a minute.
  bool get isExpired =>
      DateTime.now().difference(receivedAt) > const Duration(seconds: 60);
}

/// How the upload of a story ended.
class StoryUploadNotice extends AccountPopup {
  const StoryUploadNotice(super.slot, {this.error});

  /// Null when it is out.
  final TdError? error;
}

typedef AccountQuery =
    Future<Map<String, dynamic>> Function(
      Map<String, dynamic> request,
      int slot,
    );

class AccountNotices extends ChangeNotifier {
  AccountNotices({
    AccountQuery? query,
    int? Function(int clientId)? slotForClient,
  }) : _query = query ?? TdClient.shared.queryForSlot,
       _slotForClient = slotForClient ?? TdClient.shared.slotForClient;

  static final AccountNotices shared = AccountNotices();

  static const _types = [
    'updateUnconfirmedSession',
    'updateServiceNotification',
    'updateTermsOfService',
    'updateFreezeState',
    'updateSuggestedActions',
    'updateNewOauthRequest',
    'updateStoryPostSucceeded',
    'updateStoryPostFailed',
    'updateAuthorizationState',
  ];

  final AccountQuery _query;
  final int? Function(int clientId) _slotForClient;
  final Map<int, UnconfirmedLogin> _logins = {};
  final Map<int, FrozenAccount> _frozen = {};
  final Map<int, Map<SecurityReminder, Map<String, dynamic>>> _reminders = {};
  final List<AccountPopup> _popups = [];
  StreamSubscription<Map<String, dynamic>>? _updates;

  UnconfirmedLogin? loginFor(int slot) => _logins[slot];
  FrozenAccount? frozenFor(int slot) => _frozen[slot];

  /// The most important reminder waiting for the account, if any.
  SecurityReminder? reminderFor(int slot) => SecurityReminder.values
      .where((reminder) => _reminders[slot]?.containsKey(reminder) ?? false)
      .firstOrNull;

  /// Telegram insists on some: without a login email the account may be locked.
  bool canHide(int slot, SecurityReminder reminder) =>
      _reminders[slot]?[reminder]?.boolean('can_be_hidden') ?? true;

  /// Listens from before the first login state, which is when Telegram repeats
  /// whatever is still waiting.
  void start() => _updates ??= TdClient.shared
      .updatesOfAny(_types, allAccounts: true)
      .listen(handle);

  @visibleForTesting
  void handle(Map<String, dynamic> update) {
    final slot = _slotForClient(update.integer('@client_id') ?? 0);
    if (slot == null) return;
    switch (update.type) {
      case 'updateUnconfirmedSession':
        final login = UnconfirmedLogin.parse(update.obj('session'));
        if (login == null) {
          if (_logins.remove(slot) == null) return;
        } else {
          _logins[slot] = login;
        }
      case 'updateFreezeState':
        if (update.boolean('is_frozen') ?? false) {
          _frozen[slot] = FrozenAccount(
            deletionDate: update.integer('deletion_date') ?? 0,
            appealLink: update.str('appeal_link') ?? '',
          );
        } else if (_frozen.remove(slot) == null) {
          return;
        }
      case 'updateSuggestedActions':
        final waiting = _reminders.putIfAbsent(slot, () => {});
        final before = waiting.length;
        var changed = false;
        for (final reminder in SecurityReminder.values) {
          for (final action
              in update.objects('removed_actions') ??
                  const <Map<String, dynamic>>[]) {
            if (action.type == reminder.type) waiting.remove(reminder);
          }
          for (final action
              in update.objects('added_actions') ??
                  const <Map<String, dynamic>>[]) {
            if (action.type != reminder.type) continue;
            waiting[reminder] = action;
            changed = true;
          }
        }
        if (!changed && waiting.length == before) return;
      case 'updateServiceNotification':
        final content = update.obj('content');
        final text = content == null ? '' : TDParse.messageText(content).trim();
        if (text.isEmpty) return;
        final dropsKey = (update.str('type') ?? '').startsWith(
          'AUTH_KEY_DROP_',
        );
        _popups.add(ServiceNotice(slot, text, offersLogOut: dropsKey));
      case 'updateTermsOfService':
        final terms = update.obj('terms_of_service');
        final id = update.str('terms_of_service_id') ?? '';
        final text = terms?.obj('text')?.str('text')?.trim() ?? '';
        if (id.isEmpty || text.isEmpty) return;
        if (_popups.any((p) => p is TermsNotice && p.id == id)) return;
        _popups.add(
          TermsNotice(
            slot,
            id,
            text,
            minimumAge: terms?.integer('min_user_age') ?? 0,
          ),
        );
      case 'updateNewOauthRequest':
        final url = update.str('url') ?? '';
        if (url.isEmpty) return;
        _popups.add(WebLoginNotice(slot, url, receivedAt: DateTime.now()));
      case 'updateStoryPostSucceeded':
        _popups.add(StoryUploadNotice(slot));
      case 'updateStoryPostFailed':
        _popups.add(
          StoryUploadNotice(slot, error: TdError(update.obj('error') ?? {})),
        );
      case 'updateAuthorizationState':
        // Nothing said about a login outlives it.
        switch (update.obj('authorization_state')?.type) {
          case 'authorizationStateLoggingOut' || 'authorizationStateClosed':
            _logins.remove(slot);
            _frozen.remove(slot);
            _reminders.remove(slot);
            _popups.removeWhere((popup) => popup.slot == slot);
          default:
            return;
        }
    }
    notifyListeners();
  }

  /// Hands out the next popup; the caller shows it and then asks again.
  AccountPopup? takePopup() => _popups.isEmpty ? null : _popups.removeAt(0);

  /// Answers [login]. Telegram then reports the next one waiting, if any.
  Future<void> answer(
    int slot,
    UnconfirmedLogin login, {
    required bool isMine,
  }) async {
    await _query({
      if (login.sessionId case final sessionId?) ...{
        '@type': isMine ? 'confirmSession' : 'terminateSession',
        'session_id': sessionId,
      } else ...{
        '@type': isMine
            ? 'confirmBusinessConnectedBot'
            : 'deleteBusinessConnectedBot',
        'bot_user_id': login.botUserId,
      },
    }, slot);
    if (!identical(_logins[slot], login)) return;
    _logins.remove(slot);
    notifyListeners();
  }

  /// The user did what [reminder] asked for, or does not want to.
  void finish(int slot, SecurityReminder reminder) {
    final action = _reminders[slot]?.remove(reminder);
    if (action == null) return;
    notifyListeners();
    unawaited(
      _query({
        '@type': 'hideSuggestedAction',
        'action': action,
      }, slot).then<void>((_) {}, onError: (_) {}),
    );
  }

  Future<void> acceptTerms(TermsNotice terms) => _query({
    '@type': 'acceptTermsOfService',
    'terms_of_service_id': terms.id,
  }, terms.slot);

  @override
  void dispose() {
    unawaited(_updates?.cancel());
    super.dispose();
  }
}
