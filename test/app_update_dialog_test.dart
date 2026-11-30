import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_app/widgets/app_brand_icon.dart';
import 'package:video_player_app/widgets/app_update_dialog.dart';

void main() {
  Future<void> openDialog(
    WidgetTester tester, {
    required bool mandatory,
    required Future<bool> Function() onUpdate,
    void Function(AppUpdateAction?)? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final result = await showAppUpdateDialog(
                    context,
                    mandatory: mandatory,
                    onUpdateNow: onUpdate,
                  );
                  onResult?.call(result);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('renders the compact prompt with side-by-side buttons', (
    tester,
  ) async {
    await openDialog(tester, mandatory: false, onUpdate: () async => true);

    expect(find.text('Update Available'), findsOneWidget);
    expect(
      find.text(
        'A new version of SecuroBox is available. Update now for the latest improvements.',
      ),
      findsOneWidget,
    );
    expect(find.byType(AppBrandIcon), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);

    final later = tester.getCenter(find.text('Later'));
    final update = tester.getCenter(find.text('Update Now'));
    expect((later.dy - update.dy).abs(), lessThan(1));
    expect(later.dx, lessThan(update.dx));
  });

  testWidgets('Later closes the prompt and reports the choice', (tester) async {
    AppUpdateAction? result;
    var updateCalls = 0;

    await openDialog(
      tester,
      mandatory: false,
      onUpdate: () async {
        updateCalls++;
        return true;
      },
      onResult: (value) => result = value,
    );

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();

    expect(result, AppUpdateAction.later);
    expect(updateCalls, 0);
    expect(find.text('Update Available'), findsNothing);
  });

  testWidgets('Update Now opens the store and closes a normal prompt', (
    tester,
  ) async {
    AppUpdateAction? result;
    var updateCalls = 0;

    await openDialog(
      tester,
      mandatory: false,
      onUpdate: () async {
        updateCalls++;
        return true;
      },
      onResult: (value) => result = value,
    );

    await tester.tap(find.text('Update Now'));
    await tester.pumpAndSettle();

    expect(updateCalls, 1);
    expect(result, AppUpdateAction.updated);
    expect(find.text('Update Available'), findsNothing);
  });

  testWidgets('a failed store launch keeps the prompt and shows an error', (
    tester,
  ) async {
    await openDialog(tester, mandatory: false, onUpdate: () async => false);

    await tester.tap(find.text('Update Now'));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not open the store. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('Update Available'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
  });

  testWidgets('mandatory prompts hide Later and cannot be barrier-dismissed', (
    tester,
  ) async {
    AppUpdateAction? result;

    await openDialog(
      tester,
      mandatory: true,
      onUpdate: () async => true,
      onResult: (value) => result = value,
    );

    expect(find.text('Update Available'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Later'), findsNothing);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(find.text('Update Available'), findsOneWidget);
    expect(result, isNull);

    // Android back must also be blocked for a mandatory update.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Update Available'), findsOneWidget);
  });

  testWidgets('mandatory prompt stays open after the store opens', (
    tester,
  ) async {
    var updateCalls = 0;

    await openDialog(
      tester,
      mandatory: true,
      onUpdate: () async {
        updateCalls++;
        return true;
      },
    );

    await tester.tap(find.text('Update Now'));
    await tester.pumpAndSettle();

    expect(updateCalls, 1);
    expect(find.text('Update Available'), findsOneWidget);
  });

  testWidgets('shows a loading indicator while the store is opening', (
    tester,
  ) async {
    final gate = Completer<bool>();

    await openDialog(tester, mandatory: false, onUpdate: () => gate.future);

    await tester.tap(find.text('Update Now'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete(true);
    await tester.pumpAndSettle();

    expect(find.text('Update Available'), findsNothing);
  });

  testWidgets('fits a narrow phone without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openDialog(tester, mandatory: false, onUpdate: () async => true);

    expect(tester.takeException(), isNull);
    expect(find.text('Later'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
  });
}
