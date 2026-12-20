import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/easytier_pro_account.dart';

/// EasyTier Pro web sign-in block shared by the first-connection form and the
/// per-connection settings card: starts the OAuth device flow, shows the link
/// and code, and reports the resolved session.
class EasytierProLoginBlock extends StatelessWidget {
  const EasytierProLoginBlock({
    super.key,
    required this.login,
    this.enabled = true,
  });

  final EasytierProLoginController login;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: login,
      builder: (context, _) {
        final uri = login.verificationUri;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (uri != null && login.session == null && login.error == null) ...[
              Text(
                l.easytier_pro_login_waiting,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              SelectableText(
                uri,
                key: const Key('easytier-pro-login-uri'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.primary),
              ),
              if (login.userCode != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SelectableText(
                    '${l.easytier_pro_login_code}: ${login.userCode}',
                    key: const Key('easytier-pro-login-code'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l.easytier_pro_login_polling,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 4),
            ],
            if (login.session != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${l.easytier_pro_login_success} ${login.session!.tenantName}',
                  key: const Key('easytier-pro-login-success'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: scheme.primary),
                ),
              ),
            if (login.error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  const <String>{
                    'expired_token',
                    'access_denied',
                    'login_failed',
                  }.contains(login.error)
                      ? l.easytier_pro_login_failed
                      : l.easytier_pro_account_failed,
                  key: const Key('easytier-pro-login-error'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: scheme.error),
                ),
              ),
            if (login.busy)
              OutlinedButton.icon(
                key: const Key('easytier-pro-login-cancel'),
                onPressed: login.cancel,
                icon: const Icon(Icons.close),
                label: Text(l.easytier_pro_login_cancel),
              )
            else
              OutlinedButton.icon(
                key: const Key('easytier-pro-login-button'),
                onPressed: enabled ? login.login : null,
                icon: const Icon(Icons.login),
                label: Text(l.easytier_pro_login),
              ),
          ],
        );
      },
    );
  }
}
