import 'dart:convert';

import 'credential_store.dart';
import 'easytier_pro_account.dart';

/// Built-in defaults so a fresh install only needs a tap: the owner's EasyTier
/// Pro config server, the shared discovery peer, and an overlay address.
abstract final class EasytierDefaults {
  static const String configServer =
      'tcp://et-web.console.easytier.net:22020/etk_2bb67f5d4dfea6fe6c26f80a6e7be4d27470b078d777637f';
  static const String peers = 'udp://114.66.54.139:11010';
  static const String ipv4 = '10.144.0.20/16';
  static const String hostname = 'ares-android';
}

/// Non-secret embedded-EasyTier options plus the network secret. The whole
/// object is stored in the same Keystore-backed namespace as other connection
/// credentials and never crosses SavedConnection.toMap or configuration exports.
final class EasytierConnectionSettings {
  const EasytierConnectionSettings({
    this.enabled = false,
    this.mode = EasytierMode.configServer,
    this.configServer = EasytierDefaults.configServer,
    this.machineId = '',
    this.secureMode = true,
    this.networkName = '',
    this.networkSecret = '',
    this.hostname = EasytierDefaults.hostname,
    this.ipv4 = EasytierDefaults.ipv4,
    this.peers = EasytierDefaults.peers,
  });

  final bool enabled;

  /// `config_server` (EasyTier Pro console) or `manual` (network name/secret).
  final String mode;
  final String configServer;
  final String machineId;
  final bool secureMode;
  final String networkName;
  final String networkSecret;
  final String hostname;
  final String ipv4;

  /// Newline- or comma-separated peer URIs, e.g. `tcp://host:11010`.
  final String peers;

  bool get isConfigServer => mode == EasytierMode.configServer;

  List<String> get peerList => peers
      .split(RegExp(r'[\s,]+'))
      .map((peer) => peer.trim())
      .where((peer) => peer.isNotEmpty)
      .toList(growable: false);

  /// Peers handed to the embedded node. Every `udp://` peer also gets a
  /// `tcp://` sibling for the same endpoint so a network that blocks or
  /// throttles UDP still brings the overlay up over TCP (the core keeps
  /// whichever path works). The stored/UI string stays what the owner entered.
  List<String> get nativePeerList {
    final peers = peerList;
    final seen = peers.toSet();
    final expanded = <String>[...peers];
    for (final peer in peers) {
      final uri = Uri.tryParse(peer);
      if (uri == null || uri.scheme.toLowerCase() != 'udp') continue;
      final tcp = 'tcp://${uri.authority}${uri.path}';
      if (seen.add(tcp)) expanded.add(tcp);
    }
    return expanded;
  }

  Map<String, Object> toJson() => <String, Object>{
    'enabled': enabled,
    'mode': mode,
    'config_server': configServer,
    'machine_id': machineId,
    'secure_mode': secureMode,
    'network_name': networkName,
    'network_secret': networkSecret,
    'hostname': hostname,
    'ipv4': ipv4,
    'peers': peers,
  };

  /// The native start payload. Never logged or persisted outside the secure
  /// store.
  Map<String, Object> toNativeConfig() => <String, Object>{
    'mode': mode,
    'config_server': configServer,
    'machine_id': machineId,
    'secure_mode': secureMode,
    'network_name': networkName,
    'network_secret': networkSecret,
    'hostname': hostname,
    'ipv4': ipv4,
    'peers': nativePeerList,
  };

  factory EasytierConnectionSettings.fromJson(Map<String, dynamic> json) {
    final settings = EasytierConnectionSettings(
      enabled: json['enabled'] == true,
      mode: (json['mode'] as String?)?.trim() ?? EasytierMode.configServer,
      configServer:
          (json['config_server'] as String?)?.trim() ??
          EasytierDefaults.configServer,
      machineId: (json['machine_id'] as String?)?.trim() ?? '',
      secureMode: json['secure_mode'] != false,
      networkName: (json['network_name'] as String?)?.trim() ?? '',
      networkSecret: json['network_secret'] as String? ?? '',
      hostname:
          (json['hostname'] as String?)?.trim() ?? EasytierDefaults.hostname,
      ipv4: (json['ipv4'] as String?)?.trim() ?? EasytierDefaults.ipv4,
      peers: (json['peers'] as String?)?.trim() ?? EasytierDefaults.peers,
    );
    settings.validate();
    return settings;
  }

  static final RegExp _hostnameLabel = RegExp(
    r'^[A-Za-z0-9](?:[A-Za-z0-9_.-]{0,61}[A-Za-z0-9])?$',
  );
  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _ipv4Prefix = RegExp(
    r'^(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)/(?:3[0-2]|[12]?\d)$',
  );

