//
//  message_filter_settings_test.dart
//
//  The message-filter policy controller: defaults (showFiltered OFF, both
//  exemptions ON), persistence round-trip, and the ONE exemption policy —
//  private/bot/secret and managed chats skip TEXT filtering, while sender
//  blocks stay active everywhere.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/settings/privacy_security/message_filter_settings.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  late SharedPreferences prefs;
  late MessageFilterSettings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = MessageFilterSettings();
    settings.initialize(prefs);
  });

  test('defaults: showFiltered OFF, both exemptions ON', () {
    expect(settings.showFilteredMessages, isFalse);
    expect(settings.exemptPrivateChats, isTrue);
    expect(settings.exemptManagedChats, isTrue);
    expect(prefs.getKeys(), isEmpty);
  });

  test('setters persist and a restart reads them back', () {
    var notified = 0;
    settings.addListener(() => notified++);

    settings.setShowFilteredMessages(true);
    settings.setExemptPrivateChats(false);
    settings.setExemptManagedChats(false);
    expect(notified, 3);
    expect(prefs.getBool('messageFilter.showFiltered'), isTrue);
    expect(prefs.getBool('messageFilter.exemptPrivate'), isFalse);
    expect(prefs.getBool('messageFilter.exemptManaged'), isFalse);

    // Setting the same value again neither notifies nor rewrites.
    settings.setShowFilteredMessages(true);
    expect(notified, 3);

    final restarted = MessageFilterSettings();
    restarted.initialize(prefs);
    expect(restarted.showFilteredMessages, isTrue);
    expect(restarted.exemptPrivateChats, isFalse);
    expect(restarted.exemptManagedChats, isFalse);
  });

  test('saved values override the defaults on initialize', () async {
    SharedPreferences.setMockInitialValues({
      'messageFilter.showFiltered': true,
      'messageFilter.exemptPrivate': false,
      'messageFilter.exemptManaged': false,
    });
    final saved = await SharedPreferences.getInstance();
    final loaded = MessageFilterSettings();
    loaded.initialize(saved);
    expect(loaded.showFilteredMessages, isTrue);
    expect(loaded.exemptPrivateChats, isFalse);
    expect(loaded.exemptManagedChats, isFalse);
  });

  group('textFilterApplies policy', () {
    test('private, bot and secret chats are exempt by default', () {
      for (final kind in [
        ChatKind.privateChat,
        ChatKind.bot,
        ChatKind.secret,
      ]) {
        expect(
          settings.textFilterApplies(kind: kind),
          isFalse,
          reason: '$kind is a private conversation',
        );
      }
    });

    test('ordinary groups and channels are filtered by default', () {
      expect(settings.textFilterApplies(kind: ChatKind.group), isTrue);
      expect(settings.textFilterApplies(kind: ChatKind.channel), isTrue);
      expect(settings.textFilterApplies(kind: ChatKind.unknown), isTrue);
      expect(settings.textFilterApplies(), isTrue);
    });

    test('managed chats are exempt by default', () {
      expect(
        settings.textFilterApplies(kind: ChatKind.group, isManaged: true),
        isFalse,
      );
      expect(
        settings.textFilterApplies(kind: ChatKind.channel, isManaged: true),
        isFalse,
      );
    });

    test('turning the private exemption off filters private chats', () {
      settings.setExemptPrivateChats(false);
      expect(settings.textFilterApplies(kind: ChatKind.privateChat), isTrue);
      expect(settings.textFilterApplies(kind: ChatKind.bot), isTrue);
      expect(settings.textFilterApplies(kind: ChatKind.secret), isTrue);
      // The managed exemption is independent.
      expect(
        settings.textFilterApplies(kind: ChatKind.group, isManaged: true),
        isFalse,
      );
    });

    test('turning the managed exemption off filters managed chats', () {
      settings.setExemptManagedChats(false);
      expect(
        settings.textFilterApplies(kind: ChatKind.group, isManaged: true),
        isTrue,
      );
      // The private exemption is independent.
      expect(settings.textFilterApplies(kind: ChatKind.privateChat), isFalse);
    });

    test('with both exemptions off every chat is text-filtered', () {
      settings.setExemptPrivateChats(false);
      settings.setExemptManagedChats(false);
      for (final kind in ChatKind.values) {
        expect(settings.textFilterApplies(kind: kind), isTrue);
        expect(settings.textFilterApplies(kind: kind, isManaged: true), isTrue);
      }
    });
  });

  test('sender blocks are NOT gated by the exemptions', () {
    KeywordBlocker.shared.initialize(prefs);
    KeywordBlocker.shared.addBlockedSender(42);

    // A private chat is exempt from TEXT filtering...
    expect(settings.textFilterApplies(kind: ChatKind.privateChat), isFalse);
    // ...but the deliberate per-person block still applies there.
    expect(KeywordBlocker.shared.isSenderBlocked(42), isTrue);
    expect(KeywordBlocker.shared.isSenderBlocked(43), isFalse);

    settings.setExemptPrivateChats(false);
    settings.setExemptManagedChats(false);
    expect(KeywordBlocker.shared.isSenderBlocked(42), isTrue);
  });
}
