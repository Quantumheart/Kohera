import 'package:flutter/services.dart';
import 'package:kohera/core/extensions/context_extension.dart';
import 'package:kohera/core/utils/confirm_dialog.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/features/home/screens/home_shell.dart';
import 'package:kohera/features/settings/services/invite_link.dart';
import 'package:kohera/features/settings/services/invites_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

/// Lists the server's registration tokens for server admins, with generate,
/// copy, and revoke actions.
class InvitesScreen extends StatelessWidget {
  const InvitesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<InvitesController>();
    return Scaffold(
      appBar: AppBar(title: const Text('Invites')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _generate(context),
        icon: const Icon(Icons.add),
        label: const Text('Generate invite'),
      ),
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

  Future<void> _generate(BuildContext context) async {
    final controller = context.read<InvitesController>();
    final token = await controller.generate();
    if (!context.mounted) return;
    if (token == null) {
      context.showSnack('Could not create invite');
      return;
    }
    final server = controller.homeserverUrl;
    if (server == null) {
      context.showSnack('No homeserver configured');
      return;
    }
    final link = buildInviteLink(server: server, token: token.token);
    final isNarrow =
        MediaQuery.sizeOf(context).width < HomeShell.wideBreakpoint;
    if (isNarrow) {
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => _InviteResult(link: link, token: token.token),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: _InviteResult(link: link, token: token.token),
          ),
        ),
      );
    }
  }
}

/// Invite generation result: the deep link, the raw token, and share/copy
/// actions. Shown as a bottom sheet on narrow screens and a dialog on wide
/// screens. Shared text carries both so invitees without the app installed
/// can still use the token.
class _InviteResult extends StatelessWidget {
  const _InviteResult({required this.link, required this.token});

  final String link;
  final String token;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Invite ready', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            SelectableText(link, style: const TextStyle(fontFamily: 'monospace')),
            const SizedBox(height: 12),
            SelectableText(
              'Token: $token',
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (context.mounted) {
                        context.showSnack('Link copied');
                      }
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy link'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(
                        text: 'Join my Matrix server: $link\n\n'
                            'If the link does not open, enter this token '
                            'during signup: $token',
                      ),
                    ),
                    icon: const Icon(Icons.share),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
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
