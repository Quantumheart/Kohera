import 'package:flutter_test/flutter_test.dart';
import 'package:kohera/data/models/kohera_invite_exception.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/data/repositories/invite_repository.dart';
import 'package:kohera/features/settings/services/invites_controller.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'invites_controller_test.mocks.dart';

@GenerateNiceMocks([MockSpec<InviteRepository>()])
void main() {
  const tokenA = KoheraRegistrationToken(
    token: 'aaa',
    usesAllowed: 1,
    pending: 0,
    completed: 0,
  );
  const tokenB = KoheraRegistrationToken(
    token: 'bbb',
    pending: 2,
    completed: 1,
  );

  late MockInviteRepository repo;

  setUp(() {
    repo = MockInviteRepository();
  });

  Future<InvitesController> settledController() async {
    final controller = InvitesController(inviteRepository: repo);
    await pumpEventQueue();
    return controller;
  }

  test('loads tokens on creation', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [tokenA, tokenB]);

    final controller = await settledController();
    addTearDown(controller.dispose);

    expect(controller.state, InvitesState.ready);
    expect(controller.tokens, [tokenA, tokenB]);
  });

  test('empty list is a ready state', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => []);

    final controller = await settledController();
    addTearDown(controller.dispose);

    expect(controller.state, InvitesState.ready);
    expect(controller.tokens, isEmpty);
  });

  test('not-admin maps to a friendly error', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenThrow(const InviteNotAdminException());

    final controller = await settledController();
    addTearDown(controller.dispose);

    expect(controller.state, InvitesState.error);
    expect(controller.error, 'This account is not a server admin');
  });

  test('network failure maps to a friendly error', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenThrow(const InviteNetworkException());

    final controller = await settledController();
    addTearDown(controller.dispose);

    expect(controller.state, InvitesState.error);
    expect(controller.error, 'Could not reach server');
  });

  test('revoke deletes then refreshes the list', () async {
    var tokens = [tokenA, tokenB];
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => tokens);
    when(repo.deleteToken(any)).thenAnswer((_) async {
      tokens = [tokenB];
    });

    final controller = await settledController();
    addTearDown(controller.dispose);

    await controller.revoke('aaa');
    await pumpEventQueue();

    verify(repo.deleteToken('aaa'));
    expect(controller.state, InvitesState.ready);
    expect(controller.tokens, [tokenB]);
  });

  test('revoke of unknown token still refreshes', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => []);
    when(repo.deleteToken(any))
        .thenThrow(const InviteTokenNotFoundException());

    final controller = await settledController();
    addTearDown(controller.dispose);

    await controller.revoke('ghost');
    await pumpEventQueue();

    expect(controller.state, InvitesState.ready);
    expect(controller.error, isNull);
  });

  test('generate creates a token and refreshes the list', () async {
    var tokens = [tokenA];
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => tokens);
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenAnswer((_) async {
      tokens = [tokenA, tokenB];
      return tokenB;
    });

    final controller = await settledController();
    addTearDown(controller.dispose);

    final created = await controller.generate();

    verify(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime')));
    expect(created, tokenB);
    expect(controller.state, InvitesState.ready);
    expect(controller.tokens, [tokenA, tokenB]);
  });

  test('generate forwards parameters to the repository', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => []);
    when(repo.createToken(
      token: anyNamed('token'),
      length: anyNamed('length'),
      usesAllowed: anyNamed('usesAllowed'),
      expiryTime: anyNamed('expiryTime'),
    )).thenAnswer((_) async => tokenB);

    final controller = await settledController();
    addTearDown(controller.dispose);
    final expiry = DateTime.now().add(const Duration(hours: 2));

    await controller.generate(
      token: 'custom',
      usesAllowed: 3,
      expiryTime: expiry,
    );

    verify(repo.createToken(
      token: 'custom',
      length: anyNamed('length'),
      usesAllowed: 3,
      expiryTime: expiry,
    ));
  });

  test('generate failure returns null and keeps the list', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [tokenA]);
    when(repo.createToken(token: anyNamed('token'), length: anyNamed('length'), usesAllowed: anyNamed('usesAllowed'), expiryTime: anyNamed('expiryTime'))).thenThrow(const InviteNetworkException());

    final controller = await settledController();
    addTearDown(controller.dispose);

    final created = await controller.generate();

    expect(created, isNull);
    expect(controller.state, InvitesState.ready);
    expect(controller.tokens, [tokenA]);
  });

  test('generate passes through the repository homeserver', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => []);
    when(repo.homeserverUrl).thenReturn('https://matrix.example.org');

    final controller = await settledController();
    addTearDown(controller.dispose);

    expect(controller.homeserverUrl, 'https://matrix.example.org');
  });

  test('revoke network failure surfaces an error and keeps tokens', () async {
    when(repo.listTokens(valid: anyNamed('valid')))
        .thenAnswer((_) async => [tokenA]);
    when(repo.deleteToken(any)).thenThrow(const InviteNetworkException());

    final controller = await settledController();
    addTearDown(controller.dispose);

    await controller.revoke('aaa');

    expect(controller.state, InvitesState.error);
    expect(controller.error, 'Could not reach server');
    expect(controller.tokens, [tokenA]);
  });
}
