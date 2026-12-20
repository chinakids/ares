import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../services/connection_manager.dart';
import '../services/easytier_native.dart';
import '../services/easytier_pro_account.dart';
import 'easytier_pro_login_block.dart';
import '../services/easytier_runtime.dart';
import '../services/easytier_settings.dart';

/// User-facing, per-connection embedded-EasyTier controls. Enabling persists
/// the opt-in and starts the in-process node; an error never becomes a success
/// state and never falls back to direct networking.
final class EasytierConnectionCard extends StatefulWidget {
  const EasytierConnectionCard({
    required this.connection,
    required this.connectionManager,
    this.runtime,
    this.onConnectionChanged,
    super.key,
  });

  final SavedConnection connection;
  final ConnectionManager connectionManager;
  final EasytierRuntime? runtime;
  final ValueChanged<SavedConnection>? onConnectionChanged;

  @override
  State<EasytierConnectionCard> createState() => _EasytierConnectionCardState();
}

class _EasytierConnectionCardState extends State<EasytierConnectionCard> {
  late SavedConnection _connection = widget.connection;
  late final EasytierRuntime _runtime =
      widget.runtime ?? EasytierRuntime.instance;
  late final TextEditingController _configServer = TextEditingController();
  late final TextEditingController _machineId = TextEditingController();
  late final TextEditingController _networkName = TextEditingController();
  late final TextEditingController _networkSecret = TextEditingController();
  late final TextEditingController _hostname = TextEditingController();
  late final TextEditingController _ipv4 = TextEditingController();
  late final TextEditingController _peers = TextEditingController();
  EasytierStoredSettings _stored = const EasytierStoredSettings(
    settings: EasytierConnectionSettings(),
  );
  EasytierNodeStatus? _status;
  final EasytierProLoginController _proLogin = EasytierProLoginController(
    openUrl: (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
  );
  bool _proApplied = false;
  String _mode = EasytierMode.configServer;
  bool _secureMode = true;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _proLogin.addListener(_onProLogin);
    _load();
  }

  void _onProLogin() {
    final session = _proLogin.session;
    if (session == null || _proApplied || !mounted) return;
    _proApplied = true;
    setState(() {
      _configServer.text = session.configServer;
      if (session.peers.isNotEmpty) {
        _peers.text = session.peers.join('\n');
      }
      if (_machineId.text.trim().isEmpty) {
        _machineId.text = const Uuid().v4();
      }
    });
    unawaited(
      widget.connectionManager
          .saveEasytierProSession(_connection.id, session)
          .catchError((Object _) {}),
    );
  }

  Future<void> _load() async {
    try {
      final stored = await widget.connectionManager.readEasytierSettings(
        _connection.id,
      );
      if (!mounted) return;
      setState(() {
        _stored = stored;
        final s = stored.settings;
        _mode = s.mode;
        _secureMode = s.secureMode;
        _configServer.text = s.configServer;
        _machineId.text = s.machineId.isEmpty
            ? const Uuid().v4()
            : s.machineId;
        _networkName.text = s.networkName;
        _networkSecret.text = s.networkSecret;
        _hostname.text = s.hostname;
        _ipv4.text = s.ipv4;
        _peers.text = s.peers;
        _status = _currentStatus();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = context.sharedL10n.easytier_operation_failed;
        _loading = false;
      });
    }
  }

  EasytierNodeStatus _currentStatus() {
    final service = _runtime.service;
    if (!_runtime.nativeSupportPresent || service == null) {
      return const EasytierNodeStatus(state: 'unavailable');
    }
    if (service.activeConnectionId == _connection.id) return service.status;
    return const EasytierNodeStatus(state: 'stopped');
  }

  EasytierConnectionSettings _settings(bool enabled) =>
      EasytierConnectionSettings(
        enabled: enabled,
        mode: _mode,
        configServer: _configServer.text.trim(),
        machineId: _machineId.text.trim(),
        secureMode: _secureMode,
        networkName: _networkName.text.trim(),
        networkSecret: _networkSecret.text.trim(),
        hostname: _hostname.text.trim(),
        ipv4: _ipv4.text.trim(),
        peers: _peers.text.trim(),
      );

