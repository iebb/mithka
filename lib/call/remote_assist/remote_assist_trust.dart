//
//  remote_assist_trust.dart
//
//  Contacts whose remote-control requests a password may approve. Each entry
//  belongs to one of this device's accounts and one contact, and lives in the
//  system's secure storage with a slow hash of the password, never the password.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote_assist_protocol.dart';

@immutable
class RemoteAssistTrust {
  const RemoteAssistTrust({
    required this.accountUserId,
    required this.peerUserId,
    required this.peerName,
    required this.salt,
    required this.iterations,
    required this.verifier,
    this.failures = 0,
    this.answersWhenAway = false,
  });

  /// Wrong passwords before the entry stops working.
  static const maximumFailures = 5;

  final int accountUserId;
  final int peerUserId;
  final String peerName;
  final Uint8List salt;
  final int iterations;
  final Uint8List verifier;

  /// Consecutive wrong passwords, kept across restarts.
  final int failures;

  /// Whether calls from this contact are answered for an absent user.
  final bool answersWhenAway;

  /// Locked entries fall back to asking, until the user sets a new password.
  bool get isLocked => failures >= maximumFailures;
  int get attemptsLeft =>
      (maximumFailures - failures).clamp(0, maximumFailures);

  RemoteAssistTrust copyWith({
    String? peerName,
    int? failures,
    bool? answersWhenAway,
  }) => RemoteAssistTrust(
    accountUserId: accountUserId,
    peerUserId: peerUserId,
    peerName: peerName ?? this.peerName,
    salt: salt,
    iterations: iterations,
    verifier: verifier,
    failures: failures ?? this.failures,
    answersWhenAway: answersWhenAway ?? this.answersWhenAway,
  );

  Map<String, Object?> toJson() => {
    'account': accountUserId,
    'peer': peerUserId,
    'name': peerName,
    'salt': base64.encode(salt),
    'iterations': iterations,
    'verifier': base64.encode(verifier),
    'failures': failures,
    'away': answersWhenAway,
  };

  static RemoteAssistTrust? tryParse(Object? source) {
    if (source case {
      'account': final int account,
      'peer': final int peer,
      'name': final String name,
      'salt': final String salt,
      'iterations': final int iterations,
      'verifier': final String verifier,
      'failures': final int failures,
      'away': final bool away,
    }) {
      try {
        return RemoteAssistTrust(
          accountUserId: account,
          peerUserId: peer,
          peerName: name,
          salt: base64.decode(salt),
          iterations: iterations,
          verifier: base64.decode(verifier),
          failures: failures,
          answersWhenAway: away,
        );
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}

abstract interface class RemoteAssistVault {
  Future<String?> read();
  Future<void> write(String value);
}

class SecureRemoteAssistVault implements RemoteAssistVault {
  const SecureRemoteAssistVault();
  static const _key = 'mithka.remote_assist.trust.v1';
  // This computer's own list: it never syncs, because it says who may control
  // this machine and no other.
  static const _storage = FlutterSecureStorage();

  /// Most people never trust anyone. Without this marker the storage is not
  /// opened at all, so an ordinary incoming call never makes the system ask
  /// for the keychain. Losing it only means everyone has to ask again.
  static const _markerKey = 'mithka.remote_assist.has_contacts';

  @override
  Future<String?> read() async {
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getBool(_markerKey) != true) return null;
    return _storage.read(key: _key);
  }

  @override
  Future<void> write(String value) async {
    await _storage.write(key: _key, value: value);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_markerKey, true);
  }
}

class RemoteAssistTrustLocked implements Exception {
  const RemoteAssistTrustLocked();
}

class RemoteAssistTrustStore extends ChangeNotifier {
  RemoteAssistTrustStore({
    this.vault = const SecureRemoteAssistVault(),
    this.iterations = RemoteAssistSecret.defaultIterations,
  });

  final RemoteAssistVault vault;
  final int iterations;
  List<RemoteAssistTrust> _entries = const [];
  Future<void>? _loading;
  bool _loaded = false;
  Future<void> _writes = Future.value();

