import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_app/config/app_release_config.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/app_update_service.dart';

void main() {
  test('centralized identifiers and exact store URLs are verified', () {
    expect(AppReleaseConfig.androidApplicationId, 'app.securobox.vault');
    expect(
      AppReleaseConfig.androidStoreUrl,
      'https://play.google.com/store/apps/details?id=app.securobox.vault',
    );
    expect(AppReleaseConfig.iosAppId, '6787632685');
    expect(AppReleaseConfig.iosCountry, 'pk');
    expect(
      AppReleaseConfig.iosStoreUrl,
      'https://apps.apple.com/pk/app/securobox-private-vault/id6787632685',
    );
    expect(
      AppReleaseConfig.appleLookupUrl,
      'https://itunes.apple.com/lookup?id=6787632685&country=pk',
    );
    // Xcode identity and the live App Store record now match.
    expect(AppReleaseConfig.iosPublishedBundleId, 'app.securobox.vault');
    expect(AppReleaseConfig.iosApplicationBundleId, 'app.securobox.vault');
  });

  test('Xcode bundle identifiers use app.securobox.vault', () async {
    final project = await File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsString();

    expect(
      project,
      contains('PRODUCT_BUNDLE_IDENTIFIER = app.securobox.vault;'),
    );
    expect(
      project,
      contains('PRODUCT_BUNDLE_IDENTIFIER = app.securobox.vault.RunnerTests;'),
    );
    expect(project, isNot(contains('com.tabsap.securobox')));
    expect(project, isNot(contains('app.securobox.vault.dev')));
  });

  test('Android application and package ids use app.securobox.vault', () async {
    final gradle = await File('android/app/build.gradle.kts').readAsString();
    final manifest = await File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsString();

    expect(gradle, contains('namespace = "app.securobox.vault"'));
    expect(gradle, contains('applicationId = "app.securobox.vault"'));
    expect(manifest, contains('package="app.securobox.vault"'));
  });

  test('default backend endpoint uses the live Pages host', () {
    expect(
      AppUpdateService.defaultConfigUrl,
      'https://tabsap.github.io/securobox/update.json',
    );
    expect(
      Uri.parse(AppUpdateService.defaultConfigUrl).host,
      'tabsap.github.io',
    );
  });

  test(
    'production update.json parses and uses official store listings',
    () async {
      final file = File('update.json');
      expect(
        await file.exists(),
        isTrue,
        reason: 'update.json must ship at the repo root',
      );

      final config = UpdateConfig.tryParse(
        jsonDecode(await file.readAsString()),
      );
      expect(config, isNotNull);
      expect(config!.android, isNotNull);
      expect(config.ios, isNotNull);
      expect(config.android?.storeUrl, AppReleaseConfig.androidStoreUrl);
      expect(config.ios?.storeUrl, AppReleaseConfig.iosStoreUrl);

      final androidService = AppUpdateService(platform: UpdatePlatform.android);
      final iosService = AppUpdateService(platform: UpdatePlatform.ios);

      expect(
        androidService.resolveStoreUri(config.android)?.toString(),
        AppUpdateService.defaultAndroidStoreUrl,
      );
      expect(
        iosService.resolveStoreUri(config.ios)?.toString(),
        AppUpdateService.defaultIosStoreUrl,
      );
    },
  );
}
