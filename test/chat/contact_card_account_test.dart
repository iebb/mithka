//
//  contact_card_account_test.dart
//
//  A shared contact's avatar is recovered with one getUser against the
//  user_id the card carries. User ids and their photos are per account, so
//  the lookup must go to the account whose transcript shows the card — the
//  foreground client would answer with another account's user (or none).
//  These tests pin which client serves the lookup.
//

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_special_content.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for tdjson: allocates the client ids the account registry binds
/// to each slot and answers the close handshake.
class _FakeBindings implements TdBindings {
  _FakeBindings(this._client);

  final TdClient _client;
  int _nextClientId = 100;

  @override
  int createClientId() => _nextClientId++;

  @override
  void send(int clientId, String request) {
    final decoded = jsonDecode(request) as Map<String, dynamic>;
    if (decoded['@type'] == 'close') {
      _client.debugCompleteClientClosed(clientId);
    }
  }

  @override
  bool get supportsSessionStringBackup => false;

  @override
  bool get supportsTransferBoost => false;

  @override
  String? receive(double timeout) => throw UnimplementedError();

  @override
  Object? receiveJson(double timeout) => throw UnimplementedError();

  @override
  String? execute(String request) => throw UnimplementedError();

  @override
  String exportSessionString(
    String sourcePath, {
    required int apiId,
    required bool testMode,
    required int userId,
  }) => throw UnimplementedError();

  @override
  void importSessionString(String sessionString, String destinationPath) {
    throw UnimplementedError();
  }

  @override
  void configureTransferBoost({
    required int downloadChunkSize,
    required int downloadParallelism,
    required int uploadChunkSize,
    required int uploadParallelism,
  }) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Two real accounts in the registry: slot 1 owns client 100 (the
  // foreground account), slot 2 owns client 101 (the transcript's account).
  const foregroundSlot = 1;
  const transcriptSlot = 2;
  final queries = <(int clientId, Map<String, dynamic> request)>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final supportDir = Directory.systemTemp.createTempSync(
      'mithka_contact_card',
    );
    final client = TdClient.shared;
    client.prepareForTesting(
      prefs: prefs,
      supportDir: supportDir.path,
      bindings: _FakeBindings(client),
      queryOverride: (request, clientId) async {
        queries.add((clientId, request));
        if (request['@type'] == 'getUser') {
          return {'@type': 'user', 'id': request['user_id'], 'first_name': 'A'};
        }
        return <String, dynamic>{'@type': 'ok'};
      },
    );
    expect(client.addSlot(), foregroundSlot);
    expect(client.addSlot(), transcriptSlot);
    client.setActive(foregroundSlot);
  });

  setUp(queries.clear);

  Future<void> pumpCard(WidgetTester tester, {int? accountSlot}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MessageContactCardContent(
              contact: const MessageContactCard(
                phoneNumber: '+1 555 0100',
                firstName: 'Ada',
                lastName: 'Lovelace',
                vcard: '',
                userId: 55,
              ),
              background: const Color(0xFFEFEFEF),
              foreground: const Color(0xFF222222),
              secondary: const Color(0xFF666666),
              accountSlot: accountSlot,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('the avatar lookup goes to the transcript account', (
    tester,
  ) async {
    await pumpCard(tester, accountSlot: transcriptSlot);
    final lookups = [
      for (final (clientId, request) in queries)
        if (request['@type'] == 'getUser') clientId,
    ];
    expect(lookups, [101], reason: 'the bubble account serves the lookup');
    expect(
      lookups,
      isNot(contains(100)),
      reason: 'the foreground account must not answer for another account',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('without a pinned account the active client answers', (
    tester,
  ) async {
    // Surfaces that do not carry an account keep the legacy behaviour.
    await pumpCard(tester);
    final lookups = [
      for (final (clientId, request) in queries)
        if (request['@type'] == 'getUser') clientId,
    ];
    expect(lookups, [100]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