  /// Set while someone controls this computer. They could otherwise open the
  /// settings and let themselves back in for good.
  bool isFrozen = false;

  List<RemoteAssistTrust> forAccount(int accountUserId) => [
    for (final entry in _entries)
      if (entry.accountUserId == accountUserId) entry,
  ];

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final String? stored;
    try {
      stored = await vault.read();
    } catch (error) {
      // Without the vault nobody is trusted, and every request asks.
      debugPrint('Remote assistance contacts unavailable: $error');
      _loading = null;
      return;
    }
    _loaded = true;
    if (stored == null) return;
    try {
      final list = jsonDecode(stored);
      if (list is! List) return;
      _entries = list.map(RemoteAssistTrust.tryParse).nonNulls.toList();
      notifyListeners();
    } on FormatException {
      debugPrint('Remote assistance contacts are unreadable; ignoring them');
    }
  }

  RemoteAssistTrust? find(int accountUserId, int peerUserId) {
    for (final entry in _entries) {
      if (entry.accountUserId == accountUserId &&
          entry.peerUserId == peerUserId) {
        return entry;
      }
    }
    return null;
  }

  /// Trusts a contact, or replaces the password of one already trusted.
  Future<void> setPassword({
    required int accountUserId,
    required int peerUserId,
    required String peerName,
    required String password,
  }) async {
    if (isFrozen) throw const RemoteAssistTrustLocked();
    if (password.length < RemoteAssistSecret.minimumLength) {
      throw ArgumentError('The password is too short');
    }
    await load();
    final salt = randomBytes(16);
    final verifier = await deriveRemoteAssistKey(password, salt, iterations);
    if (isFrozen) throw const RemoteAssistTrustLocked();
    // Saving over a list that could not be read would lose it.
    if (!_loaded) throw StateError('Secure storage is unavailable');
    await _put(
      RemoteAssistTrust(
        accountUserId: accountUserId,
        peerUserId: peerUserId,
        peerName: peerName,
        salt: salt,
        iterations: iterations,
        verifier: verifier,
        answersWhenAway:
            find(accountUserId, peerUserId)?.answersWhenAway ?? false,
      ),
    );
  }

  Future<void> setAnswersWhenAway(
    int accountUserId,
    int peerUserId,
    bool value,
  ) async {
    if (isFrozen) throw const RemoteAssistTrustLocked();
    await load();
    final entry = find(accountUserId, peerUserId);
    if (entry != null) await _put(entry.copyWith(answersWhenAway: value));
  }

  /// Removing trust is always allowed: it can only take access away.
  Future<void> remove(int accountUserId, int peerUserId) async {
    await load();
    await _save([
      for (final entry in _entries)
        if (entry.accountUserId != accountUserId ||
            entry.peerUserId != peerUserId)
          entry,
    ]);
  }

  /// Checks one attempt. The failure is stored before the answer is known, so
  /// ending the call or the app midway never buys another guess.
  Future<bool> verify(
    RemoteAssistTrust trust,
    bool Function(Uint8List verifier) check,
  ) async {
    final current = find(trust.accountUserId, trust.peerUserId);
    if (current == null || current.isLocked) return false;
    await _put(current.copyWith(failures: current.failures + 1));
    if (!check(current.verifier)) return false;
    await _put(current.copyWith(failures: 0));
    return true;
  }

  Future<void> _put(RemoteAssistTrust entry) => _save([
    for (final other in _entries)
      if (other.accountUserId != entry.accountUserId ||
          other.peerUserId != entry.peerUserId)
        other,
    entry,
  ]);

  Future<void> _save(List<RemoteAssistTrust> entries) {
    _entries = entries;
    notifyListeners();
    final encoded = jsonEncode([for (final entry in entries) entry.toJson()]);
    // One at a time, so an older list never lands on top of a newer one.
    return _writes = _writes
        .catchError((Object _) {})
        .then((_) => vault.write(encoded));
  }
}

Future<Uint8List> deriveRemoteAssistKey(
  String password,
  Uint8List salt,
  int iterations,
) => compute(
  (input) => RemoteAssistSecret.derive(input.$1, input.$2, input.$3),
  (password, salt, iterations),
);
