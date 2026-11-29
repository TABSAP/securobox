import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_app/utils/app_update_messages.dart';

void main() {
  test('maps every service reason to non-empty user copy', () {
    for (final reason in [
      'offline',
      'timeout',
      'network',
      'not-found',
      'http-status',
      'invalid-response',
      'disabled',
      'not-configured',
      'unsupported-platform',
      'invalid-installed-version',
      'invalid-endpoint',
      'no-config-for-platform',
      'exception',
      null,
    ]) {
      expect(
        manualUpdateErrorMessage(reason).trim(),
        isNotEmpty,
        reason: reason,
      );
    }

    expect(manualUpdateErrorMessage('not-found'), contains('isn’t available'));
    expect(manualUpdateErrorMessage('offline'), contains('offline'));
    expect(manualUpdateErrorMessage('timeout'), contains('too long'));
  });

  test('only transient failures offer a retry', () {
    for (final reason in [
      'offline',
      'timeout',
      'network',
      'not-found',
      'http-status',
      'invalid-response',
      'exception',
      null,
    ]) {
      expect(manualUpdateCanRetry(reason), isTrue, reason: reason);
    }

    for (final reason in [
      'disabled',
      'not-configured',
      'unsupported-platform',
      'invalid-installed-version',
      'invalid-endpoint',
      'no-config-for-platform',
    ]) {
      expect(manualUpdateCanRetry(reason), isFalse, reason: reason);
    }
  });
}