  Future<void> _setEnabled(bool enabled) async {
    if (_busy || (enabled && !_runtime.nativeSupportPresent)) return;
    late final EasytierConnectionSettings settings;
    try {
      settings = _settings(enabled);
      settings.validate();
    } catch (_) {
      setState(() => _error = context.sharedL10n.easytier_validation);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    SavedConnection? changed;
    try {
      if (!enabled) await _runtime.stop(_connection.id);
      var updated = await widget.connectionManager.updateEasytierConfiguration(
        _connection.id,
        settings,
      );
      changed = updated;
      EasytierNodeStatus status = const EasytierNodeStatus(state: 'stopped');
      if (enabled) {
        final startFuture = _runtime.start(updated);
        final proSession =
            _proLogin.session ??
            await widget.connectionManager
                .readEasytierProSession(updated.id)
                .catchError((Object _) => null);
        if (proSession != null) {
          try {
            await _proLogin.client.ensureJoined(
              proSession,
              settings.machineId,
            );
          } catch (_) {
            // Joining a network is best effort; the console can join later.
          }
        }
        status = await startFuture;
      }
      final stored = await widget.connectionManager.readEasytierSettings(
        updated.id,
      );
      if (!mounted) return;
      setState(() {
        _connection = updated;
        _stored = stored;
        _status = status;
        _busy = false;
        if (status.lastError == 'start_timeout') {
          _error = context.sharedL10n.easytier_config_server_failed;
        }
      });
      widget.onConnectionChanged?.call(updated);
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() {
        if (changed != null) _connection = changed;
        _status = _currentStatus();
        _error = error.message;
        _busy = false;
      });
      if (changed != null) widget.onConnectionChanged?.call(changed);
    } on CredentialStorageException catch (error) {
      if (!mounted) return;
      setState(() {
        if (changed != null) _connection = changed;
        _error = error.message;
        _busy = false;
      });
      if (changed != null) widget.onConnectionChanged?.call(changed);
    } on FormatException {
      if (!mounted) return;
      setState(() {
        if (changed != null) _connection = changed;
        _error = context.sharedL10n.easytier_validation;
        _busy = false;
      });
      if (changed != null) widget.onConnectionChanged?.call(changed);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (changed != null) _connection = changed;
        _status = _currentStatus();
        _error = context.sharedL10n.easytier_operation_failed;
        _busy = false;
      });
      if (changed != null) widget.onConnectionChanged?.call(changed);
    }
  }

  Future<void> _retry() async {
    if (_busy || !_connection.easytierEnabled) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _runtime.start(_connection);
      if (!mounted) return;
      setState(() {
        _status = status;
        _busy = false;
        if (status.lastError == 'start_timeout') {
          _error = context.sharedL10n.easytier_config_server_failed;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _currentStatus();
        _error = context.sharedL10n.easytier_operation_failed;
        _busy = false;
      });
    }
  }

  @override
  void dispose() {
    _proLogin.removeListener(_onProLogin);
    _proLogin.cancel();
    _proLogin.dispose();
    _configServer.dispose();
    _machineId.dispose();
    _networkName.dispose();
    _networkSecret.dispose();
    _hostname.dispose();
    _ipv4.dispose();
    _peers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.sharedL10n;
    final supported = _runtime.nativeSupportPresent;
    final unsupported = EasytierRuntime.unsupportedReason(_connection);
    final enabled = _connection.easytierEnabled;
    final editable = supported && !enabled && !_busy;
    final status = _status ?? _currentStatus();
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String stateLabel(String state) => switch (state) {
      'running' => zh ? '运行中' : 'running',
      'starting' => zh ? '启动中' : 'starting',
      'stopping' => zh ? '停止中' : 'stopping',
      'stopped' => zh ? '已停止' : 'stopped',
      'disabled' => zh ? '未启用' : 'disabled',
      'error' => zh ? '启动失败' : 'error',
      'unavailable' => zh ? '不可用' : 'unavailable',
      _ => state,
    };
    final statusText = <String>[
      stateLabel(status.state),
      if (status.virtualIp.isNotEmpty) status.virtualIp,
      if (status.lastError != null) status.lastError!,
      if (status.dialError != null) status.dialError!,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const Divider(height: 24),
        Text(l10n.easytier_title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l10n.easytier_subtitle, style: const TextStyle(fontSize: 12)),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(12),
            child: LinearProgressIndicator(),
          )
        else ...<Widget>[
          if (!supported)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.easytier_unavailable,
                key: const Key('easytier_unavailable'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (unsupported != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(unsupported),
            ),
          SwitchListTile(
            key: const Key('connection_easytier_toggle'),
            contentPadding: EdgeInsets.zero,
            value: enabled,
            title: Text(l10n.easytier_enable),
            onChanged: unsupported != null || _busy || (!supported && !enabled)
                ? null
                : _setEnabled,
          ),
          SegmentedButton<String>(
            key: const Key('easytier_mode_selector'),
            segments: <ButtonSegment<String>>[
              ButtonSegment<String>(
                value: EasytierMode.configServer,
                label: Text(l10n.easytier_mode_config_server),
              ),
              ButtonSegment<String>(
                value: EasytierMode.manual,
                label: Text(l10n.easytier_mode_manual),
              ),
            ],
            selected: <String>{_mode},
            onSelectionChanged: editable
                ? (selection) => setState(() => _mode = selection.first)
                : null,
          ),
          const SizedBox(height: 12),
          if (_mode == EasytierMode.configServer) ...<Widget>[
            EasytierProLoginBlock(login: _proLogin, enabled: editable),
            const SizedBox(height: 8),
            Text(
              l10n.easytier_manual_hint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            ExpansionTile(
              key: const Key('easytier_advanced'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(
                l10n.easytier_advanced,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              children: <Widget>[
                TextField(
                  key: const Key('easytier_config_server_field'),
                  controller: _configServer,
                  enabled: editable,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: l10n.easytier_config_server,
                    hintText: l10n.easytier_config_server_hint,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('easytier_machine_id_field'),
                  controller: _machineId,
                  enabled: editable,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: l10n.easytier_machine_id,
                    hintText: l10n.easytier_machine_id_hint,
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('easytier_generate_machine_id_button'),
                    onPressed: editable
                        ? () =>
                              setState(() => _machineId.text = const Uuid().v4())
                        : null,
                    icon: const Icon(Icons.casino_outlined),
                    label: Text(l10n.easytier_generate_machine_id),
                  ),
                ),
                SwitchListTile(
                  key: const Key('easytier_secure_mode_toggle'),
                  contentPadding: EdgeInsets.zero,
                  value: _secureMode,
                  title: Text(l10n.easytier_secure_mode),
                  onChanged: editable
                      ? (value) => setState(() => _secureMode = value)
                      : null,
                ),
              ],
            ),
          ] else ...<Widget>[
            TextField(
              key: const Key('easytier_network_name_field'),
              controller: _networkName,
              enabled: editable,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l10n.easytier_network_name,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('easytier_network_secret_field'),
              controller: _networkSecret,
              enabled: editable,
              autocorrect: false,
              obscureText: true,
              decoration: InputDecoration(
                labelText: l10n.easytier_network_secret,
                hintText: _stored.settings.networkSecret.isEmpty
                    ? null
                    : '${l10n.easytier_network_secret_masked}${_stored.maskedSecret}',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('easytier_ipv4_field'),
              controller: _ipv4,
              enabled: editable,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l10n.easytier_ipv4,
                hintText: l10n.easytier_ipv4_hint,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('easytier_peers_field'),
              controller: _peers,
              enabled: editable,
              autocorrect: false,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: l10n.easytier_peers,
                hintText: l10n.easytier_peers_hint,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('easytier_hostname_field'),
            controller: _hostname,
            enabled: editable,
            autocorrect: false,
            decoration: InputDecoration(labelText: l10n.easytier_hostname),
          ),
          const SizedBox(height: 8),
          Text(
            '${l10n.easytier_status}: $statusText',
            key: const Key('easytier_status_text'),
          ),
          if (enabled && !status.isRunning)
            TextButton.icon(
              key: const Key('easytier_retry_button'),
              onPressed: supported && !_busy ? _retry : null,
              icon: const Icon(Icons.refresh),
              label: Text(l10n.easytier_retry),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('easytier_error_text'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 8),
          Text(l10n.easytier_guidance, style: const TextStyle(fontSize: 12)),
        ],
      ],
    );
  }
}
