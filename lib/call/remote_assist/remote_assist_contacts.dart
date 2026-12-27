//
//  remote_assist_contacts.dart
//
//  The trusted-contact list as the settings page sees it. The settings window
//  is a separate engine, so it asks the primary window, which owns the list and
//  refuses changes while someone is in control of this computer.
//

import '../../app/desktop/desktop_call_bridge.dart';
import 'remote_assist_trust.dart';

class RemoteAssistContact {
  const RemoteAssistContact({
    required this.userId,
    required this.name,
    required this.locked,
    required this.answersWhenAway,
  });

  final int userId;
  final String name;
  final bool locked;
  final bool answersWhenAway;

  Map<String, Object?> toJson() => {
    'userId': userId,
    'name': name,
    'locked': locked,
    'away': answersWhenAway,
  };

  static RemoteAssistContact? tryParse(Object? source) {
    if (source case {
      'userId': final int userId,
      'name': final String name,
      'locked': final bool locked,
      'away': final bool away,
    }) {
      return RemoteAssistContact(
        userId: userId,
        name: name,
        locked: locked,
        answersWhenAway: away,
      );
    }
    return null;
  }
}

abstract interface class RemoteAssistContacts {
  /// Null when the list cannot be reached.
  Future<List<RemoteAssistContact>?> list();
  Future<bool> remove(int userId);
  Future<bool> setAnswersWhenAway(int userId, bool value);
  Future<bool> setPassword(int userId, String password);
}

/// In the primary window, for one of its accounts.
class LocalRemoteAssistContacts implements RemoteAssistContacts {
  const LocalRemoteAssistContacts(this._trust, this._accountUserId);
  final RemoteAssistTrustStore _trust;
  final int _accountUserId;

  @override
  Future<List<RemoteAssistContact>?> list() async {
    await _trust.load();
    return [
      for (final entry in _trust.forAccount(_accountUserId))
        RemoteAssistContact(
          userId: entry.peerUserId,
          name: entry.peerName,
          locked: entry.isLocked,
          answersWhenAway: entry.answersWhenAway,
        ),
    ];
  }

  Future<bool> _change(Future<void> Function() change) async {
    try {
      await change();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> remove(int userId) =>
      _change(() => _trust.remove(_accountUserId, userId));

  @override
  Future<bool> setAnswersWhenAway(int userId, bool value) =>
      _change(() => _trust.setAnswersWhenAway(_accountUserId, userId, value));

  /// Only for someone already trusted: a new contact is added by allowing them.
  @override
  Future<bool> setPassword(int userId, String password) => _change(() async {
    await _trust.load();
    final entry = _trust.find(_accountUserId, userId);
    if (entry == null) throw StateError('Unknown contact');
    await _trust.setPassword(
      accountUserId: _accountUserId,
      peerUserId: userId,
      peerName: entry.peerName,
      password: password,
    );
  });

  /// Answers [BridgedRemoteAssistContacts].
  Future<Map<String, Object?>> answer(Map<Object?, Object?> request) async {
    final ok = switch (request) {
      {'action': 'list'} => true,
      {'action': 'remove', 'userId': final int userId} => await remove(userId),
      {'action': 'away', 'userId': final int userId, 'value': final bool on} =>
        await setAnswersWhenAway(userId, on),
      {
        'action': 'password',
        'userId': final int userId,
        'password': final String password,
      } =>
        await setPassword(userId, password),
      _ => false,
    };
    return {
      'ok': ok,
      'contacts': [
        for (final contact in await list() ?? const <RemoteAssistContact>[])
          contact.toJson(),
      ],
    };
  }
}

/// In the settings window.
class BridgedRemoteAssistContacts implements RemoteAssistContacts {
  const BridgedRemoteAssistContacts();

  static Future<bool> _change(Map<String, Object?> request) async =>
      (await DesktopCallBridge.requestContacts(request))?['ok'] == true;

  @override
  Future<List<RemoteAssistContact>?> list() async {
    final reply = await DesktopCallBridge.requestContacts({'action': 'list'});
    final contacts = reply?['contacts'];
    if (reply?['ok'] != true || contacts is! List) return null;
    return contacts.map(RemoteAssistContact.tryParse).nonNulls.toList();
  }

  @override
  Future<bool> remove(int userId) =>
      _change({'action': 'remove', 'userId': userId});

  @override
  Future<bool> setAnswersWhenAway(int userId, bool value) =>
      _change({'action': 'away', 'userId': userId, 'value': value});

  @override
  Future<bool> setPassword(int userId, String password) =>
      _change({'action': 'password', 'userId': userId, 'password': password});
}
