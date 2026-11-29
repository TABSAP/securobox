import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/app_update_service.dart';

void main() {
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
