//
//  cloud_sync_test.dart
//
//  Settings cloud sync over a fake TDLib transport (no live network): the
//  chunked commit-marker-last payload, restore validation, the structural
//  secret exclusion, scoped delete, debounced auto-sync (default off), and
//  slot-pinned routing. The fake answers searchPublicChat and the four
//  reserved sendWebAppCustomRequest methods from an in-memory KV per client.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/quick_reaction_choice.dart';
import 'package:mithka/chats/chat_folder_tag_controller.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/ai_settings_controller.dart';
import 'package:mithka/settings/cloud_sync/cloud_storage_client.dart';
import 'package:mithka/settings/cloud_sync/cloud_sync_settings_view.dart';
import 'package:mithka/settings/cloud_sync/settings_cloud_sync.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;

  setUpAll(() async {
    supportDir = await Directory.systemTemp.createTemp('mithka-cloud-sync');
  });

  tearDownAll(() {
    if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
  });

  // The AI-key secure-storage seams are static, so they never leak between
  // tests even when one sets them to inject a platform error.
  tearDown(() {
    SettingsCloudSync.aiApiKeyReadOverrideForTest = null;
    SettingsCloudSync.aiApiKeyWriteOverrideForTest = null;
  });

  /// A private TDLib client with one signed-in account and a fake
  /// CloudStorage transport. Every test owns its instance, so slots and
  /// stored keys never leak between tests.
  Future<
    ({
      TdClient client,
      _CloudStorageFake fake,
      SharedPreferences prefs,
      int slot,
      int clientId,
    })
  >
  openAccount({Map<String, Object> initialPrefs = const {}}) async {
    SharedPreferences.setMockInitialValues(initialPrefs);
    final prefs = await SharedPreferences.getInstance();
    final client = TdClient.forTesting();
    final fake = _CloudStorageFake();
    client.prepareForTesting(
      prefs: prefs,
      supportDir: supportDir.path,
      bindings: _FakeBindings(),
      queryOverride: fake.respond,
    );
    final slot = client.addSlot();
    final clientId = client.clientId(slot)!;
    client.debugSetActiveAccountForTesting(slot, clientId);
    return (
      client: client,
      fake: fake,
      prefs: prefs,
      slot: slot,
      clientId: clientId,
    );
  }

  SettingsCloudSync openController(
    TdClient client,
    SharedPreferences prefs,
    ThemeController theme, {
    Duration debounce = const Duration(milliseconds: 60),
  }) {
    final controller = SettingsCloudSync(
      client: client,
      autoSyncDebounce: debounce,
    );
    controller.initialize(prefs);
    controller.attachTheme(theme);
    addTearDown(controller.dispose);
    return controller;
  }

  ThemeController openTheme(SharedPreferences prefs) {
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    return theme;
  }

  /// Writes a committed backup straight into the fake store: chunks first
  /// (in reverse insertion order, so restore must concatenate by index),
  /// then the metadata with the count key last.
  void seedBackup(
    _CloudStorageFake fake,
    int clientId,
    Map<String, Object?> settings, {
    int? updatedAt,
    String encoding = kSettingsSyncEncoding,
    bool omitCount = false,
    int? dropChunk,
  }) {
    final encoded = encodeSettingsPayload(settings);
    final chunks = chunkSettingsPayload(encoded);
    final store = fake.storeFor(clientId);
    for (var index = chunks.length - 1; index >= 0; index--) {
      if (index == dropChunk) continue;
      store[settingsSyncChunkKey(index)] = chunks[index];
    }
    store[kSettingsSyncEncodingKey] = encoding;
    store[kSettingsSyncUpdatedAtKey] =
        '${updatedAt ?? DateTime.now().millisecondsSinceEpoch}';
    if (!omitCount) store[kSettingsSyncCountKey] = '${chunks.length}';
  }

  /// Reads the committed payload back out of the fake store the way a
  /// reader would: count → chunks in index order → decode.
  Map<String, Object?> readStoredPayload(_CloudStorageFake fake, int clientId) {
    final store = fake.storeFor(clientId);
    final count = int.parse(store[kSettingsSyncCountKey]!);
    final buffer = StringBuffer();
    for (var index = 0; index < count; index++) {
      buffer.write(store[settingsSyncChunkKey(index)]!);
    }
    return decodeSettingsPayload(buffer.toString())!;
  }

  group('payload chunking and commit order', () {
    test('a payload over 3000 chars splits into bounded chunks', () {
      final encoded = 'A' * 7500;
      final chunks = chunkSettingsPayload(encoded);
      expect(chunks.length, 3);
      expect(chunks[0].length, kSettingsSyncChunkSize);
      expect(chunks[1].length, kSettingsSyncChunkSize);
      expect(chunks[2].length, 1500);
      expect(chunks.every((c) => c.length <= kSettingsSyncChunkSize), isTrue);
      expect(chunks.join(), encoded);
      // Every chunk key is a legal CloudStorage key.
      for (var index = 0; index < chunks.length; index++) {
        expect(
          CloudStorageClient.isValidKey(settingsSyncChunkKey(index)),
          isTrue,
        );
      }
    });

    test('upload writes every chunk before the metadata, count last', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      theme.enterToSend = true;
      final controller = openController(env.client, env.prefs, theme);

      await controller.syncToCloud();

      final saves = env.fake.calls
          .where((c) => c.method == 'saveStorageValue')
          .map((c) => c.params['key'] as String)
          .toList();
      expect(saves, isNotEmpty);
      final chunkSaves = saves
          .where((k) => RegExp(r'^mithka_settings_\d+$').hasMatch(k))
          .toList();
      final metaSaves = saves
          .where((k) => !RegExp(r'^mithka_settings_\d+$').hasMatch(k))
          .toList();
      expect(chunkSaves, isNotEmpty);
      expect(metaSaves, [
        kSettingsSyncEncodingKey,
        kSettingsSyncUpdatedAtKey,
        kSettingsSyncCountKey,
      ]);
      // Every chunk landed before any metadata key; the count is the commit
      // marker and must be the very last write.
      final lastChunk = saves.lastIndexOf(chunkSaves.last);
      final firstMeta = saves.indexOf(metaSaves.first);
      expect(lastChunk, lessThan(firstMeta));
      expect(saves.last, kSettingsSyncCountKey);
      // The bot resolved once and was cached for the whole upload.
      expect(
        env.fake.requests.where((r) => r['@type'] == 'searchPublicChat').length,
        1,
      );
      expect(controller.localSyncedDate, isNotNull);
      expect(controller.hasCloudBackup, isTrue);
    });

    test('multi-chunk restore concatenates by index and round-trips', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      final settings = await controller.collectSettings();
      settings['enterToSend'] = true;
      settings['openChatsAtLatest'] = true;
      settings['fontScale'] = 1.3;
      settings['appearanceMode'] = 'dark';
      // Random padding defeats gzip so the encoded payload spans several
      // chunks; restore must skip the unknown key and apply the rest.
      final random = Random(7);
      settings['unknown_padding'] = List.generate(
        6000,
        (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[random.nextInt(36)],
      ).join();
      final encoded = encodeSettingsPayload(settings);
      expect(encoded.length, greaterThan(kSettingsSyncChunkSize));
      expect(chunkSettingsPayload(encoded).length, greaterThan(1));

      // A fresh device: a separate preference store with nothing chosen.
      SharedPreferences.setMockInitialValues({});
      final freshPrefs = await SharedPreferences.getInstance();
      final freshTheme = ThemeController(freshPrefs);
      addTearDown(freshTheme.dispose);
      expect(freshTheme.enterToSend, isFalse);
      final restoreController = SettingsCloudSync(client: env.client);
      restoreController.initialize(freshPrefs);
      restoreController.attachTheme(freshTheme);
      addTearDown(restoreController.dispose);

      seedBackup(env.fake, env.clientId, settings, updatedAt: 1234567890123);
      await restoreController.restoreFromCloud();

      expect(freshTheme.enterToSend, isTrue);
      expect(freshTheme.openChatsAtLatest, isTrue);
      expect(freshTheme.fontScale, closeTo(1.3, 1e-9));
      expect(freshTheme.mode, AppearanceMode.dark);
      expect(
        restoreController.cloudSyncedDate,
        DateTime.fromMillisecondsSinceEpoch(1234567890123),
      );
      // Reads rode getStorageValues batches of at most 50 keys.
      final reads = env.fake.calls
          .where((c) => c.method == 'getStorageValues')
          .toList();
      expect(reads, isNotEmpty);
      for (final read in reads) {
        expect(
          (read.params['keys'] as List).length,
          lessThanOrEqualTo(CloudStorageClient.readBatchSize),
        );
      }
    });
  });

  group('interrupted and corrupt backups', () {
    test('chunks without the commit marker read as no backup', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      theme.enterToSend = true;
      final controller = openController(env.client, env.prefs, theme);
      seedBackup(
        env.fake,
        env.clientId,
        await controller.collectSettings(),
        omitCount: true,
      );

      await expectLater(
        controller.restoreFromCloud(),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.messageKey,
            'messageKey',
            'cloudSyncErrorNoBackup',
          ),
        ),
      );
      // Nothing was applied and no chunk was even fetched.
      expect(theme.enterToSend, isTrue);
      expect(
        env.fake.calls.where((c) => c.method == 'getStorageValues').length,
        1, // only the metadata probe
      );
      expect(controller.hasCloudBackup, isNot(true));
    });

    test('a missing chunk is corrupt, never a partial restore', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      final settings = await controller.collectSettings();
      final random = Random(11);
      settings['unknown_padding'] = List.generate(
        6000,
        (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[random.nextInt(36)],
      ).join();
      seedBackup(env.fake, env.clientId, settings, dropChunk: 1);

      await expectLater(
        controller.restoreFromCloud(),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.messageKey,
            'messageKey',
            'cloudSyncErrorCorrupt',
          ),
        ),
      );
    });

    test('an unknown encoding is rejected', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      seedBackup(
        env.fake,
        env.clientId,
        await controller.collectSettings(),
        encoding: 'rot13_v9',
      );

      await expectLater(
        controller.restoreFromCloud(),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.messageKey,
            'messageKey',
            'cloudSyncErrorCorrupt',
          ),
        ),
      );
    });

    test(
      'fetchCloudSyncedDate reports absent without a commit marker',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        seedBackup(
          env.fake,
          env.clientId,
          await controller.collectSettings(),
          omitCount: true,
        );

        await controller.fetchCloudSyncedDate();
        expect(controller.hasCloudBackup, isFalse);
        expect(controller.cloudSyncedDate, isNull);

        // A committed backup flips the state and carries its timestamp.
        env.fake.storeFor(env.clientId)[kSettingsSyncCountKey] = '1';
        env.fake.storeFor(env.clientId)[kSettingsSyncUpdatedAtKey] = '42';
        await controller.fetchCloudSyncedDate();
        expect(controller.hasCloudBackup, isTrue);
        expect(
          controller.cloudSyncedDate,
          DateTime.fromMillisecondsSinceEpoch(42),
        );
      },
    );
  });

  group('restore type validation', () {
    test(
      'wrong-typed and unknown keys are skipped, valid ones apply',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        final settings = await controller.collectSettings();
        // Plant wrong types: a bool as a string, a double as a string, an int
        // as a bool, a stringList as a string, an invalid enum spelling, and
        // an unknown key. Only the correctly-typed sibling may apply.
        settings['enterToSend'] = 'true';
        settings['fontScale'] = '1.5';
        settings['brandColor'] = true;
        settings['quickReactions'] = 'emoji:👍';
        settings['appearanceMode'] = 'neon';
        settings['totallyUnknownKey'] = 'value';
        settings['openChatsAtLatest'] = true;
        seedBackup(env.fake, env.clientId, settings);

        final before = theme.fontScale;
        await controller.restoreFromCloud();

        expect(theme.enterToSend, isFalse, reason: 'bool restored as string');
        expect(theme.fontScale, before, reason: 'double restored as string');
        expect(theme.quickReactions.length, defaultQuickReactions.length);
        expect(theme.mode, AppearanceMode.system, reason: 'invalid enum name');
        expect(
          theme.openChatsAtLatest,
          isTrue,
          reason: 'valid sibling applies',
        );
        expect(env.prefs.containsKey('totallyUnknownKey'), isFalse);
      },
    );
  });

  group('folder tag sync type', () {
    test(
      'chat folder tags enabled by its controller sync and restore as a bool',
      () async {
        final env = await openAccount();
        final folderTags = ChatFolderTagController(
          env.prefs,
          query: (_) async => <String, dynamic>{},
          folderUpdates: const Stream<Map<String, dynamic>>.empty(),
        );
        addTearDown(folderTags.dispose);
        // The real controller setter persists a bool under preferenceKey;
        // collecting it as text threw `type 'bool' is not a subtype of type
        // 'String?' in type cast` inside sync's collect stage.
        await folderTags.setEnabled(true);
        expect(
          env.prefs.getBool(ChatFolderTagController.preferenceKey),
          isTrue,
        );

        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);

        await controller.syncToCloud();

        final uploaded = readStoredPayload(env.fake, env.clientId);
        expect(uploaded[ChatFolderTagController.preferenceKey], isTrue);

        // A fresh device restores the uploaded bool into the same key.
        SharedPreferences.setMockInitialValues({});
        final freshPrefs = await SharedPreferences.getInstance();
        final freshTheme = ThemeController(freshPrefs);
        addTearDown(freshTheme.dispose);
        final restoreController = SettingsCloudSync(client: env.client);
        restoreController.initialize(freshPrefs);
        restoreController.attachTheme(freshTheme);
        addTearDown(restoreController.dispose);

        await restoreController.restoreFromCloud();

        expect(
          freshPrefs.getBool(ChatFolderTagController.preferenceKey),
          isTrue,
        );
      },
    );
  });

  group('secret exclusion', () {
    test('planted secrets never ride in the uploaded payload', () async {
      final env = await openAccount(
        initialPrefs: {
          'aiApiKey': 'sk-live-secret',
          'passcodeHash': 'deadbeef',
          'proxyPassword': 'hunter2',
          'sessionToken': 'tok-secret',
          'enterToSend': true,
        },
      );
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);

      final collected = await controller.collectSettings();
      for (final secret in const [
        'aiApiKey',
        'passcodeHash',
        'proxyPassword',
        'sessionToken',
      ]) {
        expect(collected.containsKey(secret), isFalse);
      }

      await controller.syncToCloud();
      final uploaded = readStoredPayload(env.fake, env.clientId);
      for (final secret in const [
        'aiApiKey',
        'passcodeHash',
        'proxyPassword',
        'sessionToken',
      ]) {
        expect(uploaded.containsKey(secret), isFalse);
      }
      final raw = env.fake.storeFor(env.clientId).values.join();
      expect(raw.contains('sk-live-secret'), isFalse);
      expect(raw.contains('hunter2'), isFalse);
      expect(raw.contains('tok-secret'), isFalse);
      // The whitelisted preference did ride.
      expect(uploaded['enterToSend'], isTrue);
    });
  });

  group('section 1.4 gated preferences are excluded from the whitelist', () {
    test(
      'gated features never sync even when planted in preferences',
      () async {
        final env = await openAccount(
          initialPrefs: {
            'ghost_mode.enabled': true,
            'ghost_mode.blockReadReceipts': true,
            'ghost_mode.blockStoryReads': true,
            'ghost_mode.blockTyping': true,
            'ghost_mode.hideOnline': true,
            'ghost_mode.showSidebarEntry': true,
            'message_history.enable_all': true,
            'message_history.record_deleted': true,
            'message_history.record_edits': true,
            'message_history.record_private': true,
            'message_history.record_groups': true,
            'message_history.record_channels': true,
            'message_history.record_bots': true,
            'message_history.snapshot_private': true,
            'message_history.snapshot_groups': true,
            'message_history.snapshot_channels': true,
            'message_history.render_ghosts': true,
            'message_history.forward_protected_as_copy': true,
            'message_history.badge_style': 'icon',
            'messageFilter.showFiltered': true,
            'messageFilter.exemptPrivate': true,
            'messageFilter.exemptManaged': true,
            'filterRulePacks.enabled': <String>['pack_a'],
            'enterToSend': true,
          },
        );
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);

        final collected = await controller.collectSettings();
        const gated = <String>[
          'ghost_mode.enabled',
          'ghost_mode.blockReadReceipts',
          'ghost_mode.blockStoryReads',
          'ghost_mode.blockTyping',
          'ghost_mode.hideOnline',
          'ghost_mode.showSidebarEntry',
          'message_history.enable_all',
          'message_history.record_deleted',
          'message_history.record_edits',
          'message_history.record_private',
          'message_history.record_groups',
          'message_history.record_channels',
          'message_history.record_bots',
          'message_history.snapshot_private',
          'message_history.snapshot_groups',
          'message_history.snapshot_channels',
          'message_history.render_ghosts',
          'message_history.forward_protected_as_copy',
          'message_history.badge_style',
          'messageFilter.showFiltered',
          'messageFilter.exemptPrivate',
          'messageFilter.exemptManaged',
          'filterRulePacks.enabled',
        ];
        for (final key in gated) {
          expect(collected.containsKey(key), isFalse, reason: key);
        }
        expect(collected['enterToSend'], isTrue);

        await controller.syncToCloud();
        final uploaded = readStoredPayload(env.fake, env.clientId);
        for (final key in gated) {
          expect(uploaded.containsKey(key), isFalse, reason: key);
        }
        // A backup carrying a planted gated key cannot apply it either.
        SharedPreferences.setMockInitialValues({});
        final freshPrefs = await SharedPreferences.getInstance();
        final freshTheme = ThemeController(freshPrefs);
        addTearDown(freshTheme.dispose);
        final restoreController = SettingsCloudSync(client: env.client);
        restoreController.initialize(freshPrefs);
        restoreController.attachTheme(freshTheme);
        addTearDown(restoreController.dispose);
        seedBackup(env.fake, env.clientId, {
          ...uploaded,
          'messageFilter.showFiltered': true,
          'ghost_mode.enabled': true,
        });
        await restoreController.restoreFromCloud();
        expect(freshPrefs.containsKey('messageFilter.showFiltered'), isFalse);
        expect(freshPrefs.containsKey('ghost_mode.enabled'), isFalse);
      },
    );
  });

  group('delete', () {
    test('removes only mithka_settings* keys', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      await controller.syncToCloud();
      final store = env.fake.storeFor(env.clientId);
      store['unrelated_key'] = 'keep me';
      store['other_feature_prefix'] = 'keep me too';
      expect(
        store.keys.where((k) => k.startsWith(kSettingsSyncKeyPrefix)).length,
        greaterThan(0),
      );

      await controller.deleteCloudBackup();

      expect(store.containsKey('unrelated_key'), isTrue);
      expect(store.containsKey('other_feature_prefix'), isTrue);
      expect(
        store.keys.where((k) => k.startsWith(kSettingsSyncKeyPrefix)),
        isEmpty,
      );
      // Every deleted key carried the prefix — nothing else was touched.
      for (final call in env.fake.calls.where(
        (c) => c.method == 'deleteStorageValues',
      )) {
        for (final key in (call.params['keys'] as List).cast<String>()) {
          expect(key.startsWith(kSettingsSyncKeyPrefix), isTrue);
        }
      }
      expect(controller.hasCloudBackup, isFalse);
      expect(controller.cloudSyncedDate, isNull);
    });
  });

  group('auto-sync', () {
    test('defaults to off and stays inert through a burst', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      expect(controller.autoSync, isFalse);

      theme.enterToSend = true;
      theme.openChatsAtLatest = true;
      theme.hideSidebarPhone = true;
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(
        env.fake.calls.where((c) => c.method == 'saveStorageValue'),
        isEmpty,
      );
    });

    test('a burst of changes debounces into one upload', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      await controller.setAutoSync(true);
      expect(
        env.prefs.getBool(SettingsCloudSync.autoSyncPreferenceKey),
        isTrue,
      );

      // Changes spaced across the debounce window: each one must reset the
      // timer, so a zero-debounce implementation uploads several times
      // while the real one coalesces the whole burst into a single upload.
      theme.enterToSend = true;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      theme.openChatsAtLatest = true;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      theme.hideSidebarPhone = true;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      theme.showMemberTags = true;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      theme.simpleMode = true;
      // Still inside the window after the last change: nothing has fired.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(env.fake.requests, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final commits = env.fake.calls
          .where(
            (c) =>
                c.method == 'saveStorageValue' &&
                c.params['key'] == kSettingsSyncCountKey,
          )
          .length;
      expect(commits, 1, reason: 'one upload after the burst, not five');
      final uploaded = readStoredPayload(env.fake, env.clientId);
      expect(uploaded['enterToSend'], isTrue);
      expect(uploaded['simpleMode'], isTrue);
      expect(controller.localSyncedDate, isNotNull);
    });

    test('turning auto-sync off cancels a pending upload', () async {
      final env = await openAccount();
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      await controller.setAutoSync(true);
      theme.enterToSend = true;
      await controller.setAutoSync(false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        env.fake.calls.where((c) => c.method == 'saveStorageValue'),
        isEmpty,
      );
    });

    test('a toggle change re-uploads and drops the sensitive keys', () async {
      final env = await openAccount(
        initialPrefs: {
          'spamBlockKeywords': <String>['crypto'],
        },
      );
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      await controller.setAutoSync(true);
      await controller.setIncludeFilterRules(true);
      // The controller has not fetched yet, so no backup is known: the
      // toggle change itself does not schedule an upload...
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        env.fake.calls.where((c) => c.method == 'saveStorageValue'),
        isEmpty,
      );

      // ...but once a backup exists, turning the toggle off re-syncs and the
      // debounced upload no longer carries the sensitive keys.
      await controller.syncToCloud();
      expect(
        readStoredPayload(
          env.fake,
          env.clientId,
        ).containsKey('spamBlockKeywords'),
        isTrue,
      );
      await controller.setIncludeFilterRules(false);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final commits = env.fake.calls
          .where(
            (c) =>
                c.method == 'saveStorageValue' &&
                c.params['key'] == kSettingsSyncCountKey,
          )
          .length;
      expect(commits, 2, reason: 'the toggle change re-synced the backup');
      expect(
        readStoredPayload(
          env.fake,
          env.clientId,
        ).containsKey('spamBlockKeywords'),
        isFalse,
      );
    });
  });

  group('slot-aware routing', () {
    test(
      'every request rides the owning account, even after a switch',
      () async {
        final env = await openAccount();
        // A second signed-in account; the first one owns this sync.
        final otherSlot = env.client.addSlot();
        final otherClient = env.client.clientId(otherSlot)!;
        expect(otherClient, isNot(env.clientId));
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);

        // Flip the foreground account mid-upload: the in-flight sync must
        // stay pinned to the account it started on.
        var switched = false;
        env.fake.onRequest = (request, clientId) {
          if (!switched && request['@type'] == 'sendWebAppCustomRequest') {
            switched = true;
            env.client.debugSetActiveAccountForTesting(otherSlot, otherClient);
          }
        };

        await controller.syncToCloud();
        expect(switched, isTrue);
        expect(env.fake.requests, isNotEmpty);
        for (final request in env.fake.requests) {
          final clientId = request['@client_id'] as int?;
          // The fake records the routed client id on every request.
          expect(clientId, env.clientId);
        }
        // The other account's storage stayed empty.
        expect(env.fake.storeFor(otherClient), isEmpty);

        // Storage is per (bot, account): while the other account is in
        // front, its own fetch sees no backup at all.
        env.fake.requests.clear();
        await controller.fetchCloudSyncedDate();
        expect(controller.hasCloudBackup, isFalse);
        for (final request in env.fake.requests) {
          expect(request['@client_id'], otherClient);
        }

        // Back on the owning account, restore and delete pin to it again.
        env.client.debugSetActiveAccountForTesting(env.slot, env.clientId);
        env.fake.requests.clear();
        await controller.restoreFromCloud();
        await controller.deleteCloudBackup();
        for (final request in env.fake.requests) {
          expect(request['@client_id'], env.clientId);
        }
      },
    );

    test(
      'each slot warms the bot user before its first custom request',
      () async {
        final env = await openAccount();
        final otherSlot = env.client.addSlot();
        final otherClient = env.client.clientId(otherSlot)!;
        expect(otherClient, isNot(env.clientId));
        // One shared client: the numeric bot id is cached across slots, but
        // every slot's own TDLib user cache must be warmed separately.
        final storage = CloudStorageClient(client: env.client);

        await storage.saveValue('key_a', 'v', accountSlot: env.slot);
        await storage.saveValue('key_b', 'v', accountSlot: otherSlot);

        // searchPublicChat ran on BOTH clients, in order, before each one's
        // first sendWebAppCustomRequest.
        final resolves = env.fake.requests
            .where((r) => r['@type'] == 'searchPublicChat')
            .map((r) => r['@client_id'])
            .toList();
        expect(resolves, [env.clientId, otherClient]);
        expect(env.fake.storeFor(env.clientId)['key_a'], 'v');
        expect(env.fake.storeFor(otherClient)['key_b'], 'v');

        // A warmed slot reuses the cached id without resolving again.
        env.fake.requests.clear();
        await storage.saveValue('key_c', 'v', accountSlot: env.slot);
        expect(
          env.fake.requests.where((r) => r['@type'] == 'searchPublicChat'),
          isEmpty,
        );
        expect(env.fake.storeFor(env.clientId)['key_c'], 'v');
      },
    );
  });

  group('sensitive opt-in toggles', () {
    test('both toggles default off; sensitive keys never ride', () async {
      final env = await openAccount(
        initialPrefs: {
          'spamBlockKeywords': <String>['crypto', 'casino'],
          'spamBlockSenderIds': <String>['123', '456'],
          'spamBlockKeywordListUrl': 'https://example.invalid/list.txt',
          'enterToSend': true,
          'ai.provider_mode': 'open_ai_compatible',
          'mithka.notifications.inAppSounds.v1': false,
          'translation.enabled': true,
          'mithka.haptics.enabled.v1': false,
        },
      );
      FlutterSecureStorage.setMockInitialValues({
        AiSettingsController.apiKeyStorageKey: 'sk-test-secret-key',
      });
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      expect(controller.includeAiApiKey, isFalse);
      expect(controller.includeFilterRules, isFalse);
      // Never written = null, which reads as off.
      expect(
        env.prefs.getBool(SettingsCloudSync.includeAiApiKeyPreferenceKey) ??
            false,
        isFalse,
      );
      expect(
        env.prefs.getBool(SettingsCloudSync.includeFilterRulesPreferenceKey) ??
            false,
        isFalse,
      );

      final collected = await controller.collectSettings();
      expect(collected.containsKey('mithka.ai.api_key.v1'), isFalse);
      expect(collected.containsKey('spamBlockKeywords'), isFalse);
      expect(collected.containsKey('spamBlockSenderIds'), isFalse);
      expect(collected.containsKey('spamBlockKeywordListUrl'), isFalse);
      // The base (non-sensitive) settings did ride.
      expect(collected['enterToSend'], isTrue);
      expect(
        collected.keys,
        containsAll(<String>[
          'appearanceMode',
          'ai.provider_mode',
          'mithka.notifications.inAppSounds.v1',
          'translation.enabled',
          'mithka.haptics.enabled.v1',
        ]),
      );

      await controller.syncToCloud();
      final uploaded = readStoredPayload(env.fake, env.clientId);
      expect(uploaded.containsKey('mithka.ai.api_key.v1'), isFalse);
      expect(uploaded.containsKey('spamBlockKeywords'), isFalse);
      // The raw store bytes never carry the planted key either.
      final raw = env.fake.storeFor(env.clientId).values.join();
      expect(raw.contains('sk-test-secret-key'), isFalse);
      expect(raw.contains('crypto'), isFalse);
      expect(uploaded['enterToSend'], isTrue);
    });

    test('toggle on collects the sensitive keys and round-trips', () async {
      final env = await openAccount(
        initialPrefs: {
          'spamBlockKeywords': <String>['crypto', 'casino'],
          'spamBlockSenderIds': <String>['123', '456'],
          'spamBlockKeywordListUrl': 'https://example.invalid/list.txt',
        },
      );
      FlutterSecureStorage.setMockInitialValues({
        AiSettingsController.apiKeyStorageKey: 'sk-test-secret-key',
      });
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      await controller.setIncludeAiApiKey(true);
      await controller.setIncludeFilterRules(true);
      expect(
        env.prefs.getBool(SettingsCloudSync.includeAiApiKeyPreferenceKey),
        isTrue,
      );
      expect(
        env.prefs.getBool(SettingsCloudSync.includeFilterRulesPreferenceKey),
        isTrue,
      );

      final collected = await controller.collectSettings();
      expect(collected['mithka.ai.api_key.v1'], 'sk-test-secret-key');
      expect(collected['spamBlockKeywords'], ['crypto', 'casino']);
      expect(collected['spamBlockSenderIds'], ['123', '456']);
      expect(
        collected['spamBlockKeywordListUrl'],
        'https://example.invalid/list.txt',
      );

      await controller.syncToCloud();

      // A fresh device: nothing in its stores yet.
      SharedPreferences.setMockInitialValues({});
      final freshPrefs = await SharedPreferences.getInstance();
      final freshTheme = ThemeController(freshPrefs);
      addTearDown(freshTheme.dispose);
      final restoreController = SettingsCloudSync(client: env.client);
      restoreController.initialize(freshPrefs);
      restoreController.attachTheme(freshTheme);
      addTearDown(restoreController.dispose);
      // Fresh device left the toggles off: restore applies what the payload
      // carries regardless (it was written by a device opted in).
      await restoreController.restoreFromCloud();

      expect(freshPrefs.getStringList('spamBlockKeywords'), [
        'crypto',
        'casino',
      ]);
      expect(freshPrefs.getStringList('spamBlockSenderIds'), ['123', '456']);
      expect(
        freshPrefs.getString('spamBlockKeywordListUrl'),
        'https://example.invalid/list.txt',
      );
      expect(
        await const FlutterSecureStorage().read(
          key: AiSettingsController.apiKeyStorageKey,
        ),
        'sk-test-secret-key',
      );
    });

    test(
      'restore type validation rejects a wrong-shape sensitive value',
      () async {
        FlutterSecureStorage.setMockInitialValues(const {});
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        final settings = await controller.collectSettings();
        // A backup written by a tampered client: the keywords list came back
        // as a string and the API key as a list. Restore must skip both.
        settings['spamBlockKeywords'] = 'crypto';
        settings['mithka.ai.api_key.v1'] = ['sk-not-a-string'];
        settings['spamBlockKeywordListUrl'] = 42;
        seedBackup(env.fake, env.clientId, settings);

        await controller.restoreFromCloud();

        expect(env.prefs.getStringList('spamBlockKeywords'), isNull);
        expect(
          await const FlutterSecureStorage().read(
            key: AiSettingsController.apiKeyStorageKey,
          ),
          isNull,
        );
        expect(env.prefs.getString('spamBlockKeywordListUrl'), isNull);
      },
    );

    test('turning a toggle off and re-syncing removes the keys', () async {
      final env = await openAccount(
        initialPrefs: {
          'spamBlockKeywords': <String>['crypto'],
          'spamBlockSenderIds': <String>['123'],
        },
      );
      FlutterSecureStorage.setMockInitialValues({
        AiSettingsController.apiKeyStorageKey: 'sk-test-secret-key',
      });
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      await controller.setIncludeAiApiKey(true);
      await controller.setIncludeFilterRules(true);
      await controller.syncToCloud();
      var uploaded = readStoredPayload(env.fake, env.clientId);
      expect(uploaded.containsKey('mithka.ai.api_key.v1'), isTrue);
      expect(uploaded.containsKey('spamBlockKeywords'), isTrue);

      await controller.setIncludeAiApiKey(false);
      await controller.setIncludeFilterRules(false);
      await controller.syncToCloud();
      uploaded = readStoredPayload(env.fake, env.clientId);
      expect(uploaded.containsKey('mithka.ai.api_key.v1'), isFalse);
      expect(uploaded.containsKey('spamBlockKeywords'), isFalse);
      expect(uploaded.containsKey('spamBlockSenderIds'), isFalse);
      expect(uploaded.containsKey('spamBlockKeywordListUrl'), isFalse);
      // The base settings are still there after the re-sync.
      expect(uploaded.containsKey('enterToSend'), isTrue);
      final raw = env.fake.storeFor(env.clientId).values.join();
      expect(raw.contains('sk-test-secret-key'), isFalse);
      expect(raw.contains('crypto'), isFalse);
    });

    test('account backup and session secrets never ride along', () async {
      final env = await openAccount(
        initialPrefs: {
          'mithka.accountBackup.enabled': true,
          'drachma.session.secret': 'session-secret-payload',
          'botApiToken': '123456:bot-token',
          'passcodeHash': 'deadbeef',
          'spamBlockKeywords': <String>['crypto'],
        },
      );
      final theme = openTheme(env.prefs);
      final controller = openController(env.client, env.prefs, theme);
      // Even with every opt-in turned on, the structural exclusions hold.
      await controller.setIncludeAiApiKey(true);
      await controller.setIncludeFilterRules(true);

      final collected = await controller.collectSettings();
      expect(collected.containsKey('mithka.accountBackup.enabled'), isFalse);
      expect(collected.containsKey('drachma.session.secret'), isFalse);
      expect(collected.containsKey('botApiToken'), isFalse);
      expect(collected.containsKey('passcodeHash'), isFalse);

      await controller.syncToCloud();
      final raw = env.fake.storeFor(env.clientId).values.join();
      expect(raw.contains('session-secret-payload'), isFalse);
      expect(raw.contains('bot-token'), isFalse);
      expect(raw.contains('deadbeef'), isFalse);
    });
  });

  group('sync content page', () {
    testWidgets('renders the concrete failure reason with a copyable diagnostic', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      // The shared TDLib client has no account slot: the initial cloud-date
      // fetch fails with "no client" and the page must render the concrete
      // reason inline, not just toast it.
      SettingsCloudSync.shared.initialize(prefs);
      SettingsCloudSync.shared.ensureThemeAttached(theme);
      addTearDown(SettingsCloudSync.shared.detachTheme);

      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(extensions: [AppColors.light]),
            home: const CloudSyncSettingsView(showBackButton: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The initial fetch fails: the error row renders the localized
      // headline and the concrete reason inline, not just in a toast.
      expect(
        find.byKey(const ValueKey('cloud-sync-last-error')),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data != null &&
              widget.data!.contains('No TDLib client for account slot 0'),
        ),
        findsOneWidget,
      );
      // The copyable diagnostic affordance is present.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is AppIcon && widget.icon == HeroAppIcons.clipboard,
        ),
        findsOneWidget,
      );

      // The clipboard icon is the copyable diagnostic affordance: tapping the
      // row copies the headline and detail so a user without adb can paste the
      // exact failure into a report. // Let the toasts' close timers expire before teardown.
      await tester.pump(const Duration(milliseconds: 1500));
    });

    testWidgets('renders both opt-in toggles off with the warning', (
      tester,
    ) async {
      // A TDLib proxy that answers nothing useful: the page's initial fetch
      // fails, which only toasts (no overlay here), and the rows still paint.
      final updates = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(updates.close);
      TdClient.shared.configureProxy(
        TdClientProxyTransport(
          accountSlot: 0,
          accountUserId: 1,
          query: (_) async => const {'@type': 'ok'},
          send: (_) async {},
          updates: updates.stream,
        ),
      );
      addTearDown(TdClient.shared.closeProxy);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      // Reset the process-wide singleton this page reads.
      SettingsCloudSync.shared.initialize(prefs);
      SettingsCloudSync.shared.ensureThemeAttached(theme);
      addTearDown(SettingsCloudSync.shared.detachTheme);

      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(extensions: [AppColors.light]),
            home: const CloudSyncSettingsView(showBackButton: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both toggles render, default off, with the warning note visible.
      final aiKeyRow = find.byKey(const ValueKey('cloud-sync-include-ai-key'));
      final filterRow = find.byKey(
        const ValueKey('cloud-sync-include-filter-rules'),
      );
      await tester.scrollUntilVisible(aiKeyRow, 200);
      await tester.scrollUntilVisible(filterRow, 200);
      expect(aiKeyRow, findsOneWidget);
      expect(filterRow, findsOneWidget);
      expect(
        tester
            .widget<AppSwitch>(
              find.descendant(of: aiKeyRow, matching: find.byType(AppSwitch)),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<AppSwitch>(
              find.descendant(of: filterRow, matching: find.byType(AppSwitch)),
            )
            .value,
        isFalse,
      );
      await tester.scrollUntilVisible(
        find.text(AppStrings.t(AppStringKeys.cloudSyncSensitiveWarning)),
        200,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.cloudSyncSensitiveWarning)),
        findsWidgets,
      );

      // Flipping a switch persists the toggle and turns the knob on.
      await tester.tap(filterRow);
      await tester.pumpAndSettle();
      expect(
        prefs.getBool(SettingsCloudSync.includeFilterRulesPreferenceKey),
        isTrue,
      );
      expect(SettingsCloudSync.shared.includeFilterRules, isTrue);
      expect(
        tester
            .widget<AppSwitch>(
              find.descendant(of: filterRow, matching: find.byType(AppSwitch)),
            )
            .value,
        isTrue,
      );
      // Let the failure toast's close timer expire before teardown.
      await tester.pump(const Duration(milliseconds: 1500));
    });
  });

  group('failure mapping and warm-up retry', () {
    test(
      'a throwing AI-key reader fails sync with the localized network error, never a raw error',
      () async {
        final env = await openAccount(
          initialPrefs: {SettingsCloudSync.includeAiApiKeyPreferenceKey: true},
        );
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        // A Keychain/Lockbox-shaped platform error thrown from a reader:
        // whatever escapes collectSettings must arrive localized.
        SettingsCloudSync.aiApiKeyReadOverrideForTest = (key) async {
          throw PlatformException(
            code: 'secure-storage',
            message: 'lockbox unavailable',
          );
        };

        await expectLater(
          controller.syncToCloud(),
          throwsA(
            isA<CloudStorageException>().having(
              (e) => e.messageKey,
              'messageKey',
              'cloudSyncErrorNetwork',
            ),
          ),
        );
        expect(
          controller.busy,
          isFalse,
          reason: 'the failed sync released the busy state',
        );
        expect(controller.lastError, isA<CloudStorageException>());
      },
    );

    test(
      'a failing encoder fails sync with the localized network error, never a raw error',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        controller.encodeOverrideForTest = (settings) async {
          throw StateError('isolate spawn failed');
        };

        await expectLater(
          controller.syncToCloud(),
          throwsA(
            isA<CloudStorageException>().having(
              (e) => e.messageKey,
              'messageKey',
              'cloudSyncErrorNetwork',
            ),
          ),
        );
        // The encode failed before any transport write: no chunk, no commit.
        expect(
          env.fake.calls.where((c) => c.method == 'saveStorageValue'),
          isEmpty,
        );
      },
    );

    test(
      'a first-request user-not-found retries the resolve once and syncs',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        // The slot's FIRST custom request loses the warm-up race even though
        // searchPublicChat already answered: the bot user is not resolvable
        // yet on that client.
        env.fake.rejectNextCustomRequest(env.clientId);

        await controller.syncToCloud();

        // One re-resolve for the slot, then the resend succeeds.
        final resolves = env.fake.requests
            .where((r) => r['@type'] == 'searchPublicChat')
            .length;
        expect(resolves, 2);
        final commits = env.fake.calls
            .where(
              (c) =>
                  c.method == 'saveStorageValue' &&
                  c.params['key'] == kSettingsSyncCountKey,
            )
            .length;
        expect(commits, 1);
        expect(controller.localSyncedDate, isNotNull);
        expect(readStoredPayload(env.fake, env.clientId), isNotNull);
      },
    );

    test(
      'a permanently unreachable bot surfaces the resolution error, not network',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        env.fake.failCustomRequestsFor(env.clientId);

        await expectLater(
          controller.syncToCloud(),
          throwsA(
            isA<CloudStorageException>().having(
              (e) => e.messageKey,
              'messageKey',
              'cloudSyncErrorUserNotFound',
            ),
          ),
        );
        // The single retry fired and gave up — two attempts, not a loop.
        final customs = env.fake.requests
            .where((r) => r['@type'] == 'sendWebAppCustomRequest')
            .length;
        expect(customs, 2);
        expect(
          env.fake.calls.where((c) => c.method == 'saveStorageValue'),
          isEmpty,
        );
      },
    );

    test(
      'a server-side rejection maps to server-rejected with the server reason',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final storage = CloudStorageClient(client: env.client);
        final controller = SettingsCloudSync(
          client: env.client,
          storage: storage,
        );
        controller.initialize(env.prefs);
        controller.attachTheme(theme);
        addTearDown(controller.dispose);
        // A 400 that is not a user-resolution failure: the server declined the
        // request with its own reason.
        env.fake.failCustomRequestsFor(
          env.clientId,
          message: 'Web app is not available',
        );

        await expectLater(
          controller.syncToCloud(),
          throwsA(
            isA<CloudStorageException>()
                .having(
                  (e) => e.messageKey,
                  'messageKey',
                  'cloudSyncErrorServerRejected',
                )
                .having(
                  (e) => e.detail,
                  'detail',
                  contains('code=400 message=Web app is not available'),
                ),
          ),
        );
        // Not a warm-up race: no retry, one attempt, no writes.
        final customs = env.fake.requests
            .where((r) => r['@type'] == 'sendWebAppCustomRequest')
            .length;
        expect(customs, 1);
        expect(
          storage.lastTransportError,
          isA<TdError>()
              .having((e) => e.code, 'code', 400)
              .having((e) => e.message, 'message', 'Web app is not available'),
        );
        expect(
          env.fake.calls.where((c) => c.method == 'saveStorageValue'),
          isEmpty,
        );
      },
    );

    test(
      'warm-up chain resolves searchPublicChat then getUser before the first custom request',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);

        await controller.syncToCloud();

        expect(controller.localSyncedDate, isNotNull);
        final clientRequests = env.fake.requests
            .where((r) => r['@client_id'] == env.clientId)
            .toList();
        final resolves = clientRequests
            .where((r) => r['@type'] == 'searchPublicChat')
            .length;
        final gets = clientRequests
            .where((r) => r['@type'] == 'getUser')
            .length;
        expect(resolves, 1);
        expect(gets, 1);
        final firstSearch = clientRequests.indexWhere(
          (r) => r['@type'] == 'searchPublicChat',
        );
        final getUser = clientRequests.indexWhere(
          (r) => r['@type'] == 'getUser',
        );
        final firstCustom = clientRequests.indexWhere(
          (r) => r['@type'] == 'sendWebAppCustomRequest',
        );
        expect(firstSearch, greaterThanOrEqualTo(0));
        expect(getUser, greaterThan(firstSearch));
        expect(firstCustom, greaterThan(getUser));
      },
    );

    test(
      'a failing decoder fails restore with the localized network error, never a raw error',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        seedBackup(env.fake, env.clientId, await controller.collectSettings());
        controller.decodeOverrideForTest = (encoded) async {
          throw StateError('isolate spawn failed');
        };

        await expectLater(
          controller.restoreFromCloud(),
          throwsA(
            isA<CloudStorageException>().having(
              (e) => e.messageKey,
              'messageKey',
              'cloudSyncErrorNetwork',
            ),
          ),
        );
      },
    );

    test(
      'a throwing restore writer fails restore with the localized network error, never a raw error',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        final settings = await controller.collectSettings();
        settings['mithka.ai.api_key.v1'] = 'sk-throw-on-write';
        seedBackup(env.fake, env.clientId, settings);
        SettingsCloudSync.aiApiKeyWriteOverrideForTest = (key, value) async {
          throw PlatformException(
            code: 'secure-storage',
            message: 'keychain locked',
          );
        };

        await expectLater(
          controller.restoreFromCloud(),
          throwsA(
            isA<CloudStorageException>().having(
              (e) => e.messageKey,
              'messageKey',
              'cloudSyncErrorNetwork',
            ),
          ),
        );
      },
    );
  });

  group('transport limits', () {
    test('getValues splits reads into batches of 50', () async {
      final env = await openAccount();
      final storage = CloudStorageClient(client: env.client);
      final store = env.fake.storeFor(env.clientId);
      final keys = [for (var i = 0; i < 120; i++) 'key_$i'];
      for (final key in keys) {
        store[key] = 'v';
      }

      final values = await storage.getValues(keys, accountSlot: env.slot);
      expect(values.length, 120);
      final reads = env.fake.calls
          .where((c) => c.method == 'getStorageValues')
          .toList();
      expect(reads.length, 3);
      expect((reads[0].params['keys'] as List).length, 50);
      expect((reads[1].params['keys'] as List).length, 50);
      expect((reads[2].params['keys'] as List).length, 20);
    });

    test('illegal keys and oversized values fail before the network', () async {
      final env = await openAccount();
      final storage = CloudStorageClient(client: env.client);
      await expectLater(
        storage.saveValue('bad key!', 'v', accountSlot: env.slot),
        throwsA(isA<CloudStorageException>()),
      );
      await expectLater(
        storage.saveValue('ok_key', 'x' * 4097, accountSlot: env.slot),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.messageKey,
            'messageKey',
            'cloudSyncErrorTooLarge',
          ),
        ),
      );
      expect(env.fake.calls, isEmpty);
    });
  });

  group('bot id resolution and error diagnosability', () {
    test(
      'sendWebAppCustomRequest uses the known botUserId, not a searchPublicChat chat id',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        // searchPublicChat resolves a private chat whose id is NOT the bot
        // user id; the custom request must still use the known bot user id.
        env.fake.searchPublicChatOverrideId = 111222333;

        await controller.syncToCloud();

        expect(controller.localSyncedDate, isNotNull);
        final customs = env.fake.requests
            .where((r) => r['@type'] == 'sendWebAppCustomRequest')
            .toList();
        expect(customs, isNotEmpty);
        for (final request in customs) {
          expect(request['bot_user_id'], CloudStorageClient.botUserId);
        }
      },
    );

    test(
      'a failing warm-up resolution does not abort before the request is attempted',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final controller = openController(env.client, env.prefs, theme);
        // searchPublicChat answers with a TDLib error on this slot.
        env.fake.failSearchPublicChat = true;

        await controller.syncToCloud();

        // The request was still attempted with the known bot id and succeeded.
        expect(controller.localSyncedDate, isNotNull);
        final customs = env.fake.requests
            .where((r) => r['@type'] == 'sendWebAppCustomRequest')
            .toList();
        expect(customs, isNotEmpty);
        for (final request in customs) {
          expect(request['bot_user_id'], CloudStorageClient.botUserId);
        }
      },
    );

    test(
      'a genuine TdError surfaces its code and message in the diagnostic detail',
      () async {
        final env = await openAccount();
        final theme = openTheme(env.prefs);
        final storage = CloudStorageClient(client: env.client);
        final controller = SettingsCloudSync(
          client: env.client,
          storage: storage,
        );
        controller.initialize(env.prefs);
        controller.attachTheme(theme);
        addTearDown(controller.dispose);
        // Warm-up fails, and the custom request itself fails with a real
        // TDLib error. The request must still be attempted, and its own
        // code/message (not the warm-up's) must be captured for diagnosis.
        env.fake.failSearchPublicChat = true;
        env.fake.failCustomRequestsFor(env.clientId);

        await expectLater(
          controller.syncToCloud(),
          throwsA(
            isA<CloudStorageException>().having(
              (e) => e.detail,
              'detail',
              allOf([contains('code=400'), contains('message=User not found')]),
            ),
          ),
        );
        // The custom request was attempted (not aborted at warm-up).
        final customs = env.fake.requests
            .where((r) => r['@type'] == 'sendWebAppCustomRequest')
            .toList();
        expect(customs, isNotEmpty);
        for (final request in customs) {
          expect(request['bot_user_id'], CloudStorageClient.botUserId);
        }
        // The real error is captured in the transport's diagnostic surface.
        expect(
          storage.lastTransportError,
          isA<TdError>()
              .having((e) => e.code, 'code', 400)
              .having((e) => e.message, 'message', 'User not found'),
        );
      },
    );

    test(
      'the four reserved methods all use the known bot user id and pin the slot',
      () async {
        final env = await openAccount();
        final storage = CloudStorageClient(client: env.client);
        await storage.saveValue('k', 'v', accountSlot: env.slot);
        expect(env.fake.storeFor(env.clientId)['k'], 'v');
        await storage.getValues(['k'], accountSlot: env.slot);
        await storage.deleteValues(['k'], accountSlot: env.slot);
        await storage.getKeys(accountSlot: env.slot);

        final customs = env.fake.calls
            .where(
              (c) => const <String>{
                'saveStorageValue',
                'getStorageValues',
                'deleteStorageValues',
                'getStorageKeys',
              }.contains(c.method),
            )
            .toList();
        expect(customs.length, 4);
        for (final call in customs) {
          final request = env.fake.requests.firstWhere(
            (r) =>
                r['@type'] == 'sendWebAppCustomRequest' &&
                r['method'] == call.method &&
                r['@client_id'] == env.clientId,
          );
          expect(request['bot_user_id'], CloudStorageClient.botUserId);
        }
      },
    );
  });
}

