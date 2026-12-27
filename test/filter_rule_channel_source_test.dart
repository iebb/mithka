import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/filter_rule_channel_source.dart';
import 'package:mithka/tdlib/td_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  group('parseCatalog', () {
    test('parses a 15-pack catalog and keeps every field', () {
      // Mirrors the live #filtersv1 layout: 7 broad packs (file 55-61) then
      // 8 targeted recommended packs (file 62-69).
      final packs = <Map<String, dynamic>>[
        for (var i = 0; i < 15; i++)
          {
            'id': 'pack-$i',
            'name': 'Pack $i',
            'edition': i < 7 ? 'broad' : 'targeted',
            'risk': i < 7 ? 'mid' : 'low',
            'count': 10 + i,
            'recommended': i >= 7,
            'file': 55 + i,
            'size': 1000 + i,
          },
      ];
      final body = '#filtersv1\n${jsonEncode({'version': 1, 'packs': packs})}';
      final parsed = FilterRuleChannelSource.parseCatalog(body);
      expect(parsed, isNotNull);
      expect(parsed!.packs.length, 15);
      expect(parsed.packs.where((p) => p.isTargeted).length, 8);
      expect(parsed.packs.where((p) => !p.isTargeted).length, 7);
      // size/file addresses survive the parse for every row.
      for (var i = 0; i < 15; i++) {
        expect(parsed.packs[i].id, 'pack-$i');
        expect(parsed.packs[i].channelMessageId, 55 + i);
        expect(parsed.packs[i].sizeBytes, 1000 + i);
        expect(parsed.packs[i].count, 10 + i);
        expect(parsed.packs[i].recommended, i >= 7);
      }
      expect(parsed.combined, isNull);
    });

    test('parses the optional combined field of a version-4 catalog', () {
      const body =
          '#filtersv1\n{"version":4,"updated":1700000000,"packs":['
          '{"id":"p1","name":"One","edition":"targeted","risk":"低",'
          '"riskCode":"low","count":2,"recommended":true,"file":64,"size":20},'
          '{"id":"p2","name":"Two","edition":"broad","risk":"中",'
          '"riskCode":"medium","count":1,"recommended":false,"file":65,"size":20}'
          '],"combined":{"file":700,"size":1234,"count":3}}';
      final parsed = FilterRuleChannelSource.parseCatalog(body);
      expect(parsed, isNotNull);
      expect(parsed!.packs.length, 2);
      expect(parsed.combined, isNotNull);
      expect(parsed.combined!.file, 700);
      expect(parsed.combined!.size, 1234);
      expect(parsed.combined!.count, 3);
    });

    test('rejects a malformed combined field and falls back to packs only', () {
      const body =
          '#filtersv1\n{"version":4,"packs":[{"id":"p1","name":"One",'
          '"edition":"targeted","risk":"低","count":1,"recommended":true,'
          '"file":64,"size":20}],"combined":{"file":-1}}';
      final parsed = FilterRuleChannelSource.parseCatalog(body);
      expect(parsed, isNotNull);
      expect(parsed!.packs.length, 1);
      expect(parsed.combined, isNull);
    });

    test('a real fixture row survives with its size and file id', () {
      const body =
          '#filtersv1\n{"version":1,"packs":[{"id":"targeted-vpn",'
          '"name":"机场类","edition":"targeted","risk":"低","count":33,'
          '"recommended":true,"file":64,"size":1521}]}';
      final catalog = FilterRuleChannelSource.parseCatalog(body);
      final pack = catalog!.packs.single;
      expect(pack.id, 'targeted-vpn');
      expect(pack.name, '机场类');
      expect(pack.edition, 'targeted');
      expect(pack.isTargeted, isTrue);
      expect(pack.risk, '低');
      expect(pack.count, 33);
      expect(pack.recommended, isTrue);
      expect(pack.channelMessageId, 64);
      expect(pack.sizeBytes, 1521);
    });

    test('rejects a body without the tag or json', () {
      expect(FilterRuleChannelSource.parseCatalog('hello'), isNull);
      expect(
        FilterRuleChannelSource.parseCatalog('#filtersv1 no braces'),
        isNull,
      );
    });

    test('rejects packs without a usable file id', () {
      const body = '#filtersv1 {"packs":[{"id":"x","name":"X","file":0}]}';
      expect(FilterRuleChannelSource.parseCatalog(body), isNull);
    });
  });

  group('toTdlibMessageId', () {
    test('shifts the server message id left by 20', () {
      expect(FilterRuleChannelSource.toTdlibMessageId(64), 64 << 20);
      expect(FilterRuleChannelSource.toTdlibMessageId(55), 55 << 20);
      expect(FilterRuleChannelSource.toTdlibMessageId(70), 70 << 20);
    });
  });

  group('fetchCatalog', () {
    test(
      'resolves the channel, searches the tag and stamps the chat id',
      () async {
        final calls = <Map<String, dynamic>>[];
        final source = FilterRuleChannelSource(
          client: _ScriptedTdClient((request) async {
            calls.add(Map<String, dynamic>.from(request));
            switch (request['@type']) {
              case 'searchPublicChat':
                return {
                  '@type': 'chat',
                  'id': '-3778471221',
                  'type': {'@type': 'chatTypeSupergroup'},
                };
              case 'searchChatMessages':
                if (request['query'] != '#filtersv1' ||
                    request['chat_id'] != -3778471221) {
                  return {'@type': 'messages', 'messages': []};
                }
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 70 << 20,
                      'content': {
                        '@type': 'messageText',
                        'text': {
                          '@type': 'formattedText',
                          'text':
                              '#filtersv1 {"packs":[{"id":"targeted-vpn",'
                              '"name":"机场类","edition":"targeted","risk":"低",'
                              '"count":33,"recommended":true,"file":64,'
                              '"size":1521}]}',
                        },
                      },
                    },
                  ],
                };
            }
            return {'@type': 'ok'};
          }),
        );
        final catalog = await source.fetchCatalog();
        expect(catalog, isNotNull);
        expect(catalog!.packs.single.id, 'targeted-vpn');
        expect(catalog.packs.single.chatId, -3778471221);
        expect(catalog.packs.single.channelMessageId, 64);
        expect(
          catalog.packs.single.sizeBytes,
          1521,
          reason: 'the size must survive the chat-id stamp',
        );
        expect(catalog.combined, isNull);
        expect(
          calls.map((c) => c['@type']),
          containsAll(['searchPublicChat', 'searchChatMessages']),
        );
      },
    );

    test('returns null when no account client is active', () async {
      final inactive = FilterRuleChannelSource(client: _NoClientTdClient());
      expect(await inactive.fetchCatalog(), isNull);
    });
  });

  group('downloadPack', () {
    test(
      'walks message → document → downloadFile and copies to dest',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp('filter_rule');
        addTearDown(() => tmpDir.delete(recursive: true));
        final fakeTdPath = '${tmpDir.path}/td-cache.txt';
        File(fakeTdPath).writeAsStringSync('re:vpn\nre:casino\n', flush: true);
        final destPath = '${tmpDir.path}/dest.txt';
        final expectedBytes = File(fakeTdPath).lengthSync();

        final source = FilterRuleChannelSource(
          client: _ScriptedTdClient((request) async {
            switch (request['@type']) {
              case 'getMessages':
                final ids = request['message_ids'] as List?;
                if (ids == null || ids.length != 1 || ids[0] != (64 << 20)) {
                  return {'@type': 'messages', 'messages': []};
                }
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'text/plain',
                          // The download file sits one level deeper:
                          // document.document is the `file` with id/size.
                          'document': {
                            '@type': 'file',
                            'id': 8888,
                            'expected_size': expectedBytes,
                          },
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                // file_id must arrive as a STRING; synchronous must be false.
                if (request['file_id'] != '8888' ||
                    request['synchronous'] != false) {
                  return {'@type': 'error', 'code': 400, 'message': 'bad'};
                }
                return {
                  '@type': 'file',
                  'id': 8888,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_completed': false,
                  },
                };
              case 'getFile':
                return {
                  '@type': 'file',
                  'id': 8888,
                  'size': expectedBytes,
                  'local': {
                    '@type': 'localFile',
                    'path': fakeTdPath,
                    'is_downloading_completed': true,
                    'downloaded_prefix_size': expectedBytes,
                  },
                };
            }
            return {'@type': 'ok'};
          }),
        );

        final bytes = await source.downloadPack(
          chatId: -1,
          messageId: 64,
          destPath: destPath,
        );
        expect(bytes, expectedBytes);
        expect(File(destPath).readAsStringSync(), 're:vpn\nre:casino\n');
      },
    );

    test(
      'rejects a non-text document and bails on a downloadFile error',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp('filter_rule_bad');
        addTearDown(() => tmpDir.delete(recursive: true));
        final seenMethods = <String>[];
        final source = FilterRuleChannelSource(
          retryDelay: (_) => Duration.zero,
          client: _ScriptedTdClient((request) async {
            seenMethods.add(request['@type'] as String);
            switch (request['@type']) {
              case 'getMessages':
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'font/ttf',
                          'document': {'@type': 'file', 'id': 8888},
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                return {'@type': 'error', 'code': 400, 'message': 'stop'};
            }
            return {'@type': 'ok'};
          }),
        );
        // A font document where a text rule file should be: refused.
        expect(
          await source.downloadPack(
            chatId: -1,
            messageId: 64,
            destPath: '${tmpDir.path}/bad.txt',
          ),
          isNull,
        );
        expect(File('${tmpDir.path}/bad.txt').existsSync(), isFalse);
        // The fetch uses getMessages (a real TDLib method), never getChatMessages.
        expect(seenMethods.first, 'getMessages');
        expect(seenMethods, isNot(contains('getChatMessages')));
      },
    );

    test(
      'a transient getFile error mid-download does not fail the pack',
      () async {
        // Regression (report A): one network blip during the poll window
        // used to abort the whole download through the outer catch. The
        // blips outnumber the retry budget, so only poll-loop tolerance
        // (not the attempt retry) can carry this download through.
        final tmpDir = await Directory.systemTemp.createTemp(
          'filter_rule_blip',
        );
        addTearDown(() => tmpDir.delete(recursive: true));
        final fakeTdPath = '${tmpDir.path}/td-cache.txt';
        File(fakeTdPath).writeAsStringSync('re:vpn\nre:casino\n', flush: true);
        final destPath = '${tmpDir.path}/dest.txt';
        final expectedBytes = File(fakeTdPath).lengthSync();
        const transientPollFailures = 3;
        var polls = 0;
        final source = FilterRuleChannelSource(
          retryDelay: (_) => Duration.zero,
          client: _ScriptedTdClient((request) async {
            switch (request['@type']) {
              case 'getMessages':
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'text/plain',
                          'document': {
                            '@type': 'file',
                            'id': 8888,
                            'expected_size': expectedBytes,
                          },
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                return {
                  '@type': 'file',
                  'id': 8888,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_completed': false,
                  },
                };
              case 'getFile':
                polls++;
                if (polls <= transientPollFailures) {
                  // The first polls die mid-transfer (real TDLib surfaces
                  // this as a thrown TdError, not an error map).
                  throw TdError({
                    '@type': 'error',
                    'code': 400,
                    'message': 'NETWORK_BLIP',
                  });
                }
                return {
                  '@type': 'file',
                  'id': 8888,
                  'size': expectedBytes,
                  'local': {
                    '@type': 'localFile',
                    'path': fakeTdPath,
                    'is_downloading_completed': true,
                    'downloaded_prefix_size': expectedBytes,
                  },
                };
            }
            return {'@type': 'ok'};
          }),
        );

        final bytes = await source.downloadPack(
          chatId: -1,
          messageId: 64,
          destPath: destPath,
        );
        expect(bytes, expectedBytes);
        expect(
          polls,
          transientPollFailures + 1,
          reason: 'the failed polls are tolerated, not fatal',
        );
        expect(File(destPath).readAsStringSync(), 're:vpn\nre:casino\n');
      },
    );

    test(
      'a permanently failing document retries a bounded number of times',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp(
          'filter_rule_perm',
        );
        addTearDown(() => tmpDir.delete(recursive: true));
        var getMessagesCalls = 0;
        var downloadFileCalls = 0;
        final source = FilterRuleChannelSource(
          retryDelay: (_) => Duration.zero,
          client: _ScriptedTdClient((request) async {
            switch (request['@type']) {
              case 'getMessages':
                getMessagesCalls++;
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'text/plain',
                          'document': {'@type': 'file', 'id': 8888},
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                downloadFileCalls++;
                throw TdError({
                  '@type': 'error',
                  'code': 400,
                  'message': 'PERMANENT',
                });
            }
            return {'@type': 'ok'};
          }),
        );
        expect(
          await source.downloadPack(
            chatId: -1,
            messageId: 64,
            destPath: '${tmpDir.path}/never.txt',
          ),
          isNull,
        );
        expect(
          getMessagesCalls,
          FilterRuleChannelSource.maxDownloadAttempts,
          reason:
              'every retry re-runs getMessages so an expired file '
              'reference is refreshed',
        );
        expect(downloadFileCalls, FilterRuleChannelSource.maxDownloadAttempts);
        expect(File('${tmpDir.path}/never.txt').existsSync(), isFalse);
      },
    );

    test(
      'a successful download releases the per-account TDLib cache copy',
      () async {
        // Regression (report B): the TDLib cache copy used to be left behind
        // after the app-global copy landed.
        final tmpDir = await Directory.systemTemp.createTemp('filter_rule_del');
        addTearDown(() => tmpDir.delete(recursive: true));
        final fakeTdPath = '${tmpDir.path}/td-cache.txt';
        File(fakeTdPath).writeAsStringSync('re:vpn\n', flush: true);
        final destPath = '${tmpDir.path}/dest.txt';
        final expectedBytes = File(fakeTdPath).lengthSync();
        final requests = <Map<String, dynamic>>[];
        final source = FilterRuleChannelSource(
          retryDelay: (_) => Duration.zero,
          client: _ScriptedTdClient((request) async {
            requests.add(Map<String, dynamic>.from(request));
            switch (request['@type']) {
              case 'getMessages':
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'text/plain',
                          'document': {
                            '@type': 'file',
                            'id': 8888,
                            'expected_size': expectedBytes,
                          },
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                return {
                  '@type': 'file',
                  'id': 8888,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_completed': false,
                  },
                };
              case 'getFile':
                return {
                  '@type': 'file',
                  'id': 8888,
                  'size': expectedBytes,
                  'local': {
                    '@type': 'localFile',
                    'path': fakeTdPath,
                    'is_downloading_completed': true,
                    'downloaded_prefix_size': expectedBytes,
                  },
                };
              case 'deleteFile':
                return {'@type': 'ok'};
            }
            return {'@type': 'ok'};
          }),
        );

        final bytes = await source.downloadPack(
          chatId: -1,
          messageId: 64,
          destPath: destPath,
        );
        expect(bytes, expectedBytes);
        final deletes = requests
            .where((r) => r['@type'] == 'deleteFile')
            .toList();
        expect(deletes, hasLength(1));
        expect(
          deletes.single['file_id'],
          8888,
          reason:
              'deleteFile carries the int file id, not the string '
              'encoded int64 form downloadFile/getFile use',
        );
      },
    );

    test('a deleteFile failure does not fail the download', () async {
      final tmpDir = await Directory.systemTemp.createTemp('filter_rule_df');
      addTearDown(() => tmpDir.delete(recursive: true));
      final fakeTdPath = '${tmpDir.path}/td-cache.txt';
      File(fakeTdPath).writeAsStringSync('re:vpn\n', flush: true);
      final destPath = '${tmpDir.path}/dest.txt';
      final expectedBytes = File(fakeTdPath).lengthSync();
      final source = FilterRuleChannelSource(
        retryDelay: (_) => Duration.zero,
        client: _ScriptedTdClient((request) async {
          switch (request['@type']) {
            case 'getMessages':
              return {
                '@type': 'messages',
                'messages': [
                  {
                    '@type': 'message',
                    'id': 64 << 20,
                    'content': {
                      '@type': 'messageDocument',
                      'document': {
                        '@type': 'document',
                        'mime_type': 'text/plain',
                        'document': {
                          '@type': 'file',
                          'id': 8888,
                          'expected_size': expectedBytes,
                        },
                      },
                    },
                  },
                ],
              };
            case 'downloadFile':
              return {
                '@type': 'file',
                'id': 8888,
                'local': {
                  '@type': 'localFile',
                  'path': '',
                  'is_downloading_completed': false,
                },
              };
            case 'getFile':
              return {
                '@type': 'file',
                'id': 8888,
                'size': expectedBytes,
                'local': {
                  '@type': 'localFile',
                  'path': fakeTdPath,
                  'is_downloading_completed': true,
                  'downloaded_prefix_size': expectedBytes,
                },
              };
            case 'deleteFile':
              // The global copy already landed; reclaiming the TDLib
              // cache entry is best-effort and must not fail the pack.
              throw TdError({
                '@type': 'error',
                'code': 400,
                'message': 'FILE_BUSY',
              });
          }
          return {'@type': 'ok'};
        }),
      );

      final bytes = await source.downloadPack(
        chatId: -1,
        messageId: 64,
        destPath: destPath,
      );
      expect(bytes, expectedBytes);
      expect(File(destPath).readAsStringSync(), 're:vpn\n');
    });

    test('deleteFile is skipped when the file is still being downloaded by '
        'someone else (a concurrent user download from the chat view must not '
        'be cancelled)', () async {
      // Regression (report 8): TDLib deleteFile cancels active transfers
      // of the same file. The reader can be manually downloading the SAME
      // document through the metadata channel chat while our pack batch
      // runs; our automatic download finishing first must not kill their
      // transfer. The rule: our own completed copy releases the cache
      // ONLY when nobody else is mid-transfer — otherwise skip the
      // cleanup entirely (the next automatic download cleans it).
      final tmpDir = await Directory.systemTemp.createTemp('filter_rule_busy');
      addTearDown(() => tmpDir.delete(recursive: true));
      final fakeTdPath = '${tmpDir.path}/td-cache.txt';
      const body = 're:vpn\nre:casino\n';
      File(fakeTdPath).writeAsStringSync(body, flush: true);
      final destPath = '${tmpDir.path}/dest.txt';
      const expectedBytes = body.length;
      final requests = <Map<String, dynamic>>[];
      final source = FilterRuleChannelSource(
        retryDelay: (_) => Duration.zero,
        client: _ScriptedTdClient((request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getMessages':
              return {
                '@type': 'messages',
                'messages': [
                  {
                    '@type': 'message',
                    'id': 64 << 20,
                    'content': {
                      '@type': 'messageDocument',
                      'document': {
                        '@type': 'document',
                        'mime_type': 'text/plain',
                        'document': {
                          '@type': 'file',
                          'id': 8888,
                          'expected_size': expectedBytes,
                        },
                      },
                    },
                  },
                ],
              };
            case 'downloadFile':
              return {
                '@type': 'file',
                'id': 8888,
                'local': {
                  '@type': 'localFile',
                  'path': '',
                  'is_downloading_completed': false,
                },
              };
            case 'getFile':
              // Our copy landed, but the user's own download of the same
              // file is still in flight: completed AND active at once.
              return {
                '@type': 'file',
                'id': 8888,
                'size': expectedBytes,
                'local': {
                  '@type': 'localFile',
                  'path': fakeTdPath,
                  'is_downloading_active': true,
                  'is_downloading_completed': true,
                  'downloaded_prefix_size': expectedBytes,
                },
              };
          }
          return {'@type': 'ok'};
        }),
      );

      final bytes = await source.downloadPack(
        chatId: -1,
        messageId: 64,
        destPath: destPath,
      );
      expect(
        bytes,
        expectedBytes,
        reason: 'the global copy lands regardless of the cache cleanup',
      );
      expect(File(destPath).readAsStringSync(), body);
      expect(
        requests.where((r) => r['@type'] == 'deleteFile'),
        isEmpty,
        reason:
            'deleteFile would cancel the reader\'s in-flight manual '
            'download of the same document',
      );
    });

    test(
      'a full prefix that never completes fails bounded, progress stays '
      'below 1.0',
      timeout: const Timeout(Duration(minutes: 2)),
      () async {
        // Regression (report C): downloaded_prefix_size reached the total
        // while is_downloading_completed stayed false and no local file
        // ever appeared. The poll loop used to spin the full 9-minute
        // budget reporting 1.0 — a frozen FULL ring at ~1/3 of the batch.
        // Now the attempt fails after doneCheckLimit polls and the bounded
        // retry logic takes over. The 2s poll interval is real time, so the
        // test carries an expanded timeout to cover 15 polls (5 per attempt
        // × 3 attempts) — still far below the 9-minute budget it replaces.
        final tmpDir = await Directory.systemTemp.createTemp(
          'filter_rule_stuck_full',
        );
        addTearDown(() => tmpDir.delete(recursive: true));
        const total = 100;
        var polls = 0;
        final progress = <double>[];
        final source = FilterRuleChannelSource(
          retryDelay: (_) => Duration.zero,
          client: _ScriptedTdClient((request) async {
            switch (request['@type']) {
              case 'getMessages':
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'text/plain',
                          'document': {
                            '@type': 'file',
                            'id': 8888,
                            'expected_size': total,
                          },
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                return {
                  '@type': 'file',
                  'id': 8888,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_completed': false,
                  },
                };
              case 'getFile':
                polls++;
                // The stuck shape: full prefix, completed stays false,
                // and the local path never materializes.
                return {
                  '@type': 'file',
                  'id': 8888,
                  'size': total,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_active': true,
                    'is_downloading_completed': false,
                    'downloaded_prefix_size': total,
                  },
                };
            }
            return {'@type': 'ok'};
          }),
        );

        final watch = Stopwatch()..start();
        final bytes = await source.downloadPack(
          chatId: -1,
          messageId: 64,
          destPath: '${tmpDir.path}/never.txt',
          onProgress: progress.add,
        );
        watch.stop();
        expect(bytes, isNull);
        // Bounded, not the 9-minute budget: every attempt costs at most
        // doneCheckLimit polls, and the three attempts share the budget.
        expect(
          polls,
          FilterRuleChannelSource.doneCheckLimit *
              FilterRuleChannelSource.maxDownloadAttempts,
          reason: 'each attempt bails after doneCheckLimit full-prefix polls',
        );
        expect(watch.elapsed, lessThan(const Duration(minutes: 1)));
        // The pack never reports a full circle from byte progress alone.
        expect(
          progress,
          everyElement(lessThan(1.0)),
          reason:
              'byte progress must stay capped below 1.0 until the copy '
              'lands',
        );
        expect(progress, isNotEmpty);
        expect(File('${tmpDir.path}/never.txt').existsSync(), isFalse);
      },
    );

    test(
      'a transfer that is neither active nor completed fails early',
      timeout: const Timeout(Duration(minutes: 2)),
      () async {
        // Regression (report C, second shape): the download died
        // server-side — is_downloading_active and is_downloading_completed
        // both stay false. Waiting out the poll budget only freezes the
        // ring; a few confirming polls are enough to fail the attempt. The
        // 2s poll interval is real time, so the expanded timeout covers the
        // 9 dead polls (3 per attempt × 3 attempts) — still far below the
        // 9-minute budget.
        final tmpDir = await Directory.systemTemp.createTemp(
          'filter_rule_dead',
        );
        addTearDown(() => tmpDir.delete(recursive: true));
        const total = 100;
        var polls = 0;
        final progress = <double>[];
        final source = FilterRuleChannelSource(
          retryDelay: (_) => Duration.zero,
          client: _ScriptedTdClient((request) async {
            switch (request['@type']) {
              case 'getMessages':
                return {
                  '@type': 'messages',
                  'messages': [
                    {
                      '@type': 'message',
                      'id': 64 << 20,
                      'content': {
                        '@type': 'messageDocument',
                        'document': {
                          '@type': 'document',
                          'mime_type': 'text/plain',
                          'document': {
                            '@type': 'file',
                            'id': 8888,
                            'expected_size': total,
                          },
                        },
                      },
                    },
                  ],
                };
              case 'downloadFile':
                return {
                  '@type': 'file',
                  'id': 8888,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_completed': false,
                  },
                };
              case 'getFile':
                polls++;
                // The dead shape: no activity, no completion, no bytes.
                return {
                  '@type': 'file',
                  'id': 8888,
                  'size': total,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_active': false,
                    'is_downloading_completed': false,
                    'downloaded_prefix_size': 0,
                  },
                };
            }
            return {'@type': 'ok'};
          }),
        );

        final bytes = await source.downloadPack(
          chatId: -1,
          messageId: 64,
          destPath: '${tmpDir.path}/dead.txt',
          onProgress: progress.add,
        );
        expect(bytes, isNull);
        expect(
          polls,
          FilterRuleChannelSource.inactivePollLimit *
              FilterRuleChannelSource.maxDownloadAttempts,
          reason: 'each attempt bails after inactivePollLimit dead polls',
        );
        // No prefix bytes ever arrived: the only reported values are the
        // zero fills, and every one stays below 1.0.
        expect(progress, everyElement(lessThan(1.0)));
        expect(progress.where((p) => p > 0), isEmpty);
        expect(File('${tmpDir.path}/dead.txt').existsSync(), isFalse);
      },
    );

    test('a file that lands one poll late still completes the pack', () async {
      // The bail-early re-check must tolerate TDLib landing the local
      // path a poll or two after the completed flag flips — a real device
      // regularly answers done=true before the path exists.
      final tmpDir = await Directory.systemTemp.createTemp('filter_rule_late');
      addTearDown(() => tmpDir.delete(recursive: true));
      final fakeTdPath = '${tmpDir.path}/td-cache.txt';
      const body = 're:vpn\nre:casino\n';
      final destPath = '${tmpDir.path}/dest.txt';
      const expectedBytes = body.length;
      var polls = 0;
      var progressPeak = 0.0;
      final source = FilterRuleChannelSource(
        client: _ScriptedTdClient((request) async {
          switch (request['@type']) {
            case 'getMessages':
              return {
                '@type': 'messages',
                'messages': [
                  {
                    '@type': 'message',
                    'id': 64 << 20,
                    'content': {
                      '@type': 'messageDocument',
                      'document': {
                        '@type': 'document',
                        'mime_type': 'text/plain',
                        'document': {
                          '@type': 'file',
                          'id': 8888,
                          'expected_size': expectedBytes,
                        },
                      },
                    },
                  },
                ],
              };
            case 'downloadFile':
              return {
                '@type': 'file',
                'id': 8888,
                'local': {
                  '@type': 'localFile',
                  'path': '',
                  'is_downloading_completed': false,
                },
              };
            case 'getFile':
              polls++;
              if (polls == 1) {
                // Transfer complete but the local path is not there yet.
                return {
                  '@type': 'file',
                  'id': 8888,
                  'size': expectedBytes,
                  'local': {
                    '@type': 'localFile',
                    'path': '',
                    'is_downloading_active': false,
                    'is_downloading_completed': true,
                    'downloaded_prefix_size': expectedBytes,
                  },
                };
              }
              File(fakeTdPath).writeAsStringSync(body, flush: true);
              return {
                '@type': 'file',
                'id': 8888,
                'size': expectedBytes,
                'local': {
                  '@type': 'localFile',
                  'path': fakeTdPath,
                  'is_downloading_active': false,
                  'is_downloading_completed': true,
                  'downloaded_prefix_size': expectedBytes,
                },
              };
          }
          return {'@type': 'ok'};
        }),
      );

      final bytes = await source.downloadPack(
        chatId: -1,
        messageId: 64,
        destPath: destPath,
        onProgress: (p) => progressPeak = p > progressPeak ? p : progressPeak,
      );
      expect(bytes, expectedBytes);
      expect(polls, 2, reason: 'the path landed on the second poll');
      // 1.0 is reported ONLY by the completing poll. Before that the
      // byte fraction stays capped below 1.0 even at a full prefix.
      expect(progressPeak, 1.0);
      expect(File(destPath).readAsStringSync(), body);
    });

    test('a normal download reports 1.0 only at completion', () async {
      final tmpDir = await Directory.systemTemp.createTemp(
        'filter_rule_normal',
      );
      addTearDown(() => tmpDir.delete(recursive: true));
      final fakeTdPath = '${tmpDir.path}/td-cache.txt';
      const body = 're:vpn\nre:casino\nre:bet\n';
      File(fakeTdPath).writeAsStringSync(body, flush: true);
      final destPath = '${tmpDir.path}/dest.txt';
      const total = body.length;
      var polls = 0;
      final progress = <double>[];
      final source = FilterRuleChannelSource(
        client: _ScriptedTdClient((request) async {
          switch (request['@type']) {
            case 'getMessages':
              return {
                '@type': 'messages',
                'messages': [
                  {
                    '@type': 'message',
                    'id': 64 << 20,
                    'content': {
                      '@type': 'messageDocument',
                      'document': {
                        '@type': 'document',
                        'mime_type': 'text/plain',
                        'document': {
                          '@type': 'file',
                          'id': 8888,
                          'expected_size': total,
                        },
                      },
                    },
                  },
                ],
              };
            case 'downloadFile':
              return {
                '@type': 'file',
                'id': 8888,
                'local': {
                  '@type': 'localFile',
                  'path': '',
                  'is_downloading_completed': false,
                },
              };
            case 'getFile':
              polls++;
              final fraction = switch (polls) {
                1 => 0.0,
                2 => 0.5,
                _ => 1.0,
              };
              final done = fraction >= 1.0;
              return {
                '@type': 'file',
                'id': 8888,
                'size': total,
                'local': {
                  '@type': 'localFile',
                  'path': done ? fakeTdPath : '',
                  'is_downloading_active': !done,
                  'is_downloading_completed': done,
                  'downloaded_prefix_size': (total * fraction).round(),
                },
              };
          }
          return {'@type': 'ok'};
        }),
      );

      final bytes = await source.downloadPack(
        chatId: -1,
        messageId: 64,
        destPath: destPath,
        onProgress: progress.add,
      );
      expect(bytes, total);
      // Monotonic fill; 1.0 appears exactly once — on the completing poll.
      final monotonic = <double>[];
      for (final value in progress) {
        monotonic.add(value);
      }
      for (var i = 1; i < monotonic.length; i++) {
        expect(
          monotonic[i],
          greaterThanOrEqualTo(monotonic[i - 1]),
          reason: 'progress must never regress within a pack',
        );
      }
      expect(progress.where((p) => p == 1.0), hasLength(1));
      expect(progress.last, 1.0);
      // The in-flight polls stay capped below 1.0 even at a half-full
      // prefix — the cap only matters at the boundary, but the completing
      // poll itself is the sole full report.
      expect(
        progress.sublist(0, progress.length - 1),
        everyElement(lessThan(1.0)),
      );
      expect(File(destPath).readAsStringSync(), body);
    });
  });
}

typedef _Handler =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

class _ScriptedTdClient implements TdClient {
  _ScriptedTdClient(this.handler);

  final _Handler handler;

  @override
  int get activeClientId => 1;

  @override
  bool get hasActiveClient => true;

  @override
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request, {
    Duration timeout = TdClient.defaultQueryTimeout,
  }) => handler(request);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoClientTdClient implements TdClient {
  @override
  bool get hasActiveClient => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
