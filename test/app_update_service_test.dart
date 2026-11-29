import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/app_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('up to date when latest equals installed', () async {
    final harness = _Harness(
      body: _config(androidLatest: '1.0.1', iosLatest: '1.0.1'),
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.upToDate);
    expect(result.hasUpdate, isFalse);
    expect(harness.requests, hasLength(1));
  });

  test('reports an available update without force', () async {
    final harness = _Harness();

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.latest?.toString(), '1.0.2');
    expect(result.installed?.toString(), '1.0.1');
    expect(result.mandatory, isFalse);
  });

  test('marks updates below minimum_supported_version mandatory', () async {
    final harness = _Harness(body: _config(androidMin: '1.0.2'));

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isTrue);
  });

  test('force_update alone never restricts a supported version', () async {
    final harness = _Harness(
      body: _config(androidMin: '1.0.0', androidForce: true),
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
  });

  test('skips without a request when offline', () async {
    final harness = _Harness(online: false);

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.skipped);
    expect(result.reason, 'offline');
    expect(harness.requests, isEmpty);
  });

  test('fails gracefully on a non-200 backend response', () async {
    final harness = _Harness(statusCode: 500);

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.failed);
    expect(result.reason, 'http-status');
    expect(harness.requests, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppUpdateService.cacheKey), isNull);
  });

  test('reports a missing manifest as not-found', () async {
    final harness = _Harness(statusCode: 404);

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.failed);
    expect(result.reason, 'not-found');
  });

  test('distinguishes timeout and network failures', () async {
    final timeout = AppUpdateService(
      endpoint: 'https://example.com/update.json',
      platform: UpdatePlatform.android,
      client: MockClient((_) async => throw TimeoutException('slow')),
      installedVersionLoader: () async => '1.0.1',
      connectivityCheck: () async => true,
    );
    expect((await timeout.check()).reason, 'timeout');

    final network = AppUpdateService(
      endpoint: 'https://example.com/update.json',
      platform: UpdatePlatform.android,
      client: MockClient(
        (_) async => throw http.ClientException('network down'),
      ),
      installedVersionLoader: () async => '1.0.1',
      connectivityCheck: () async => true,
    );
    expect((await network.check()).reason, 'network');
  });

  test('fails gracefully on invalid JSON', () async {
    final harness = _Harness(rawBody: 'this is not json');

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.failed);
    expect(result.reason, 'invalid-response');
    expect(result.hasUpdate, isFalse);
  });

  test('fails gracefully on invalid version data', () async {
    final harness = _Harness(
      rawBody: jsonEncode({
        'android': {'latest_version': 'not-a-version'},
        'ios': {'latest_version': 'also-not-a-version'},
      }),
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.failed);
    expect(result.reason, 'invalid-response');
    expect(result.hasUpdate, isFalse);
  });

  test('skips invalid installed versions', () async {
    final harness = _Harness(installed: 'garbage');

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.skipped);
    expect(result.reason, 'invalid-installed-version');
    expect(harness.requests, isEmpty);
  });

  test('skips when the payload has no config for this platform', () async {
    final harness = _Harness(
      body: {
        'ios': {'latest_version': '1.0.2'},
      },
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.skipped);
    expect(result.reason, 'no-config-for-platform');
  });

  test('uses a fresh cache instead of hitting the network again', () async {
    final harness = _Harness();

    await harness.service.check();
    await harness.service.check();
    expect(harness.requests, hasLength(1));

    harness.now = harness.now.add(const Duration(hours: 7));
    await harness.service.check();
    expect(harness.requests, hasLength(2));
  });

  test('shares one request between concurrent checks', () async {
    final harness = _Harness(delay: const Duration(milliseconds: 20));

    final results = await Future.wait([
      harness.service.check(),
      harness.service.check(),
    ]);

    expect(harness.requests, hasLength(1));
    expect(
      results.every(
        (result) => result.status == UpdateCheckStatus.updateAvailable,
      ),
      isTrue,
    );
  });

  test('skips when checks are disabled, unconfigured or unsupported', () async {
    expect((await _Harness(enabled: false).service.check()).reason, 'disabled');
    expect(
      (await _Harness(endpoint: '').service.check()).reason,
      'not-configured',
    );
    expect(
      (await _Harness(platform: UpdatePlatform.other).service.check()).reason,
      'unsupported-platform',
    );
  });

  test('rejects a non-https endpoint', () async {
    final harness = _Harness(endpoint: 'http://example.com/update.json');

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.failed);
    expect(result.reason, 'invalid-endpoint');
    expect(harness.requests, isEmpty);
  });

  group('store URL resolution', () {
    test('normalises a valid Play Store URL', () {
      final harness = _Harness(platform: UpdatePlatform.android);
      final config = PlatformUpdateConfig.tryParse({
        'latest_version': '1.0.2',
        'store_url':
            'https://play.google.com/store/apps/details?id=app.securobox.vault&hl=en',
      })!;

      expect(
        harness.service.resolveStoreUri(config)!.toString(),
        'https://play.google.com/store/apps/details?id=app.securobox.vault',
      );
    });

    test('rejects a Play URL for another package or another host', () {
      final harness = _Harness(platform: UpdatePlatform.android);

      final wrongApp = PlatformUpdateConfig.tryParse({
        'latest_version': '1.0.2',
        'store_url':
            'https://play.google.com/store/apps/details?id=com.example.other',
      })!;
      expect(
        harness.service.resolveStoreUri(wrongApp)!.toString(),
        AppUpdateService.defaultAndroidStoreUrl,
      );

      final hostile = PlatformUpdateConfig.tryParse({
        'latest_version': '1.0.2',
        'store_url': 'https://evil.example/store',
      })!;
      expect(
        harness.service.resolveStoreUri(hostile)!.toString(),
        AppUpdateService.defaultAndroidStoreUrl,
      );
    });

    test('normalises a valid App Store URL and drops query parameters', () {
      final harness = _Harness(platform: UpdatePlatform.ios);
      final config = PlatformUpdateConfig.tryParse({
        'latest_version': '1.0.2',
        'store_url':
            'https://apps.apple.com/cn/app/securobox-private-vault/id6787632685?action=write-review',
      })!;

      expect(
        harness.service.resolveStoreUri(config)!.toString(),
        'https://apps.apple.com/cn/app/securobox-private-vault/id6787632685',
      );
    });

    test('rejects a different App Store ID and falls back to SecuroBox', () {
      final harness = _Harness(platform: UpdatePlatform.ios);
      final config = PlatformUpdateConfig.tryParse({
        'latest_version': '1.0.2',
        'store_url': 'https://apps.apple.com/app/id123',
      })!;

      expect(
        harness.service.resolveStoreUri(config)!.toString(),
        AppUpdateService.defaultIosStoreUrl,
      );
    });

    test('falls back to the official store when config has no URL', () {
      final android = _Harness(platform: UpdatePlatform.android);
      expect(
        android.service.resolveStoreUri(null)!.toString(),
        AppUpdateService.defaultAndroidStoreUrl,
      );

      final ios = _Harness(platform: UpdatePlatform.ios);
      expect(
        ios.service.resolveStoreUri(null)!.toString(),
        AppUpdateService.defaultIosStoreUrl,
      );
    });
  });

  group('openStore', () {
    test('tries the Play Store app, then the https listing', () async {
      final harness = _Harness(platform: UpdatePlatform.android);
      harness.failMarket = true;

      final opened = await harness.service.openStore(null);

      expect(opened, isTrue);
      expect(harness.launched.map((uri) => uri.scheme), ['market', 'https']);
      expect(
        harness.launched.last.toString(),
        AppUpdateService.defaultAndroidStoreUrl,
      );
    });

    test('opens the App Store listing on iOS', () async {
      final harness = _Harness(platform: UpdatePlatform.ios);

      final opened = await harness.service.openStore(null);

      expect(opened, isTrue);
      expect(
        harness.launched.single.toString(),
        AppUpdateService.defaultIosStoreUrl,
      );
    });

    test('returns false when the store cannot be opened', () async {
      final harness = _Harness(platform: UpdatePlatform.android);
      harness.launchResult = false;

      expect(await harness.service.openStore(null), isFalse);
    });
  });
}