/// In-memory CloudStorage KV keyed by the routed TDLib client id, answering
/// the four reserved custom methods exactly as the bot would.
class _CloudStorageFake {
  final Map<int, Map<String, String>> stores = {};
  final List<({int clientId, String method, Map<String, Object?> params})>
  calls = [];
  final List<Map<String, dynamic>> requests = [];
  void Function(Map<String, dynamic> request, int clientId)? onRequest;

  /// Clients that have loaded the bot user via searchPublicChat. Each TDLib
  /// client keeps its own user cache, and sendWebAppCustomRequest resolves
  /// the bot with get_input_user — a client that never loaded the user
  /// answers "User not found", exactly like the real transport.
  final Set<int> _botResolvedClients = {};

  /// Clients whose NEXT sendWebAppCustomRequest answers the warm-up race
  /// error once, even though searchPublicChat already answered: the bot
  /// user has not reached that client's cache yet.
  final Set<int> _rejectOnceClients = {};

  /// Clients whose EVERY sendWebAppCustomRequest fails, with the server's own
  /// code and message: a bot the account cannot reach at all.
  final Map<int, ({int code, String message})> _failingClients = {};

  /// Overrides the id searchPublicChat returns. By default it returns the
  /// bot user id; a test can set a different (chat) id to prove the custom
  /// request never uses the searchPublicChat result as bot_user_id.
  int? searchPublicChatOverrideId;

