import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kohera/data/models/kohera_invite_exception.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/data/repositories/invite_repository.dart';
import 'package:kohera/features/settings/screens/invites_screen.dart';
import 'package:kohera/features/settings/services/invites_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import 'invites_screen_test.mocks.dart';

@GenerateNiceMocks([MockSpec<InviteRepository>()])
void main() {
  final token = KoheraRegistrationToken(
    token: 'tok123',
    usesAllowed: 1,
    pending: 0,
    completed: 0,
    expiryTime: DateTime.utc(2030, 6, 15, 12),
  );

  late MockInviteRepository repo;

  setUp(() {
    repo = MockInviteRepository();
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChangeNotifierProvider(
          create: (_) => InvitesController(inviteRepository: repo),
          child: const InvitesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows a loading indicator while fetching', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    await tester.pumpWidget(
      MaterialApp(
        home: ChangeNotifierProvider(
          create: (_) => InvitesController(inviteRepository: repo),
          child: const InvitesScreen(),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('renders the token list', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    await pumpScreen(tester);

    expect(find.text('tok123'), findsOneWidget);
    expect(find.textContaining('1 use remaining'), findsOneWidget);
    expect(find.textContaining('expires 2030-06-15'), findsOneWidget);
  });

  testWidgets('renders empty state', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => []);
    await pumpScreen(tester);

    expect(find.text('No active invites'), findsOneWidget);
  });

  testWidgets('renders error state and retries', (tester) async {
    var calls = 0;
    when(repo.listTokens(valid: anyNamed('valid'))).thenAnswer((_) async {
      calls++;
      if (calls == 1) throw const InviteNetworkException();
      return [token];
    });
    await pumpScreen(tester);

    expect(find.text('Could not reach server'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('tok123'), findsOneWidget);
  });

  testWidgets('revoke asks for confirmation and refreshes', (tester) async {
    var tokens = [token];
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => tokens);
    when(repo.deleteToken(any)).thenAnswer((_) async {
      tokens = [];
    });
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('Revoke token'));
    await tester.pumpAndSettle();
    expect(find.text('Revoke invite?'), findsOneWidget);

    await tester.tap(find.text('Revoke'));
    await tester.pumpAndSettle();

    verify(repo.deleteToken('tok123'));
    expect(find.text('No active invites'), findsOneWidget);
  });

  testWidgets('cancelling the revoke dialog changes nothing', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('Revoke token'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    verifyNever(repo.deleteToken(any));
    expect(find.text('tok123'), findsOneWidget);
  });

  testWidgets('generate shows the result sheet with link and token',
      (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenAnswer((_) async =>
        const KoheraRegistrationToken(
          token: 'newtok',
          usesAllowed: 1,
          pending: 0,
          completed: 0,
        ));
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    verify(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime')));
    expect(
      find.textContaining(
        'io.github.quantumheart.kohera://invite'
        '?server=https%3A%2F%2Fmatrix.example.org&token=newtok',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Token: newtok'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
  });

  testWidgets('generate failure shows a snackbar and no sheet',
      (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenThrow(const InviteNetworkException());
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Could not create invite'), findsOneWidget);
    expect(find.text('Invite ready'), findsNothing);
    expect(find.text('tok123'), findsOneWidget);
  });

  testWidgets('copy link copies the invite link', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenAnswer((_) async =>
        const KoheraRegistrationToken(
          token: 'newtok',
          usesAllowed: 1,
          pending: 0,
          completed: 0,
        ));
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();

    expect(
      clipboard,
      'io.github.quantumheart.kohera://invite'
      '?server=https%3A%2F%2Fmatrix.example.org&token=newtok',
    );
    expect(find.text('Link copied'), findsOneWidget);
  });

  testWidgets('share sends both the link and the raw token', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenAnswer((_) async =>
        const KoheraRegistrationToken(
          token: 'newtok',
          usesAllowed: 1,
          pending: 0,
          completed: 0,
        ));
    String? sharedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        if (call.method == 'share') {
          sharedText = (call.arguments as Map)['text'] as String?;
          return 'dev.fluttercommunity.plus/share/success';
        }
        return null;
      },
    );
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(sharedText, isNotNull);
    expect(
      sharedText,
      contains(
        'io.github.quantumheart.kohera://invite'
        '?server=https%3A%2F%2Fmatrix.example.org&token=newtok',
      ),
    );
    expect(sharedText, contains('newtok'));
  });

  testWidgets('narrow screens show the result in a bottom sheet',
      (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenAnswer((_) async =>
        const KoheraRegistrationToken(
          token: 'newtok',
          usesAllowed: 1,
          pending: 0,
          completed: 0,
        ));
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.textContaining('Token: newtok'), findsOneWidget);
  });

  testWidgets('wide screens show the result in a side sheet',
      (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenAnswer((_) async =>
        const KoheraRegistrationToken(
          token: 'newtok',
          usesAllowed: 1,
          pending: 0,
          completed: 0,
        ));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.textContaining('Token: newtok'), findsOneWidget);
  });

  testWidgets('generate form opens prefilled with a random token',
      (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();

    final tokenField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Token'),
    );
    expect(tokenField.controller!.text, hasLength(16));
    final lengthField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Length'),
    );
    expect(lengthField.controller!.text, '16');
    final usesField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Uses allowed'),
    );
    expect(usesField.controller!.text, '1');
    expect(find.textContaining('Expiry time:'), findsOneWidget);
  });

  testWidgets('form forwards the entered parameters', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(
      token: anyNamed('token'),
      length: anyNamed('length'),
      usesAllowed: anyNamed('usesAllowed'),
      expiryTime: anyNamed('expiryTime'),
    )).thenAnswer((invocation) async => KoheraRegistrationToken(
          token: invocation.namedArguments[#token] as String? ?? 'srv',
          usesAllowed: invocation.namedArguments[#usesAllowed] as int,
          pending: 0,
          completed: 0,
        ));
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Token'),
      'customtok',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Uses allowed'),
      '5',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final captured = verify(repo.createToken(
      token: captureAnyNamed('token'),
      length: anyNamed('length'),
      usesAllowed: captureAnyNamed('usesAllowed'),
      expiryTime: captureAnyNamed('expiryTime'),
    )).captured;
    expect(captured[0], 'customtok');
    expect(captured[1], 5);
    final expiry = captured[2] as DateTime;
    final expected = DateTime.now().add(const Duration(hours: 24));
    expect(expiry.difference(expected).abs(), lessThan(const Duration(minutes: 1)));
    expect(find.textContaining('Token: customtok'), findsOneWidget);
  });

  testWidgets('blank token defers to the length field', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');
    when(repo.createToken(
      token: anyNamed('token'),
      length: anyNamed('length'),
      usesAllowed: anyNamed('usesAllowed'),
      expiryTime: anyNamed('expiryTime'),
    )).thenAnswer((_) async => const KoheraRegistrationToken(
          token: 'srvgen',
          usesAllowed: 1,
          pending: 0,
          completed: 0,
        ));
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Token'), '');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Length'),
      '24',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final captured = verify(repo.createToken(
      token: captureAnyNamed('token'),
      length: captureAnyNamed('length'),
      usesAllowed: anyNamed('usesAllowed'),
      expiryTime: anyNamed('expiryTime'),
    )).captured;
    expect(captured[0], isNull);
    expect(captured[1], 24);
  });

  testWidgets('invalid uses blocks saving', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    await pumpScreen(tester);

    await tester.tap(find.text('Generate invite'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Uses allowed'),
      '0',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Enter at least 1 use'), findsOneWidget);
    verifyNever(repo.createToken(
      token: anyNamed('token'),
      length: anyNamed('length'),
      usesAllowed: anyNamed('usesAllowed'),
      expiryTime: anyNamed('expiryTime'),
    ));
  });

  testWidgets('tapping a token copies it', (tester) async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [token]);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') return null;
        return null;
      },
    );
    await pumpScreen(tester);

    await tester.tap(find.text('tok123'));
    await tester.pumpAndSettle();

    expect(find.text('Token copied'), findsOneWidget);
  });
}
