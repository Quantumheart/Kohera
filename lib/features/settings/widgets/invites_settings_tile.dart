import 'package:kohera/core/routing/nav_helper.dart';
import 'package:kohera/core/routing/route_names.dart';
import 'package:kohera/core/services/server_admin_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// Settings tile linking to the invites screen. Renders nothing unless the
/// signed-in account is a Synapse server admin.
class InvitesSettingsTile extends StatelessWidget {
  const InvitesSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.select<ServerAdminService, bool>(
      (service) => service.isServerAdmin,
    );
    if (!isAdmin) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(height: 1, indent: 56),
        ListTile(
          leading: const Icon(Icons.mail_outline),
          title: const Text('Invites'),
          subtitle: const Text('Invite people to this server'),
          onTap: () => context.pushOrGo(Routes.settingsInvites),
        ),
      ],
    );
  }
}