  /// When true, searchPublicChat answers with a TDLib error. The client is
  /// still marked as having seen the bot so the custom request can proceed;
  /// this isolates "the warm-up query failed" from "the bot is not resolved".
  bool failSearchPublicChat = false;

  void rejectNextCustomRequest(int clientId) =>
      _rejectOnceClients.add(clientId);

  void failCustomRequestsFor(
    int clientId, {
    int code = 400,
    String message = 'User not found',
  }) {
    _failingClients[clientId] = (code: code, message: message);
  }

  Map<String, String> storeFor(int clientId) =>
      stores.putIfAbsent(clientId, () => {});

  Future<Map<String, dynamic>> respond(
    Map<String, dynamic> request,
    int clientId,
  ) async {
    requests.add({...request, '@client_id': clientId});
    onRequest?.call(request, clientId);
    final type = request['@type'];
    if (type == 'searchPublicChat') {
      _botResolvedClients.add(clientId);
      if (failSearchPublicChat) {
        return {
          '@type': 'error',
          'code': 999,
          'message': 'searchPublicChat failed',
        };
      }
      return {
        '@type': 'chat',
        'id': searchPublicChatOverrideId ?? CloudStorageClient.botUserId,
        'type': {
          '@type': 'chatTypePrivate',
          'user_id': CloudStorageClient.botUserId,
        },
      };
    }
    if (type == 'sendWebAppCustomRequest') {
      final failing = _failingClients[clientId];
      if (_rejectOnceClients.remove(clientId) ||
          failing != null ||
          !_botResolvedClients.contains(clientId)) {
        return {
          '@type': 'error',
          'code': failing?.code ?? 400,
          'message': failing?.message ?? 'User not found',
        };
      }
      final method = request['method'] as String;
      final params =
          jsonDecode(request['parameters'] as String) as Map<String, Object?>;
      calls.add((clientId: clientId, method: method, params: params));
      final store = storeFor(clientId);
      switch (method) {
        case 'saveStorageValue':
          store[params['key'] as String] = params['value'] as String;
          return {'@type': 'customRequestResult', 'result': ''};
        case 'getStorageValues':
          final keys = (params['keys'] as List).cast<String>();
          final out = <String, String>{
            for (final key in keys)
              if (store.containsKey(key)) key: store[key]!,
          };
          return {'@type': 'customRequestResult', 'result': jsonEncode(out)};
        case 'deleteStorageValues':
          for (final key in (params['keys'] as List).cast<String>()) {
            store.remove(key);
          }
          return {'@type': 'customRequestResult', 'result': ''};
        case 'getStorageKeys':
          return {
            '@type': 'customRequestResult',
            'result': jsonEncode(store.keys.toList()),
          };
        default:
          throw StateError('unexpected custom method $method');
      }
    }
    return {'@type': 'ok'};
  }
}

class _FakeBindings implements TdBindings {
  int _nextClientId = 100;

  @override
  int createClientId() => _nextClientId++;

  @override
  void send(int clientId, String request) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
