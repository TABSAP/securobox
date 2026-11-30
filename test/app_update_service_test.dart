import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_app/config/app_release_config.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/app_update_service.dart';
import 'package:video_player_app/services/store_release_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('up to date when the store version equals installed', () async {
    final harness = _Harness(storeRelease: _release('1.0.1'));

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.upToDate);
    expect(result.hasUpdate, isFalse);
    expect(harness.storeSource.calls, 1);
  });

  test('reports an available store update', () async {
    final harness = _Harness();

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.latest?.toString(), '1.1.2');
    expect(result.installed?.toString(), '1.0.1');
    expect(result.mandatory, isFalse);
  });

  test('marks an update below the policy minimum mandatory', () async {
    final harness = _Harness(policy: _policy(androidMin: '1.0.2'));

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isTrue);
  });

  test('force_update alone never restricts a supported version', () async {
    final harness = _Harness(
      policy: _policy(androidMin: '1.0.0', androidForce: true),
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
  });

  test('the store version code can trigger an update', () async {
    final harness = _Harness(
      storeRelease: _release('1.0.1', code: 8),
      policy: _policy(androidLatest: '1.1.2'),
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.platformConfig?.latestVersionCode, 8);
  });

  test('equal store version and code is up to date', () async {
    final harness = _Harness(
      storeRelease: _release('1.0.1', code: 7),
      policy: _policy(androidLatest: '1.1.2'),
    );

    expect((await harness.service.check()).status, UpdateCheckStatus.upToDate);
  });

  test('a policy code applies only to the same store version', () async {
    final sameVersion = _Harness(
      storeRelease: _release('1.0.1'),
      policy: _policy(androidLatest: '1.0.1', androidLatestCode: 8),
    );
    expect(
      (await sameVersion.service.check()).status,
      UpdateCheckStatus.updateAvailable,
    );

    SharedPreferences.setMockInitialValues({});
    final differentVersion = _Harness(
      storeRelease: _release('1.0.1'),
      policy: _policy(androidLatest: '1.1.2', androidLatestCode: 8),
    );
    expect(
      (await differentVersion.service.check()).status,
      UpdateCheckStatus.upToDate,
    );
  });

  test(
    'mandatory applies when the installed code is below the minimum code',
    () async {
      final harness = _Harness(
        installedCode: 6,
        policy: _policy(
          androidLatest: '1.1.2',
          androidMin: '1.0.1',
          androidMinCode: 8,
        ),
      );

      final result = await harness.service.check();

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.mandatory, isTrue);
    },
  );

  test('does not force when the minimum version code matches', () async {
    final harness = _Harness(
      policy: _policy(
        androidLatest: '1.1.2',
        androidMin: '1.0.1',
        androidMinCode: 7,
      ),
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
  });

  test('policy failures never block store-based updates', () async {
    final builders = <_Harness Function()>[
      () => _Harness(policyStatus: 404),
      () => _Harness(policyStatus: 500),
      () => _Harness(rawPolicy: 'not json'),
      () => _Harness(policyError: TimeoutException('slow')),
    ];

    for (final build in builders) {
      SharedPreferences.setMockInitialValues({});
      final result = await build().service.check();
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.mandatory, isFalse);
    }
  });

  test('store failures fail safely without a prompt', () async {
    for (final reason in [
      'network',
      'timeout',
      'not-found',
      'http-status',
      'invalid-response',
    ]) {
      SharedPreferences.setMockInitialValues({});
      final harness = _Harness(storeReason: reason);
      final result = await harness.service.check();
      expect(result.status, UpdateCheckStatus.failed, reason: reason);
      expect(result.reason, reason);
      expect(result.hasUpdate, isFalse);
    }
  });

  test('skips without a request when offline', () async {
    final harness = _Harness(online: false);

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.skipped);
    expect(result.reason, 'offline');
    expect(harness.storeSource.calls, 0);
    expect(harness.requests, isEmpty);
  });

  test('skips an invalid installed version', () async {
    final harness = _Harness(installed: 'garbage');

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.skipped);
    expect(result.reason, 'invalid-installed-version');
    expect(harness.storeSource.calls, 0);
  });

  test(
    'honours the compile-time kill switch and unsupported platform',
    () async {
      expect(
        (await _Harness(enabled: false).service.check()).reason,
        'disabled',
      );
      expect(
        (await _Harness(platform: UpdatePlatform.other).service.check()).reason,
        'unsupported-platform',
      );
    },
  );

  test('works without a policy manifest', () async {
    final harness = _Harness(endpoint: '');

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
    expect(harness.requests, isEmpty);
  });

  test('works when the policy lacks this platform', () async {
    final harness = _Harness(
      policy: {
        'ios': {'latest_version': '1.0'},
      },
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
  });

  test('ignores a minimum newer than the published store release', () async {
    final harness = _Harness(policy: _policy(androidMin: '2.0.0'));

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
  });

  test('supports a flat trusted force-update policy', () async {
    final harness = _Harness(
      policy: {
        'enabled': true,
        'latest_version': '1.1.2',
        'minimum_supported_version': '1.0.2',
        'force_update': true,
      },
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isTrue);
  });

  test('disabled policy is ignored but store checks continue', () async {
    final harness = _Harness(
      policy: {
        'enabled': false,
        'latest_version': '1.1.2',
        'minimum_supported_version': '2.0.0',
        'force_update': true,
      },
    );

    final result = await harness.service.check();

    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.mandatory, isFalse);
  });

  test('uses cached store and policy results within the interval', () async {
    final harness = _Harness();

    await harness.service.check();
    await harness.service.check();
    expect(harness.storeSource.calls, 1);
    expect(harness.requests, hasLength(1));

    harness.now = harness.now.add(const Duration(hours: 7));
    await harness.service.check();
    expect(harness.storeSource.calls, 2);
    expect(harness.requests, hasLength(2));
  });

  test('forceRefresh bypasses both caches', () async {
    final harness = _Harness();

    await harness.service.check();
    await harness.service.check(forceRefresh: true);

    expect(harness.storeSource.calls, 2);
    expect(harness.requests, hasLength(2));
  });

  test('shares one request between concurrent checks', () async {
    final gate = Completer<StoreLookupResult>();
    final harness = _Harness(gate: gate);

    final first = harness.service.check();
    final second = harness.service.check();
    await harness.storeSource.started.future;
    expect(harness.storeSource.calls, 1);

    gate.complete(StoreLookupResult.success(_release('1.1.2')));
    final results = await Future.wait([first, second]);

    expect(results.every((result) => result.hasUpdate), isTrue);
    expect(results[0], same(results[1]));
    expect(harness.storeSource.calls, 1);
  });

  group('store URLs', () {
    test('resolve to the exact official listings', () {
      final android = _Harness(platform: UpdatePlatform.android);
      expect(
        android.service.resolveStoreUri(null).toString(),
        AppReleaseConfig.androidStoreUrl,
      );

      final ios = _Harness(platform: UpdatePlatform.ios);
      expect(
        ios.service.resolveStoreUri(null).toString(),
        AppReleaseConfig.iosStoreUrl,
      );

      final other = _Harness(platform: UpdatePlatform.other);
      expect(other.service.resolveStoreUri(null), isNull);
    });

    test('open the Play listing, then the https fallback', () async {
      final harness = _Harness(platform: UpdatePlatform.android);
      harness.failMarket = true;

      final opened = await harness.service.openStore(null);

      expect(opened, isTrue);
      expect(harness.launched.map((uri) => uri.scheme), ['market', 'https']);
      expect(
        harness.launched.last.toString(),
        AppReleaseConfig.androidStoreUrl,
      );
    });

    test('open the exact Pakistan App Store listing on iOS', () async {
      final harness = _Harness(platform: UpdatePlatform.ios);

      final opened = await harness.service.openStore(null);

      expect(opened, isTrue);
      expect(harness.launched.single.toString(), AppReleaseConfig.iosStoreUrl);
    });

    test('return false when the store cannot be opened', () async {
      final harness = _Harness(platform: UpdatePlatform.android);
      harness.launchResult = false;

      expect(await harness.service.openStore(null), isFalse);
    });
  });
}