  void validate() {
    if (!_hostnameLabel.hasMatch(hostname)) {
      throw const FormatException('Invalid EasyTier hostname');
    }
    if (mode != EasytierMode.configServer && mode != EasytierMode.manual) {
      throw const FormatException('Invalid EasyTier mode');
    }
    if (!enabled && (machineId.isEmpty || configServer.isEmpty)) return;
    if (isConfigServer) {
      if (!configServer.startsWith('tcp://') &&
          !configServer.startsWith('udp://')) {
        throw const FormatException('Invalid EasyTier config server');
      }
      if (!_uuid.hasMatch(machineId)) {
        throw const FormatException('Invalid EasyTier machine ID');
      }
      return;
    }
    if (networkName.isEmpty) {
      throw const FormatException('EasyTier network name is required');
    }
    if (!_ipv4Prefix.hasMatch(ipv4)) {
      throw const FormatException('Invalid EasyTier virtual IPv4');
    }
    for (final peer in peerList) {
      final uri = Uri.tryParse(peer);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
        throw const FormatException('Invalid EasyTier peer');
      }
    }
  }
}

abstract final class EasytierMode {
  static const String configServer = 'config_server';
  static const String manual = 'manual';
}

final class EasytierStoredSettings {
  const EasytierStoredSettings({required this.settings});

  final EasytierConnectionSettings settings;

  String get maskedSecret =>
      settings.networkSecret.isEmpty ? '' : '••••••••••••';
}

/// Per-connection EasyTier settings in the connection credential namespace.
final class EasytierSettingsStore {
  EasytierSettingsStore(this._credentials);

  static const String _prefix = 'connection_easytier_v1.';
  final CredentialStore _credentials;

  String _key(String connectionId) {
    final id = base64Url.encode(utf8.encode(connectionId)).replaceAll('=', '');
    return '$_prefix$id';
  }

  Future<EasytierStoredSettings> read(String connectionId) async {
    final raw = await _credentials.read(_key(connectionId));
    if (raw == null) {
      return const EasytierStoredSettings(
        settings: EasytierConnectionSettings(),
      );
    }
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return EasytierStoredSettings(
        settings: EasytierConnectionSettings.fromJson(
          Map<String, dynamic>.from(json['settings'] as Map),
        ),
      );
    } catch (_) {
      throw const CredentialStorageException(
        'Embedded EasyTier settings could not be read safely.',
      );
    }
  }

  Future<void> write(
    String connectionId,
    EasytierConnectionSettings settings,
  ) async {
    settings.validate();
    final encoded = jsonEncode(<String, Object>{
      'settings': settings.toJson(),
    });
    final key = _key(connectionId);
    await _credentials.write(key, encoded);
    if (await _credentials.read(key) != encoded) {
      throw const CredentialStorageException(
        'Embedded EasyTier settings could not be verified safely.',
      );
    }
  }

  Future<void> clear(String connectionId) async {
    final key = _key(connectionId);
    await _credentials.delete(key);
    if (await _credentials.read(key) != null) {
      throw const CredentialStorageException(
        'Embedded EasyTier settings could not be cleared safely.',
      );
    }
  }

  Future<String?> snapshotForRestore(String connectionId) =>
      _credentials.read(_key(connectionId));

  // Console account session for this connection's EasyTier Pro sign-in: lets a
  // later start retry joining the workspace network without a new web login.
  String _proKey(String connectionId) => 'connection_easytier_pro_v1.'
      '${base64Url.encode(utf8.encode(connectionId)).replaceAll('=', '')}';

  Future<EasytierProSession?> readProSession(String connectionId) async {
    final raw = await _credentials.read(_proKey(connectionId));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final tenantId = json['tenant_id'] as String? ?? '';
      final configServer = json['config_server'] as String? ?? '';
      final accessToken = json['access_token'] as String? ?? '';
      final bootstrapToken = json['bootstrap_token'] as String? ?? '';
      if (tenantId.isEmpty ||
          configServer.isEmpty ||
          accessToken.isEmpty ||
          bootstrapToken.isEmpty) {
        return null;
      }
      final rawPeers = json['peers'];
      return EasytierProSession(
        tenantId: tenantId,
        tenantName: json['tenant_name'] as String? ?? '',
        bootstrapToken: bootstrapToken,
        configServer: configServer,
        accessToken: accessToken,
        peers: rawPeers is List
            ? rawPeers.whereType<String>().toList(growable: false)
            : const <String>[],
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> writeProSession(
    String connectionId,
    EasytierProSession session,
  ) async {
    await _credentials.write(
      _proKey(connectionId),
      jsonEncode(<String, Object>{
        'tenant_id': session.tenantId,
        'tenant_name': session.tenantName,
        'bootstrap_token': session.bootstrapToken,
        'config_server': session.configServer,
        'access_token': session.accessToken,
        if (session.peers.isNotEmpty) 'peers': session.peers,
      }),
    );
  }

  Future<void> clearProSession(String connectionId) async {
    await _credentials.delete(_proKey(connectionId));
  }

  Future<void> restoreSnapshot(String connectionId, String? encoded) async {
    final key = _key(connectionId);
    if (encoded == null) {
      await _credentials.delete(key);
    } else {
      await _credentials.write(key, encoded);
    }
    if (await _credentials.read(key) != encoded) {
      throw const CredentialStorageException(
        'Embedded EasyTier settings could not be restored safely.',
      );
    }
  }
}
