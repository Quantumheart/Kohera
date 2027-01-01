import 'package:flutter/services.dart';
import 'package:kohera/core/extensions/context_extension.dart';
import 'package:kohera/core/utils/confirm_dialog.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/features/settings/services/invites_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// Lists the server's registration tokens for server admins, with copy and
/// revoke actions. Invite generation lives in a follow-up.
class InvitesScreen extends StatelessWidget {
  const InvitesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<InvitesController>();
    return Scaffold(
      appBar: AppBar(title: const Text('Invites')),
      body: switch (controller.state) {
        InvitesState.loading => const Center(
            child: CircularProgressIndicator(),
          ),
        InvitesState.error => _ErrorView(
            message: controller.error ?? 'Something went wrong',
            onRetry: controller.refresh,
          ),
        InvitesState.ready => controller.tokens.isEmpty
            ? const _EmptyView()
            : _TokenList(tokens: controller.tokens),
      },
    );
  }
}

class _TokenList extends StatelessWidget {
  const _TokenList({required this.tokens});

  final List<KoheraRegistrationToken> tokens;

  @override
  Widget build(BuildContext context) {
    final controller = context.read<InvitesController>();
    return ListView.separated(
      itemCount: tokens.length,
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
      itemBuilder: (context, index) {
        final token = tokens[index];
        return ListTile(
          title: Text(
            token.token,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          subtitle: Text(_describe(token)),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: token.token));
            if (context.mounted) {
              context.showSnack('Token copied');
            }
          },
          trailing: IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Revoke token',
            onPressed: () async {
              final confirmed = await confirmDialog(
                context,
                title: 'Revoke invite?',
                message:
                    'The token ${token.token} will stop working immediately.',
                confirmLabel: 'Revoke',
                destructive: true,
              );
              if (confirmed) {
                await controller.revoke(token.token);
              }
            },
          ),
        );
      },
    );
  }

  static String _describe(KoheraRegistrationToken token) {
    final uses = switch (token.usesRemaining) {
      null => 'Unlimited uses',
      1 => '1 use remaining',
      final remaining => '$remaining uses remaining',
    };
    final expiry = switch (token.expiryTime) {
      null => 'never expires',
      _ when token.isExpired => 'expired',
      final time => 'expires ${_formatDate(time)}',
    };
    return '$uses · $expiry';
  }

  static String _formatDate(DateTime time) {
    final local = time.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Text('No active invites'),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
