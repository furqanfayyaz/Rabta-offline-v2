import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/screens/identity_screen.dart';

void main() {
  const fingerprint =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const publicBundle = 'offline public identity fixture';
  const nodeId = 'other-phone';

  Future<void> mount(
    WidgetTester tester, {
    bool verified = false,
    bool available = true,
    Future<IdentityPreview> Function(String)? inspect,
    Future<void> Function(String, String)? verify,
    Future<void> Function()? forget,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: IdentityVerificationPanel(
              nodeId: nodeId,
              contactName: 'Other person',
              verified: verified,
              available: available,
              inspect:
                  inspect ??
                  (_) async => (
                    nodeId: nodeId,
                    fingerprint: fingerprint,
                    keyChanged: false,
                  ),
              verify: verify ?? (_, _) async {},
              forget: forget ?? () async {},
            ),
          ),
        ),
      ),
    );
  }

  Future<void> inspectBundle(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('identity-bundle-input')),
      publicBundle,
    );
    await tester.tap(find.byKey(const Key('inspect-identity')));
    await tester.pumpAndSettle();
  }

  FilledButton verifyButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const Key('verify-identity')));

  testWidgets('requires independently entered full fingerprint and consent', (
    tester,
  ) async {
    final calls = <(String, String)>[];
    await mount(
      tester,
      verify: (bundle, entered) async {
        calls.add((bundle, entered));
      },
    );
    await inspectBundle(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('fingerprint-input')),
    );
    expect(field.controller!.text, isEmpty);
    expect(verifyButton(tester).onPressed, isNull);

    await tester.enterText(
      find.byKey(const Key('fingerprint-input')),
      fingerprint,
    );
    await tester.pump();
    expect(verifyButton(tester).onPressed, isNull);
    expect(calls, isEmpty);

    await tester.tap(find.byKey(const Key('compare-in-person')));
    await tester.pump();
    expect(verifyButton(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('verify-identity')));
    await tester.pumpAndSettle();
    expect(calls, [(publicBundle, fingerprint)]);
    expect(find.textContaining('Identity verified.'), findsOneWidget);
  });

  testWidgets('rejects a full but mismatching fingerprint without saving', (
    tester,
  ) async {
    var saved = false;
    await mount(tester, verify: (_, _) async => saved = true);
    await inspectBundle(tester);
    await tester.enterText(
      find.byKey(const Key('fingerprint-input')),
      List.filled(64, 'f').join(),
    );
    await tester.tap(find.byKey(const Key('compare-in-person')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('verify-identity')));
    await tester.pumpAndSettle();
    expect(saved, isFalse);
    expect(find.textContaining('Fingerprints do not match.'), findsOneWidget);
  });

  testWidgets('changed pinned key cannot be verified over the existing key', (
    tester,
  ) async {
    var saves = 0;
    await mount(
      tester,
      verified: true,
      inspect: (_) async =>
          (nodeId: nodeId, fingerprint: fingerprint, keyChanged: true),
      verify: (_, _) async => saves++,
    );
    await inspectBundle(tester);
    expect(find.byKey(const Key('identity-key-changed')), findsOneWidget);
    expect(find.byKey(const Key('verify-identity')), findsNothing);
    expect(find.byKey(const Key('fingerprint-input')), findsNothing);
    expect(saves, 0);
  });

  testWidgets('forgetting keys requires an explicit confirmation', (
    tester,
  ) async {
    var forgets = 0;
    await mount(tester, verified: true, forget: () async => forgets++);
    await tester.tap(find.byKey(const Key('forget-identity')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep identity'));
    await tester.pumpAndSettle();
    expect(forgets, 0);

    await tester.tap(find.byKey(const Key('forget-identity')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forget identity'));
    await tester.pumpAndSettle();
    expect(forgets, 1);
  });

  testWidgets('bundle for a different node cannot reach verification', (
    tester,
  ) async {
    await mount(
      tester,
      inspect: (_) async => (
        nodeId: 'different-phone',
        fingerprint: fingerprint,
        keyChanged: false,
      ),
    );
    await inspectBundle(tester);
    expect(find.byKey(const Key('verify-identity')), findsNothing);
    expect(find.textContaining('Cannot read this identity'), findsOneWidget);
  });

  testWidgets('changing the bundle invalidates the previous comparison', (
    tester,
  ) async {
    await mount(tester);
    await inspectBundle(tester);
    await tester.enterText(
      find.byKey(const Key('fingerprint-input')),
      fingerprint,
    );
    await tester.tap(find.byKey(const Key('compare-in-person')));
    await tester.pump();
    expect(verifyButton(tester).onPressed, isNotNull);

    await tester.enterText(
      find.byKey(const Key('identity-bundle-input')),
      '$publicBundle changed',
    );
    await tester.pump();
    expect(find.byKey(const Key('verify-identity')), findsNothing);
    await tester.tap(find.byKey(const Key('inspect-identity')));
    await tester.pumpAndSettle();
    expect(verifyButton(tester).onPressed, isNull);
    final field = tester.widget<TextField>(
      find.byKey(const Key('fingerprint-input')),
    );
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('storage unavailability disables identity verification', (
    tester,
  ) async {
    await mount(tester, available: false);
    final button = tester.widget<OutlinedButton>(
      find.byKey(const Key('inspect-identity')),
    );
    expect(button.onPressed, isNull);
    expect(find.byKey(const Key('verify-identity')), findsNothing);
  });

  testWidgets('failed verification keeps the data and hides raw diagnostics', (
    tester,
  ) async {
    await mount(
      tester,
      verify: (_, _) async {
        throw StateError('private diagnostic details');
      },
    );
    await inspectBundle(tester);
    await tester.enterText(
      find.byKey(const Key('fingerprint-input')),
      fingerprint,
    );
    await tester.tap(find.byKey(const Key('compare-in-person')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('verify-identity')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Verification was not saved.'), findsOneWidget);
    expect(find.textContaining('private diagnostic details'), findsNothing);
    final field = tester.widget<TextField>(
      find.byKey(const Key('identity-bundle-input')),
    );
    expect(field.controller!.text, publicBundle);
  });
}
