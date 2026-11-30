import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_app/models/app_update_models.dart';

void main() {
  group('AppVersion parsing', () {
    test('accepts common mobile version forms', () {
      expect(AppVersion.tryParse('1.0.1')?.toString(), '1.0.1');
      expect(AppVersion.tryParse('v1.2')?.toString(), '1.2.0');
      expect(AppVersion.tryParse(' 1.2.3+7 ')?.toString(), '1.2.3');
      expect(AppVersion.tryParse('1.2.3.4')?.toString(), '1.2.3.4');
      expect(AppVersion.tryParse('1.2.3-beta.1')?.toString(), '1.2.3-beta.1');
      expect(AppVersion.tryParse('1')?.toString(), '1.0.0');
    });

    test('rejects unusable values', () {
      for (final value in [
        '',
        '   ',
        'v',
        'abc',
        '1..2',
        '1.2.3.4.5',
        '1.0.0-',
        '1.0.0-alpha_1',
        '1.2.x',
      ]) {
        expect(AppVersion.tryParse(value), isNull, reason: value);
      }
    });

    test('treats missing components and build metadata as equal', () {
      expect(AppVersion.tryParse('1.0.1+7'), AppVersion.tryParse('1.0.1'));
      expect(AppVersion.tryParse('1.0'), AppVersion.tryParse('1.0.0'));
      expect(
        AppVersion.tryParse('1.0.1+7')!.hashCode,
        AppVersion.tryParse('1.0.1')!.hashCode,
      );
    });

    test('compares numeric components numerically, not lexically', () {
      expect(
        AppVersion.tryParse('10.0.0')! > AppVersion.tryParse('9.9.9')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.10.0')! > AppVersion.tryParse('1.9.9')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.0.1.2')! > AppVersion.tryParse('1.0.1')!,
        isTrue,
      );
    });

    test('handles SemVer pre-release precedence', () {
      final alpha = AppVersion.tryParse('1.0.0-alpha')!;
      final alpha1 = AppVersion.tryParse('1.0.0-alpha.1')!;
      final alpha2 = AppVersion.tryParse('1.0.0-alpha.2')!;
      final alpha10 = AppVersion.tryParse('1.0.0-alpha.10')!;
      final beta = AppVersion.tryParse('1.0.0-beta')!;
      final release = AppVersion.tryParse('1.0.0')!;

      expect(alpha < alpha1, isTrue);
      expect(alpha1 < alpha2, isTrue);
      expect(alpha2 < alpha10, isTrue);
      expect(alpha10 < beta, isTrue);
      expect(beta < release, isTrue);
      expect(AppVersion.tryParse('1.0.0-1')! < alpha, isTrue);
    });

    test('covers the required comparison matrix', () {
      expect(
        AppVersion.tryParse('1.0.0')! < AppVersion.tryParse('1.0.1')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.0.9')! < AppVersion.tryParse('1.0.10')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.0.9')! < AppVersion.tryParse('1.1.0')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.9.9')! < AppVersion.tryParse('2.0')!,
        isTrue,
      );
      expect(AppVersion.tryParse('1.0'), AppVersion.tryParse('1.0.0'));
      expect(AppVersion.tryParse('1.0.0.0'), AppVersion.tryParse('1.0.0'));
      expect(AppVersion.tryParse(null), isNull);
      expect(AppVersion.tryParse(''), isNull);
    });
  });

  group('PlatformUpdateConfig', () {
    PlatformUpdateConfig? parse(Map<String, dynamic> raw) =>
        PlatformUpdateConfig.tryParse(raw);

    test('parses the full backend shape', () {
      final config = parse({
        'latest_version': '1.0.3',
        'minimum_supported_version': '1.0.1',
        'force_update': true,
        'latest_version_code': 12,
        'minimum_supported_version_code': 9,
        'store_url':
            'https://play.google.com/store/apps/details?id=app.securobox.vault',
        'release_notes': 'notes',
      })!;

      expect(config.latest.toString(), '1.0.3');
      expect(config.minimumSupported?.toString(), '1.0.1');
      expect(config.latestVersionCode, 12);
      expect(config.minimumSupportedVersionCode, 9);
      expect(config.forceUpdate, isTrue);
      expect(config.storeUrl, contains('play.google.com'));
      expect(config.releaseNotes, 'notes');
    });

    test('compares version codes when version names match', () {
      final config = parse({
        'latest_version': '1.0.1',
        'latest_version_code': 8,
        'minimum_supported_version': '1.0.1',
        'minimum_supported_version_code': 8,
      })!;
      final installed = AppVersion.tryParse('1.0.1')!;

      expect(config.isNewerThan(installed, installedCode: 7), isTrue);
      expect(config.isNewerThan(installed, installedCode: 8), isFalse);
      expect(config.isNewerThan(installed), isFalse);
      expect(config.isMandatoryFor(installed, installedCode: 7), isTrue);
      expect(config.isMandatoryFor(installed, installedCode: 8), isFalse);
    });

    test('version names outrank version codes', () {
      final config = parse({
        'latest_version': '1.0.0',
        'latest_version_code': 999,
      })!;
      final installed = AppVersion.tryParse('1.0.1')!;
      expect(config.isNewerThan(installed, installedCode: 7), isFalse);

      final newerName = parse({
        'latest_version': '1.0.2',
        'latest_version_code': 1,
      })!;
      expect(newerName.isNewerThan(installed, installedCode: 7), isTrue);
    });

    test('invalid version codes are ignored', () {
      final config = parse({
        'latest_version': '1.0.2',
        'latest_version_code': -1,
        'minimum_supported_version_code': 'not-a-code',
      })!;
      expect(config.latestVersionCode, isNull);
      expect(config.minimumSupportedVersionCode, isNull);

      final stringCode = parse({
        'latest_version': '1.0.2',
        'latest_version_code': '12',
      })!;
      expect(stringCode.latestVersionCode, 12);
    });

    test(
      'mandatory is driven by minimum_supported_version, not force_update',
      () {
        final installed = AppVersion.tryParse('1.0.1')!;

        final supported = parse({
          'latest_version': '1.0.3',
          'minimum_supported_version': '1.0.0',
          'force_update': true,
        })!;
        expect(supported.isMandatoryFor(installed), isFalse);

        final mandatory = parse({
          'latest_version': '1.0.3',
          'minimum_supported_version': '1.0.2',
          'force_update': false,
        })!;
        expect(mandatory.isMandatoryFor(installed), isTrue);

        final atMinimum = parse({
          'latest_version': '1.0.3',
          'minimum_supported_version': '1.0.1',
        })!;
        expect(atMinimum.isMandatoryFor(installed), isFalse);
      },
    );

    test('invalid optional fields degrade safely', () {
      final config = parse({
        'latest_version': '1.0.2',
        'minimum_supported_version': 'not-a-version',
        'force_update': 'yes',
        'store_url': 42,
        'release_notes': false,
      })!;

      expect(config.minimumSupported, isNull);
      expect(config.forceUpdate, isFalse);
      expect(config.storeUrl, isNull);
      expect(config.releaseNotes, isNull);
    });

    test('a minimum above the latest release is ignored', () {
      final config = parse({
        'latest_version': '1.0.2',
        'minimum_supported_version': '2.0.0',
      })!;
      expect(config.minimumSupported, isNull);
      expect(config.isMandatoryFor(AppVersion.tryParse('1.0.1')!), isFalse);
    });

    test('rejects a missing or invalid latest version', () {
      expect(parse({'minimum_supported_version': '1.0.0'}), isNull);
      expect(parse({'latest_version': 'nope'}), isNull);
      expect(parse({'latest_version': 1}), isNull);
    });
  });

  group('UpdateConfig', () {
    test('keeps Android and iOS independent', () {
      final config = UpdateConfig.tryParse({
        'android': {'latest_version': '1.0.2'},
        'ios': {'latest_version': '1.0.4'},
      })!;

      expect(
        config.forPlatform(UpdatePlatform.android)?.latest.toString(),
        '1.0.2',
      );
      expect(
        config.forPlatform(UpdatePlatform.ios)?.latest.toString(),
        '1.0.4',
      );
      expect(config.forPlatform(UpdatePlatform.other), isNull);
    });

    test('keeps a valid platform when the other is invalid', () {
      final config = UpdateConfig.tryParse({
        'android': {'latest_version': 'broken'},
        'ios': {'latest_version': '1.0.2'},
      })!;

      expect(config.android, isNull);
      expect(config.ios, isNotNull);
    });

    test('rejects non-map or wholly invalid payloads', () {
      expect(UpdateConfig.tryParse(null), isNull);
      expect(UpdateConfig.tryParse([]), isNull);
      expect(UpdateConfig.tryParse({'android': {}}), isNull);
      expect(
        UpdateConfig.tryParse({
          'android': {'latest_version': 'bad'},
          'ios': {'latest_version': 'also-bad'},
        }),
        isNull,
      );
    });

    test('supports a flat trusted force-update policy', () {
      final config = UpdateConfig.tryParse({
        'enabled': true,
        'latest_version': '1.1.2',
        'minimum_supported_version': '1.0.1',
        'force_update': true,
      })!;

      expect(config.android?.latest.toString(), '1.1.2');
      expect(config.ios?.latest.toString(), '1.1.2');
      expect(config.android?.minimumSupported?.toString(), '1.0.1');
      expect(config.ios?.minimumSupported?.toString(), '1.0.1');
      expect(config.android?.forceUpdate, isTrue);
    });

    test('a disabled policy is ignored', () {
      expect(
        UpdateConfig.tryParse({
          'enabled': false,
          'latest_version': '1.1.2',
          'minimum_supported_version': '1.0.0',
        }),
        isNull,
      );
    });
  });
}
