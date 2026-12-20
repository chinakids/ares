import 'dart:convert';

import 'credential_store.dart';

/// Non-secret embedded-EasyTier options plus the network secret. The whole
/// object is stored in the same Keystore-backed namespace as other connection
/// credentials and never crosses SavedConnection.toMap or configuration exports.
final class EasytierConnectionSettings {
  const EasytierConnectionSettings({
    this.enabled = false,
    this.mode = EasytierMode.configServer,
    this.configServer = '',
    this.machineId = '',
    this.secureMode = true,
    this.networkName = '',
    this.networkSecret = '',
    this.hostname = 'ares-android',
    this.ipv4 = '',
    this.peers = '',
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
    'peers': peerList,
  };

  factory EasytierConnectionSettings.fromJson(Map<String, dynamic> json) {
    final settings = EasytierConnectionSettings(
      enabled: json['enabled'] == true,
      mode: (json['mode'] as String?)?.trim() ?? EasytierMode.configServer,
      configServer: (json['config_server'] as String?)?.trim() ?? '',
      machineId: (json['machine_id'] as String?)?.trim() ?? '',
      secureMode: json['secure_mode'] != false,
      networkName: (json['network_name'] as String?)?.trim() ?? '',
      networkSecret: json['network_secret'] as String? ?? '',
      hostname: (json['hostname'] as String?)?.trim() ?? 'ares-android',
      ipv4: (json['ipv4'] as String?)?.trim() ?? '',
      peers: (json['peers'] as String?)?.trim() ?? '',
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
    if (!enabled && configServer.isEmpty && networkName.isEmpty) return;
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
