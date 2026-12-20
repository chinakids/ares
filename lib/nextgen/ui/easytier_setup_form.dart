import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';
import '../../core/services/easytier_native.dart';
import '../../core/services/easytier_pro_account.dart';
import '../../core/services/easytier_settings.dart';
import '../../core/widgets/easytier_pro_login_block.dart';
import '../theme/nextgen_theme.dart';
import 'widgets.dart';

/// Pure form: painting/selecting it never reads credentials or starts a node.
/// Shown on the first-connection screen below the dashboard address, next to
/// the embedded-Tailscale setup form.
class NgEasytierSetupForm extends StatelessWidget {
  const NgEasytierSetupForm({
    super.key,
    required this.available,
    required this.mode,
    required this.onMode,
    required this.proLogin,
    required this.configServer,
    required this.machineId,
    required this.secureMode,
    required this.onSecureMode,
    required this.onGenerateMachineId,
    required this.networkName,
    required this.networkSecret,
    required this.ipv4,
    required this.peers,
    required this.hostname,
    required this.busy,
    required this.onConnect,
    required this.onCancel,
    this.nodeStatus,
    this.canContinue = false,
    this.onContinue,
    this.onRetry,
    this.error,
  });

  final bool available;
  final String mode;
  final ValueChanged<String> onMode;
  final EasytierProLoginController proLogin;
  final TextEditingController configServer;
  final TextEditingController machineId;
  final bool secureMode;
  final ValueChanged<bool> onSecureMode;
  final VoidCallback onGenerateMachineId;
  final TextEditingController networkName;
  final TextEditingController networkSecret;
  final TextEditingController ipv4;
  final TextEditingController peers;
  final TextEditingController hostname;
  final bool busy;
  final VoidCallback onConnect;
  final VoidCallback onCancel;
  final EasytierNodeStatus? nodeStatus;
  final bool canContinue;
  final VoidCallback? onContinue;
  final VoidCallback? onRetry;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = NgColors.of(context);
    final isConfigServer = mode == EasytierMode.configServer;
    return NgCard(
      key: const Key('easytier-setup-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.easytier_title, style: NgType.title.copyWith(color: c.text)),
          const SizedBox(height: 8),
          Text(
            available ? l.easytier_setup_hint : l.easytier_unavailable,
            style: NgType.bodySmall.copyWith(color: c.text2),
          ),
          if (available) ...[
            const SizedBox(height: 16),
            AbsorbPointer(
              absorbing: busy,
              child: Column(
                children: [
                  SegmentedButton<String>(
                    key: const Key('easytier-setup-mode'),
                    segments: <ButtonSegment<String>>[
                      ButtonSegment<String>(
                        value: EasytierMode.configServer,
                        label: Text(l.easytier_mode_config_server),
                      ),
                      ButtonSegment<String>(
                        value: EasytierMode.manual,
                        label: Text(l.easytier_mode_manual),
                      ),
                    ],
                    selected: <String>{mode},
                    onSelectionChanged: (selection) =>
                        onMode(selection.first),
                  ),
                  const SizedBox(height: 12),
                  if (isConfigServer) ...[
                    EasytierProLoginBlock(login: proLogin, enabled: !busy),
                    const SizedBox(height: 8),
                    Text(
                      l.easytier_manual_hint,
                      style: NgType.bodySmall.copyWith(color: c.text3),
                    ),
                    ExpansionTile(
                      key: const Key('easytier-setup-advanced'),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      title: Text(
                        l.easytier_advanced,
                        style: NgType.bodySmall.copyWith(color: c.text2),
                      ),
                      children: [
                        NgField(
                          key: const Key('easytier-setup-config-server'),
                          controller: configServer,
                          label: l.easytier_config_server,
                          hint: l.easytier_config_server_hint,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 12),
                        NgField(
                          key: const Key('easytier-setup-machine-id'),
                          controller: machineId,
                          label: l.easytier_machine_id,
                          hint: l.easytier_machine_id_hint,
                          textInputAction: TextInputAction.next,
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const Key('easytier-setup-generate-id'),
                            onPressed: busy ? null : onGenerateMachineId,
                            icon: const Icon(Icons.casino_outlined),
                            label: Text(l.easytier_generate_machine_id),
                          ),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l.easytier_secure_mode),
                          value: secureMode,
                          onChanged: busy ? null : onSecureMode,
                        ),
                      ],
                    ),
                  ] else ...[
                    NgField(
                      key: const Key('easytier-setup-network-name'),
                      controller: networkName,
                      label: l.easytier_network_name,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),
                    NgField(
                      key: const Key('easytier-setup-network-secret'),
                      controller: networkSecret,
                      label: l.easytier_network_secret,
                      obscure: true,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),
                    NgField(
                      key: const Key('easytier-setup-ipv4'),
                      controller: ipv4,
                      label: l.easytier_ipv4,
                      hint: l.easytier_ipv4_hint,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),
                    NgField(
                      key: const Key('easytier-setup-peers'),
                      controller: peers,
                      label: l.easytier_peers,
                      hint: l.easytier_peers_hint,
                      textInputAction: TextInputAction.next,
                    ),
                  ],
                  const SizedBox(height: 12),
                  NgField(
                    key: const Key('easytier-setup-hostname'),
                    controller: hostname,
                    label: l.easytier_hostname,
                    textInputAction: TextInputAction.done,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (nodeStatus != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${l.easytier_status}: '
                        '${<String>[
                          l.easytierStateLabel(nodeStatus!.state),
                          if (nodeStatus!.virtualIp.isNotEmpty)
                            nodeStatus!.virtualIp,
                          if (nodeStatus!.lastError != null)
                            nodeStatus!.lastError!,
                          if (nodeStatus!.dialError != null)
                            nodeStatus!.dialError!,
                        ].join(' · ')}',
                        key: const Key('easytier-setup-status'),
                        style: NgType.bodySmall.copyWith(color: c.text2),
                      ),
                    ),
                    if (!busy && onRetry != null)
                      TextButton.icon(
                        key: const Key('easytier-setup-retry'),
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(l.easytier_retry),
                      ),
                  ],
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  error!,
                  key: const Key('easytier-setup-error'),
                  style: NgType.bodySmall.copyWith(color: c.danger),
                ),
              ),
            if (busy)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    l.ng_connecting,
                    style: NgType.bodySmall.copyWith(color: c.text2),
                  ),
                ),
              ),
            NgPrimaryButton(
              key: const Key('easytier-setup-connect'),
              label: busy ? l.ng_connecting : l.easytier_connect,
              busy: busy,
              onPressed: busy ? null : onConnect,
            ),
            if (canContinue && onContinue != null) ...[
              const SizedBox(height: 8),
              NgPrimaryButton(
                key: const Key('easytier-setup-continue'),
                label: l.ng_continue_to_sign_in,
                onPressed: busy ? null : onContinue,
              ),
            ],
          ],
          TextButton(
            key: const Key('easytier-setup-cancel'),
            onPressed: onCancel,
            child: Text(l.easytier_cancel),
          ),
        ],
      ),
    );
  }
}

