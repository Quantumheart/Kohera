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