Map<String, dynamic> _config({
  String androidLatest = '1.0.2',
  String? androidMin = '1.0.0',
  bool androidForce = false,
  String? androidStore,
  String iosLatest = '1.0.2',
  String? iosMin = '1.0.0',
  bool iosForce = false,
  String? iosStore,
}) {
  return {
    'android': {
      'latest_version': androidLatest,
      'minimum_supported_version': androidMin,
      'force_update': androidForce,
      'store_url': androidStore,
      'release_notes': 'android notes',
    },
    'ios': {
      'latest_version': iosLatest,
      'minimum_supported_version': iosMin,
      'force_update': iosForce,
      'store_url': iosStore,
      'release_notes': 'ios notes',
    },
  };
}

class _Harness {
  _Harness({
    Map<String, dynamic>? body,
    String? rawBody,
    this.online = true,
    this.installed = '1.0.1',
    this.platform = UpdatePlatform.android,
    this.statusCode = 200,
    this.endpoint = 'https://example.com/update.json',
    this.enabled = true,
    this.delay,
  }) : _body = rawBody ?? jsonEncode(body ?? _config()) {
    client = MockClient((request) async {
      requests.add(request.url);
      if (delay != null) await Future<void>.delayed(delay!);
      return http.Response(_body, statusCode);
    });

    service = AppUpdateService(
      endpoint: endpoint,
      enabled: enabled,
      client: client,
      installedVersionLoader: () async => installed,
      connectivityCheck: () async => online,
      clock: () => now,
      platform: platform,
      storeLauncher: (uri) async {
        launched.add(uri);
        if (!launchResult) return false;
        if (failMarket && uri.scheme == 'market') return false;
        return true;
      },
    );
  }

  final String _body;
  final bool online;
  final String installed;
  final UpdatePlatform platform;
  final int statusCode;
  final String endpoint;
  final bool enabled;
  final Duration? delay;

  late final MockClient client;
  late final AppUpdateService service;

  final List<Uri> requests = [];
  final List<Uri> launched = [];
  bool launchResult = true;
  bool failMarket = false;
  DateTime now = DateTime.utc(2026, 11, 29, 12);
}
