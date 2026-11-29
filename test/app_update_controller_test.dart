import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/app_update_service.dart';
import 'package:video_player_app/utils/app_update_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime now;
  late _FakeUpdateService service;
  late AppUpdateController controller;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = DateTime.utc(2026, 11, 29, 12);
    service = _FakeUpdateService(_available());
    controller = AppUpdateController(
      service: service,
      clock: () => now,
      reminderInterval: const Duration(hours: 24),
    );
  });

  test('returns a prompt once per session', () async {
    final first = await controller.checkForPrompt();

    expect(first, isNotNull);
    expect(first!.version.toString(), '1.0.2');
    expect(first.mandatory, isFalse);

    final second = await controller.checkForPrompt();
    expect(second, isNull);
  });

  test('returns nothing when no update is available', () async {
    service.result = UpdateCheckResult.upToDate(
      installed: AppVersion.tryParse('1.0.1')!,
      platformConfig: _config('1.0.1'),
    );

    expect(await controller.checkForPrompt(), isNull);
  });

  test('returns nothing on check failure', () async {
    service.result = const UpdateCheckResult.failed('unavailable');

    expect(await controller.checkForPrompt(), isNull);
  });

  test('Later is remembered for the current version', () async {
    final prompt = (await controller.checkForPrompt())!;
    await controller.rememberLater(prompt);

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppUpdateController.dismissalKey);
    expect(raw, isNotNull);
    expect(raw, contains('1.0.2'));
  });

  test('a dismissed version stays hidden within the reminder window', () async {
    final prompt = (await controller.checkForPrompt())!;
    await controller.rememberLater(prompt);

    final freshService = _FakeUpdateService(_available());
    final fresh = AppUpdateController(
      service: freshService,
      clock: () => now,
      reminderInterval: const Duration(hours: 24),
    );

    expect(await fresh.checkForPrompt(), isNull);
  });

  test('a dismissed version can return after the reminder window', () async {
    final prompt = (await controller.checkForPrompt())!;
    await controller.rememberLater(prompt);

    now = now.add(const Duration(hours: 25));
    final fresh = AppUpdateController(
      service: _FakeUpdateService(_available()),
      clock: () => now,
      reminderInterval: const Duration(hours: 24),
    );

    expect(await fresh.checkForPrompt(), isNotNull);
  });

  test('a newer release overrides an older dismissal', () async {
    final prompt = (await controller.checkForPrompt())!;
    await controller.rememberLater(prompt);

    final fresh = AppUpdateController(
      service: _FakeUpdateService(_available(version: '1.0.3')),
      clock: () => now,
      reminderInterval: const Duration(hours: 24),
    );

    final next = await fresh.checkForPrompt();
    expect(next, isNotNull);
    expect(next!.version.toString(), '1.0.3');
  });

  test('mandatory updates ignore a previous dismissal', () async {
    final prompt = (await controller.checkForPrompt())!;
    await controller.rememberLater(prompt);

    final mandatory = AppUpdateController(
      service: _FakeUpdateService(_available(mandatory: true)),
      clock: () => now,
      reminderInterval: const Duration(hours: 24),
    );

    final next = await mandatory.checkForPrompt();
    expect(next, isNotNull);
    expect(next!.mandatory, isTrue);
  });

  test('corrupt dismissal data does not hide an update', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppUpdateController.dismissalKey, 'not json');

    final fresh = AppUpdateController(
      service: _FakeUpdateService(_available()),
      clock: () => now,
    );

    expect(await fresh.checkForPrompt(), isNotNull);
  });

  test('a zero reminder interval allows the prompt immediately', () async {
    final prompt = (await controller.checkForPrompt())!;
    await controller.rememberLater(prompt);

    final fresh = AppUpdateController(
      service: _FakeUpdateService(_available()),
      clock: () => now,
      reminderInterval: Duration.zero,
    );

    expect(await fresh.checkForPrompt(), isNotNull);
  });

  test('openStore delegates to the service', () async {
    final prompt = (await controller.checkForPrompt())!;

    expect(await controller.openStore(prompt), isTrue);
    expect(service.opens, 1);
  });

  test(
    're-checking after visiting the store does not repeat the prompt',
    () async {
      final prompt = (await controller.checkForPrompt())!;
      expect(await controller.openStore(prompt), isTrue);

      // Simulates the app resuming after the store was opened.
      expect(await controller.checkForPrompt(), isNull);
    },
  );

  test('manual check bypasses the session and dismissal guards', () async {
    final first = (await controller.checkForPrompt())!;
    await controller.rememberLater(first);

    final manual = await controller.checkManually();

    expect(manual.hasUpdate, isTrue);
    expect(manual.prompt!.versionKey, '1.0.2');
    expect(service.lastForceRefresh, isTrue);
  });

  test('manual check reports an up-to-date app', () async {
    service.result = UpdateCheckResult.upToDate(
      installed: AppVersion.tryParse('1.0.1')!,
      platformConfig: _config('1.0.1'),
    );

    final result = await controller.checkManually();

    expect(result.hasUpdate, isFalse);
    expect(result.status, UpdateCheckStatus.upToDate);
  });

  test('manual check reports an offline result', () async {
    service.result = const UpdateCheckResult.skipped('offline');

    final result = await controller.checkManually();

    expect(result.hasUpdate, isFalse);
    expect(result.status, UpdateCheckStatus.skipped);
    expect(result.reason, 'offline');
  });

  test('concurrent checks share one service call', () async {
    service.gate = Completer<UpdateCheckResult>();

    final first = controller.checkForPrompt();
    final second = controller.checkForPrompt();
    expect(service.checks, 1);

    service.gate!.complete(_available());
    final results = await Future.wait([first, second]);

    expect(results.every((result) => result != null), isTrue);
    expect(results[0], same(results[1]));
    expect(service.checks, 1);
  });
}

PlatformUpdateConfig _config(String version, {String? min}) {
  return PlatformUpdateConfig(
    latest: AppVersion.tryParse(version)!,
    minimumSupported: min == null ? null : AppVersion.tryParse(min),
    forceUpdate: false,
    storeUrl: null,
    releaseNotes: null,
  );
}

UpdateCheckResult _available({
  String version = '1.0.2',
  bool mandatory = false,
}) {
  return UpdateCheckResult.available(
    installed: AppVersion.tryParse('1.0.1')!,
    platformConfig: _config(version, min: mandatory ? '1.0.2' : '1.0.0'),
    mandatory: mandatory,
  );
}

class _FakeUpdateService extends AppUpdateService {
  _FakeUpdateService(this.result)
    : super(
        endpoint: 'https://example.com/update.json',
        platform: UpdatePlatform.android,
      );

  UpdateCheckResult result;
  int checks = 0;
  int opens = 0;
  bool lastForceRefresh = false;
  Completer<UpdateCheckResult>? gate;

  @override
  Future<UpdateCheckResult> check({bool forceRefresh = false}) {
    checks++;
    lastForceRefresh = forceRefresh;
    final pending = gate;
    if (pending != null) return pending.future;
    return Future.value(result);
  }

  @override
  Future<bool> openStore(PlatformUpdateConfig? config) async {
    opens++;
    return true;
  }
}
