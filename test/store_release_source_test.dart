import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player_app/config/app_release_config.dart';
import 'package:video_player_app/services/store_release_source.dart';

void main() {
  group('AppleStoreReleaseSource', () {
    test('reads the published version and validates the bundle id', () async {
      final requests = <Uri>[];
      final source = AppleStoreReleaseSource(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'bundleId': AppReleaseConfig.iosPublishedBundleId,
                  'version': '1.0',
                  'bundleVersion': '7',
                  'releaseNotes': 'Release notes',
                },
              ],
            }),
            200,
          );
        }),
      );

      final result = await source.fetch();

      expect(requests.single.toString(), AppReleaseConfig.appleLookupUrl);
      expect(result.hasRelease, isTrue);
      expect(result.release!.version.toString(), '1.0.0');
      expect(result.release!.versionCode, 7);
      expect(result.release!.releaseNotes, 'Release notes');
    });

    test('handles empty results', () async {
      final source = AppleStoreReleaseSource(
        client: MockClient(
          (_) async =>
              http.Response(jsonEncode({'resultCount': 0, 'results': []}), 200),
        ),
      );

      expect((await source.fetch()).reason, 'not-found');
    });

    test('rejects a response for another bundle', () async {
      final source = AppleStoreReleaseSource(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {'bundleId': 'com.example.other', 'version': '9.9.9'},
              ],
            }),
            200,
          ),
        ),
      );

      expect((await source.fetch()).reason, 'invalid-response');
    });

    test('handles invalid JSON and HTTP errors', () async {
      expect(
        (await AppleStoreReleaseSource(
          client: MockClient((_) async => http.Response('not json', 200)),
        ).fetch()).reason,
        'invalid-response',
      );
      expect(
        (await AppleStoreReleaseSource(
          client: MockClient((_) async => http.Response('{}', 500)),
        ).fetch()).reason,
        'http-status',
      );
      expect(
        (await AppleStoreReleaseSource(
          client: MockClient((_) async => http.Response('{}', 404)),
        ).fetch()).reason,
        'not-found',
      );
    });

    test('handles timeout and network failures', () async {
      expect(
        (await AppleStoreReleaseSource(
          client: MockClient((_) async => throw TimeoutException('slow')),
        ).fetch()).reason,
        'timeout',
      );
      expect(
        (await AppleStoreReleaseSource(
          client: MockClient((_) async => throw http.ClientException('down')),
        ).fetch()).reason,
        'network',
      );
    });
  });

  group('PlayStoreReleaseSource', () {
    const playHtml = '''
      <html><head><title>SecuroBox</title></head><body>
      app.securobox.vault
      AF_initDataCallback({key: 'ds:5', data:[{"141":[[["1.1.2"]],[[[36]],[[[24,"7.0"]]]]],"145":[null,[null,"notes"]]}]});
      </body></html>
    ''';

    test('extracts the published Play version', () async {
      final requests = <Uri>[];
      final source = PlayStoreReleaseSource(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(playHtml, 200);
        }),
      );

      final result = await source.fetch();

      expect(requests.single.toString(), AppReleaseConfig.androidPlayLookupUrl);
      expect(result.hasRelease, isTrue);
      expect(result.release!.version.toString(), '1.1.2');
    });

    test('extracts the version with the dedicated parser', () {
      expect(
        PlayStoreReleaseSource.extractVersion(playHtml)?.toString(),
        '1.1.2',
      );
      expect(PlayStoreReleaseSource.extractVersion('<html></html>'), isNull);
    });

    test('fails closed on a page without the package', () async {
      final source = PlayStoreReleaseSource(
        client: MockClient(
          (_) async => http.Response('<html>different app</html>', 200),
        ),
      );

      expect((await source.fetch()).reason, 'not-found');
    });

    test('fails closed when the version is missing', () async {
      final source = PlayStoreReleaseSource(
        client: MockClient(
          (_) async => http.Response(
            '<html>app.securobox.vault but no version</html>',
            200,
          ),
        ),
      );

      expect((await source.fetch()).reason, 'invalid-response');
    });

    test('handles HTTP, timeout and network failures', () async {
      expect(
        (await PlayStoreReleaseSource(
          client: MockClient((_) async => http.Response('error', 500)),
        ).fetch()).reason,
        'http-status',
      );
      expect(
        (await PlayStoreReleaseSource(
          client: MockClient((_) async => http.Response('missing', 404)),
        ).fetch()).reason,
        'not-found',
      );
      expect(
        (await PlayStoreReleaseSource(
          client: MockClient((_) async => throw TimeoutException('slow')),
        ).fetch()).reason,
        'timeout',
      );
      expect(
        (await PlayStoreReleaseSource(
          client: MockClient((_) async => throw http.ClientException('down')),
        ).fetch()).reason,
        'network',
      );
    });
  });

  test('unsupported platform fails safely', () async {
    expect(
      (await const UnsupportedStoreReleaseSource().fetch()).reason,
      'unsupported-platform',
    );
  });
}
