import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/ai_translation/ai_endpoint_style.dart';
import 'package:mithka/settings/ai_translation/ai_http_client.dart';
import 'package:mithka/settings/ai_translation/ai_settings_controller.dart';
import 'package:mithka/settings/ai_translation/apple_pcc_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('AiSettingsController', () {
    test('defaults off and reports unavailable PCC as unconfigured', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final controller = AiSettingsController(
        preferences,
        pccApi: _pccApi(available: false),
        secureRead: (_) async => null,
        secureWrite: (_, _) async {},
      );

      expect(controller.initialized, isFalse);
      expect(controller.enabled, isFalse);
      expect(controller.showComposerAiButton, isFalse);
      expect(controller.provider, AiProviderMode.applePcc);

      await controller.initialize();

      expect(controller.initialized, isTrue);
      expect(controller.enabled, isFalse);
      expect(controller.showComposerAiButton, isFalse);
      expect(
        preferences.getBool(AiSettingsController.enabledPreferenceKey),
        AiSettingsController.defaultUnreadSummaryEnabled,
      );
      expect(controller.endpoint, isEmpty);
      expect(controller.model, isEmpty);
      expect(controller.apiKey, isEmpty);
      expect(controller.pccCapabilities?.available, isFalse);
      expect(controller.isConfiguredForCurrentProvider, isFalse);
      expect(controller.modelCandidates, hasLength(2));
      expect(
        controller.modelCandidatesForFeature(AiFeature.translation),
        hasLength(3),
      );
      expect(
        controller.modelCandidatesForFeature(AiFeature.summary),
        hasLength(3),
      );
      expect(
        controller.modelCandidatesForFeature(AiFeature.reply),
        hasLength(3),
      );
      expect(
        controller.translationModelCandidate.kind,
        AiModelCandidateKind.applePcc,
      );
      expect(
        controller.summaryModelCandidate.kind,
        AiModelCandidateKind.applePcc,
      );
      expect(
        controller.replyModelCandidate.kind,
        AiModelCandidateKind.telegramCocoon,
      );
      expect(controller.isConfiguredForFeature(AiFeature.reply), isTrue);
    });

    for (final storedChoice in [false, true]) {
      test('preserves explicit unread summary choice: $storedChoice', () async {
        SharedPreferences.setMockInitialValues({
          AiSettingsController.enabledPreferenceKey: storedChoice,
        });
        final preferences = await SharedPreferences.getInstance();
        final controller = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: true),
          secureRead: (_) async => null,
          secureWrite: (_, _) async {},
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        expect(controller.enabled, storedChoice);
        expect(
          preferences.getBool(AiSettingsController.enabledPreferenceKey),
          storedChoice,
        );
      });
    }

    test(
      'keeps the composer AI Reply button off until it is switched on',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        AiSettingsController newController() => AiSettingsController(
          preferences,
          pccApi: _pccApi(available: false),
          secureRead: (_) async => null,
          secureWrite: (_, _) async {},
        );
        final controller = newController();
        await controller.initialize();

        expect(controller.showComposerAiButton, isFalse);
        expect(
          preferences.getBool(
            AiSettingsController.showComposerAiButtonPreferenceKey,
          ),
          isNull,
        );

        await controller.setShowComposerAiButton(true);
        expect(controller.showComposerAiButton, isTrue);
        expect(
          preferences.getBool(
            AiSettingsController.showComposerAiButtonPreferenceKey,
          ),
          isTrue,
        );

        final restored = newController();
        await restored.initialize();
        expect(restored.showComposerAiButton, isTrue);

        await restored.setShowComposerAiButton(false);
        expect(restored.showComposerAiButton, isFalse);
        expect(
          preferences.getBool(
            AiSettingsController.showComposerAiButtonPreferenceKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'persists ordinary values but keeps API key in secure storage',
      () async {
        const secret = 'sk-private-test-value';
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final secureValues = <String, String>{};
        final controller = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: true),
          secureRead: (key) async => secureValues[key],
          secureWrite: (key, value) async {
            if (value == null) {
              secureValues.remove(key);
            } else {
              secureValues[key] = value;
            }
          },
        );
        await controller.initialize();

        await controller.setEnabled(true);
        await controller.setProvider(AiProviderMode.openAiCompatible);
        final provider = await controller.saveServerProvider(
          name: 'Example AI',
          endpoint: ' https://ai.example.com/v1/chat/completions ',
          apiKey: ' $secret ',
        );
        await controller.saveModelProfile(
          providerId: provider.id,
          model: ' example-model ',
          contextWindowTokens: 131072,
          contextWindowDetected: true,
        );

        expect(controller.enabled, isTrue);
        expect(controller.provider, AiProviderMode.openAiCompatible);
        expect(
          controller.endpoint,
          'https://ai.example.com/v1/chat/completions',
        );
        expect(controller.model, 'example-model');
        expect(controller.apiKey, secret);
        expect(controller.activeServerProvider?.name, 'Example AI');
        expect(controller.activeModelProfile?.contextWindowTokens, 131072);
        expect(controller.activeModelProfile?.contextWindowDetected, isTrue);
        expect(controller.serverProviders, hasLength(1));
        expect(controller.modelProfiles, hasLength(1));
        expect(controller.isConfiguredForCurrentProvider, isTrue);
        expect(secureValues.values, contains(secret));
        expect(
          secureValues,
          isNot(contains(AiSettingsController.apiKeyStorageKey)),
        );
        expect(preferences.getKeys(), isNot(contains(secret)));
        for (final key in preferences.getKeys()) {
          expect('${preferences.get(key)}', isNot(contains(secret)));
        }

        final restored = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: false),
          secureRead: (key) async => secureValues[key],
          secureWrite: (_, _) async {},
        );
        await restored.initialize();
        expect(restored.enabled, isTrue);
        expect(restored.provider, AiProviderMode.openAiCompatible);
        expect(restored.model, 'example-model');
        expect(restored.apiKey, secret);
        expect(restored.activeModelProfile?.contextWindowDetected, isTrue);
        expect(restored.isConfiguredForCurrentProvider, isTrue);

        await controller.deleteServerProvider(provider.id);
        expect(controller.serverProviders, isEmpty);
        expect(controller.modelProfiles, isEmpty);
        expect(secureValues, isEmpty);
      },
    );

    test(
      'migrates the legacy endpoint and key into a secure profile',
      () async {
        const secret = 'legacy-secret';
        SharedPreferences.setMockInitialValues({
          AiSettingsController.providerPreferenceKey: 'open_ai_compatible',
          AiSettingsController.endpointPreferenceKey:
              'https://legacy.example/v1/chat/completions',
          AiSettingsController.modelPreferenceKey: 'legacy-model',
        });
        final secureValues = <String, String>{
          AiSettingsController.apiKeyStorageKey: secret,
        };
        final preferences = await SharedPreferences.getInstance();
        final controller = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: false),
          secureRead: (key) async => secureValues[key],
          secureWrite: (key, value) async {
            if (value == null) {
              secureValues.remove(key);
            } else {
              secureValues[key] = value;
            }
          },
        );

        await controller.initialize();

        expect(controller.serverProviders, hasLength(1));
        expect(controller.activeServerProvider?.id, 'legacy');
        expect(
          controller.activeModelProfile?.contextWindowTokens,
          AiModelProfile.defaultContextWindowTokens,
        );
        expect(controller.apiKey, secret);
        expect(
          secureValues,
          isNot(contains(AiSettingsController.apiKeyStorageKey)),
        );
        expect(secureValues.values, contains(secret));
        expect(
          preferences.getString(
            AiSettingsController.serverProvidersPreferenceKey,
          ),
          isNot(contains(secret)),
        );
      },
    );

    test(
      'saves and deletes a local loopback proxy without touching secure storage when API key is empty',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        var secureWriteCalls = 0;
        final controller = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: false),
          secureRead: (_) async => null,
          secureWrite: (_, _) async {
            secureWriteCalls++;
            throw StateError('Keychain unavailable');
          },
        );
        await controller.initialize();

        final provider = await controller.saveServerProvider(
          name: 'Magpie',
          endpoint: 'http://127.0.0.1:3425/v1/chat/completions',
          apiKey: '',
        );

        expect(secureWriteCalls, 0);
        expect(provider.name, 'Magpie');
        expect(provider.endpoint, 'http://127.0.0.1:3425/v1/chat/completions');
        expect(controller.serverProviders, hasLength(1));
        expect(controller.activeServerProvider?.id, provider.id);

        // Clearing or deleting when secure storage throws still succeeds.
        await controller.saveServerProvider(
          id: provider.id,
          name: 'Magpie Local',
          endpoint: 'http://127.0.0.1:3425/v1/chat/completions',
          apiKey: '',
        );
        expect(controller.activeServerProvider?.name, 'Magpie Local');

        await controller.deleteServerProvider(provider.id);
        expect(controller.serverProviders, isEmpty);
      },
    );

    test(
      'defaults bypassProxyForLocalNetworks on and persists turning it off',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final controller = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: false),
          secureRead: (_) async => null,
          secureWrite: (_, _) async {},
        );
        expect(controller.bypassProxyForLocalNetworks, isTrue);

        await controller.initialize();
        expect(controller.bypassProxyForLocalNetworks, isTrue);

        await controller.setBypassProxyForLocalNetworks(false);
        expect(controller.bypassProxyForLocalNetworks, isFalse);
        expect(
          preferences.getBool(
            AiSettingsController.bypassProxyForLocalNetworksPreferenceKey,
          ),
          isFalse,
        );

        final restored = AiSettingsController(
          preferences,
          pccApi: _pccApi(available: false),
          secureRead: (_) async => null,
          secureWrite: (_, _) async {},
        );
        expect(restored.bypassProxyForLocalNetworks, isFalse);
        await restored.initialize();
        expect(restored.bypassProxyForLocalNetworks, isFalse);
      },
    );
  });

  group('hosted AI endpoint validation and local-network proxy bypass', () {
    test('derives request and models URLs for custom base paths', () {
      final gateway = Uri.parse(
        'https://gateway.example.com/api/openai/chat/completions',
      );
      const style = AiEndpointStyle.openAiChatCompletions;
      expect(style.requestUriFor(gateway), gateway);
      expect(
        style.modelsUriFor(gateway).toString(),
        'https://gateway.example.com/api/openai/models',
      );
      expect(
        style
            .modelsUriFor(
              Uri.parse('https://api.example.com/v1/chat/completions'),
            )
            .toString(),
        'https://api.example.com/v1/models',
      );
      expect(
        AiEndpointStyle.inferFromEndpoint(
          'https://gateway.example.com/api/anthropic/messages',
        ),
        AiEndpointStyle.anthropicMessages,
      );
    });

    test('accepts HTTP endpoints on local and remote hosts', () {
      const validEndpoints = [
        'http://api.example.com/v1/chat/completions',
        'http://gateway.example.com/api/openai/chat/completions',
        'https://gateway.example.com/api/openai/chat/completions',
        'https://gateway.example.com/api/anthropic/messages',
        'http://127.0.0.1:3425/v1/chat/completions',
        'http://localhost:11434/v1/chat/completions',
        'http://[::1]:8080/v1/chat/completions',
        'http://proxy.localhost:3425/v1/responses',
        'http://192.168.1.10:11434/v1/chat/completions',
        'http://10.0.0.5:8080/v1/chat/completions',
        'http://172.16.0.2:8080/v1/chat/completions',
        'http://ollama.local:11434/v1/chat/completions',
        'http://[fd12:3456::1]:8080/v1/chat/completions',
      ];
      for (final endpoint in validEndpoints) {
        expect(
          AiSettingsController.isValidOpenAiCompatibleEndpoint(endpoint),
          isTrue,
          reason: endpoint,
        );
      }
      expect(isAiLoopbackHost('127.0.0.1'), isTrue);
      expect(isAiLoopbackHost('localhost'), isTrue);
      expect(isAiLoopbackHost('foo.localhost'), isTrue);
      expect(isAiLoopbackHost('::1'), isTrue);
      expect(isAiLoopbackHost('api.openai.com'), isFalse);
      expect(isAiLoopbackHost('192.168.1.10'), isFalse);

      expect(isLocalNetworkHost('127.0.0.1'), isTrue);
      expect(isLocalNetworkHost('localhost'), isTrue);
      expect(isLocalNetworkHost('foo.localhost'), isTrue);
      expect(isLocalNetworkHost('::1'), isTrue);
      expect(isLocalNetworkHost('10.0.0.1'), isTrue);
      expect(isLocalNetworkHost('172.16.0.1'), isTrue);
      expect(isLocalNetworkHost('172.31.255.254'), isTrue);
      expect(isLocalNetworkHost('192.168.1.10'), isTrue);
      expect(isLocalNetworkHost('169.254.1.1'), isTrue);
      expect(isLocalNetworkHost('100.64.0.1'), isTrue);
      expect(isLocalNetworkHost('100.127.255.254'), isTrue);
      expect(isLocalNetworkHost('fe80::1'), isTrue);
      expect(isLocalNetworkHost('[fe80::1%en0]'), isTrue);
      expect(isLocalNetworkHost('fc00::1'), isTrue);
      expect(isLocalNetworkHost('fd12:3456::1'), isTrue);
      expect(isLocalNetworkHost('::ffff:192.168.1.10'), isTrue);
      expect(isLocalNetworkHost('ollama.local'), isTrue);
      expect(isLocalNetworkHost('server.lan'), isTrue);
      expect(isLocalNetworkHost('nas.home.arpa'), isTrue);
      expect(isLocalNetworkHost('box.localdomain'), isTrue);
      expect(isLocalNetworkHost('llm.internal'), isTrue);

      expect(isLocalNetworkHost('api.openai.com'), isFalse);
      expect(isLocalNetworkHost('1.1.1.1'), isFalse);
      expect(isLocalNetworkHost('172.32.0.1'), isFalse);
      expect(isLocalNetworkHost('100.128.0.1'), isFalse);
      expect(isLocalNetworkHost('2001:4860:4860::8888'), isFalse);
    });

    test('bypasses environment proxy on local networks only when enabled', () {
      const env = {
        'http_proxy': 'http://proxy.example:8080',
        'https_proxy': 'http://proxy.example:8080',
      };
      final loopback = Uri.parse('http://127.0.0.1:3425/v1/chat/completions');
      final lanIp = Uri.parse('http://192.168.1.10:11434/v1/chat/completions');
      final mdns = Uri.parse('https://ollama.local/v1/chat/completions');
      final remote = Uri.parse('https://api.openai.com/v1/chat/completions');

      expect(findAiProxy(loopback, environment: env), 'DIRECT');
      expect(findAiProxy(lanIp, environment: env), 'DIRECT');
      expect(findAiProxy(mdns, environment: env), 'DIRECT');
      expect(findAiProxy(remote, environment: env), 'PROXY proxy.example:8080');

      expect(
        findAiProxy(
          loopback,
          bypassProxyForLocalNetworks: false,
          environment: env,
        ),
        'PROXY proxy.example:8080',
      );
      expect(
        findAiProxy(
          lanIp,
          bypassProxyForLocalNetworks: false,
          environment: env,
        ),
        'PROXY proxy.example:8080',
      );
      expect(
        findAiProxy(mdns, bypassProxyForLocalNetworks: false, environment: env),
        'PROXY proxy.example:8080',
      );
    });

    test('rejects non-HTTP, inexact, and credential-bearing URLs', () {
      const invalid = [
        '',
        'api.example.com/v1/chat/completions',
        'ftp://localhost/v1/chat/completions',
        'https://api.example.com/v1/chat/completions/',
        'https://api.example.com/v1/chat',
        'https://api.example.com/api/openai/completions',
        'https://api.example.com/v1/chat/completions?key=secret',
        'https://api.example.com/v1/chat/completions#fragment',
        'https://user:secret@api.example.com/v1/chat/completions',
      ];

      for (final endpoint in invalid) {
        expect(
          AiSettingsController.isValidOpenAiCompatibleEndpoint(endpoint),
          isFalse,
          reason: endpoint,
        );
      }
    });
  });
}

ApplePccApi _pccApi({required bool available}) => ApplePccApi(
  invokeMethod: (_, _) async => {
    'sdkAvailable': available,
    'available': available,
    'reason': available ? '' : 'unsupported',
    'contextSize': available ? 32768 : 0,
    'quotaLimitReached': false,
    'quotaApproachingLimit': false,
  },
);