PublishedRelease _release(String version, {int? code}) {
  return PublishedRelease(
    version: AppVersion.tryParse(version)!,
    versionCode: code,
  );
}

Map<String, dynamic> _policy({
  String androidLatest = '1.1.2',
  String? androidMin = '1.0.0',
  bool androidForce = false,
  int? androidLatestCode,
  int? androidMinCode,
  String iosLatest = '1.0',
  String? iosMin = '1.0.0',
  bool iosForce = false,
  int? iosLatestCode,
  int? iosMinCode,
}) {
  return {
    'android': {
      'latest_version': androidLatest,
      'minimum_supported_version': androidMin,
      'force_update': androidForce,
      'latest_version_code': androidLatestCode,
      'minimum_supported_version_code': androidMinCode,
    },
    'ios': {
      'latest_version': iosLatest,
      'minimum_supported_version': iosMin,
      'force_update': iosForce,
      'latest_version_code': iosLatestCode,
      'minimum_supported_version_code': iosMinCode,
    },
  };
}

class _FakeStoreReleaseSource implements StoreReleaseSource {
  _FakeStoreReleaseSource({this.release, this.reason, this.gate});

  PublishedRelease? release;
  String? reason;
  Completer<StoreLookupResult>? gate;
  final Completer<void> started = Completer<void>();
  int calls = 0;

