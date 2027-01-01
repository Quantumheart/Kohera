import 'package:flutter_test/flutter_test.dart';
import 'package:kohera/core/services/server_admin_service.dart';
import 'package:kohera/features/settings/widgets/invites_settings_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import 'invites_settings_tile_test.mocks.dart';

@GenerateNiceMocks([MockSpec<ServerAdminService>()])
void main() {
  late MockServerAdminService service;

  setUp(() {
    service = MockServerAdminService();
  });

  Future<void> pumpTile(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChangeNotifierProvider<ServerAdminService>.value(
            value: service,
            child: const InvitesSettingsTile(),
          ),
        ),
      ),
    );
  }

  testWidgets('renders the tile for server admins', (tester) async {
    when(service.isServerAdmin).thenReturn(true);
    await pumpTile(tester);

    expect(find.text('Invites'), findsOneWidget);
    expect(find.text('Invite people to this server'), findsOneWidget);
  });

  testWidgets('renders nothing for non-admins', (tester) async {
    when(service.isServerAdmin).thenReturn(false);
    await pumpTile(tester);

    expect(find.text('Invites'), findsNothing);
  });

  testWidgets('reacts to admin state changes', (tester) async {
    when(service.isServerAdmin).thenReturn(false);
    await pumpTile(tester);
    expect(find.text('Invites'), findsNothing);

    final listener = verify(service.addListener(captureAny)).captured.last
        as void Function();
    when(service.isServerAdmin).thenReturn(true);
    listener();
    await tester.pump();

    expect(find.text('Invites'), findsOneWidget);
  });
}
