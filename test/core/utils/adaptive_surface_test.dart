import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kohera/core/utils/adaptive_surface.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<BuildContext> pumpHost(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Text('Host')),
      ),
    );
    return tester.element(find.text('Host'));
  }

  testWidgets('narrow widths present a bottom sheet', (tester) async {
    final context = await pumpHost(tester, const Size(400, 800));

    unawaited(showAdaptiveSurface<void>(
      context: context,
      builder: (_) => const Text('Surface content'),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Surface content'), findsOneWidget);
  });

  testWidgets('wide widths present a trailing-edge side sheet',
      (tester) async {
    final context = await pumpHost(tester, const Size(1280, 800));

    unawaited(showAdaptiveSurface<void>(
      context: context,
      builder: (_) => const Text('Surface content'),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Surface content'), findsOneWidget);
    final align = tester.widget<Align>(
      find
          .ancestor(
            of: find.text('Surface content'),
            matching: find.byType(Align),
          )
          .first,
    );
    expect(align.alignment, AlignmentDirectional.centerEnd);
  });

  testWidgets('wide side sheet dismisses via the scrim', (tester) async {
    final context = await pumpHost(tester, const Size(1280, 800));

    final future = showAdaptiveSurface<String>(
      context: context,
      builder: (_) => const Text('Surface content'),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(100, 400));
    await tester.pumpAndSettle();

    expect(await future, isNull);
    expect(find.text('Surface content'), findsNothing);
  });

  testWidgets('wide side sheet closes via the X button', (tester) async {
    final context = await pumpHost(tester, const Size(1280, 800));

    final future = showAdaptiveSurface<String>(
      context: context,
      builder: (_) => const Text('Surface content'),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(await future, isNull);
    expect(find.text('Surface content'), findsNothing);
  });

  testWidgets('narrow bottom sheet has no X button', (tester) async {
    final context = await pumpHost(tester, const Size(400, 800));

    unawaited(showAdaptiveSurface<void>(
      context: context,
      builder: (_) => const Text('Surface content'),
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('the surface returns the popped value', (tester) async {
    final context = await pumpHost(tester, const Size(400, 800));

    final future = showAdaptiveSurface<String>(
      context: context,
      builder: (ctx) => FilledButton(
        onPressed: () => Navigator.pop(ctx, 'result'),
        child: const Text('Done'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(await future, 'result');
  });
}