  @override
  Future<StoreLookupResult> fetch() {
    calls++;
    if (!started.isCompleted) started.complete();
    final pending = gate;
    if (pending != null) return pending.future;

    final current = release;
    if (current != null) {
      return Future.value(StoreLookupResult.success(current));
    }
    return Future.value(StoreLookupResult.failure(reason ?? 'unavailable'));
  }
}

class _Harness {
  _Harness({
    Map<String, dynamic>? policy,
    String? rawPolicy,
    this.policyStatus = 200,
    this.policyError,
    this.online = true,
    this.installed = '1.0.1',
    this.installedCode = 7,
    this.platform = UpdatePlatform.android,
    this.endpoint = 'https://example.com/update.json',
    this.enabled = true,
    PublishedRelease? storeRelease,
    String? storeReason,
    Completer<StoreLookupResult>? gate,
  }) : _policyBody = rawPolicy ?? jsonEncode(policy ?? _policy()),
       _storeReason = storeReason,
       _gate = gate,
       _storeRelease = storeReason == null
           ? (storeRelease ??
                 _release(platform == UpdatePlatform.ios ? '1.0' : '1.1.2'))
           : null {
    client = MockClient((request) async {
      requests.add(request.url);
      final error = policyError;
      if (error != null) throw error;
      return http.Response(_policyBody, policyStatus);
    });

    storeSource = _FakeStoreReleaseSource(
      release: _storeRelease,
      reason: _storeReason,
      gate: _gate,
    );

    service = AppUpdateService(
      endpoint: endpoint,
      enabled: enabled,
      client: client,
      storeSource: storeSource,
      installedVersionLoader: () async => installed,
      installedVersionCodeLoader: () async => installedCode,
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

  final String _policyBody;
  final String? _storeReason;
  final Completer<StoreLookupResult>? _gate;
  final PublishedRelease? _storeRelease;
  final int policyStatus;
  final Object? policyError;
  final bool online;
  final String installed;
  final int? installedCode;
  final UpdatePlatform platform;
  final String endpoint;
  final bool enabled;

  late final MockClient client;
  late final _FakeStoreReleaseSource storeSource;
  late final AppUpdateService service;

  final List<Uri> requests = [];
  final List<Uri> launched = [];
  bool launchResult = true;
  bool failMarket = false;
  DateTime now = DateTime.utc(2026, 11, 29, 12);
}
