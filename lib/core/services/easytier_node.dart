import 'dart:async';

import '../models/connection.dart';
import 'easytier_native.dart';
import 'easytier_settings.dart';
import 'tailnet_transport.dart';
import 'tls_client_factory.dart';

/// Process-wide embedded EasyTier node lifecycle. No global socket, route or
/// proxy is installed: only the active connection's REST and WebSocket clients
/// are pointed at the node's authenticated loopback SOCKS5 listener.
final class EasytierNodeService {
  EasytierNodeService({
    required this._backend,
    required EasytierSettingsStore settingsStore,
  }) : _settings = settingsStore;

  final EasytierNodeBackend _backend;
  final EasytierSettingsStore _settings;

  EasytierNodeStatus _status = const EasytierNodeStatus(state: 'stopped');
  String? _connectionId;
  String? _startingConnectionId;
  SavedConnection? _activeConnection;
  TailnetDialer? _dialer;
  bool _transitioning = false;
  int _lifecycleGeneration = 0;

  bool get lifecycleBusy => _transitioning;
  bool get hasOwner => _connectionId != null || _startingConnectionId != null;
  EasytierNodeStatus get status => _status;
  String? get activeConnectionId => _connectionId;
  bool ownsConnection(String connectionId) =>
      _connectionId == connectionId || _startingConnectionId == connectionId;
  bool isRunningFor(SavedConnection connection) =>
      _connectionId == connection.id &&
      _activeConnection?.host == connection.host &&
      _activeConnection?.port == connection.port &&
      _dialer != null;
  Future<EasytierStoredSettings> settingsFor(String connectionId) =>
      _settings.read(connectionId);

  static bool _sameSettings(
    EasytierConnectionSettings a,
    EasytierConnectionSettings b,
  ) =>
      a.enabled == b.enabled &&
      a.mode == b.mode &&
      a.configServer == b.configServer &&
      a.machineId == b.machineId &&
      a.secureMode == b.secureMode &&
      a.networkName == b.networkName &&
      a.networkSecret == b.networkSecret &&
      a.hostname == b.hostname &&
      a.ipv4 == b.ipv4 &&
      a.peers == b.peers;

  Future<EasytierNodeStatus> start(SavedConnection connection) async {
    if (_transitioning) {
      throw StateError('An embedded EasyTier lifecycle change is in progress');
    }
    if (_connectionId != null && _connectionId != connection.id) {
      throw StateError(
        'The embedded EasyTier node is already owned by another connection',
      );
    }
    if (_connectionId == connection.id && _dialer != null) {
      return _status;
    }
    _transitioning = true;
    final generation = ++_lifecycleGeneration;
    _startingConnectionId = connection.id;
    _status = const EasytierNodeStatus(state: 'starting');
    try {
      final stored = await _settings.read(connection.id);
      if (generation != _lifecycleGeneration) return _status;
      if (!stored.settings.enabled) {
        _status = const EasytierNodeStatus(state: 'disabled');
        return _status;
      }
      final result = await _backend.start(stored.settings);
      if (generation != _lifecycleGeneration) {
        await _backend.close();
        return _status;
      }
      final current = await _settings.read(connection.id);
      if (!current.settings.enabled ||
          !_sameSettings(current.settings, stored.settings)) {
        await _backend.close();
        if (generation == _lifecycleGeneration) {
          _clearTransport();
          _status = const EasytierNodeStatus(state: 'disabled');
        }
        return _status;
      }
      final dialer = TailnetDialer.forConnection(
        connection,
        proxyHost: result.proxyHost,
        proxyPort: result.proxyPort,
        proxyUsername: result.proxyUsername,
        proxyPassword: result.proxyPassword,
        transportLabel: 'EasyTier',
      );
      _connectionId = connection.id;
      _activeConnection = connection;
      _dialer = dialer;
      _status = result.status;
      return _status;
    } on EasytierNativeException catch (error) {
      return _startFailed(error.code, generation);
    } on TailnetTransportException catch (error) {
      return _startFailed(error.code, generation);
    } on FormatException {
      return _startFailed('invalid_configuration', generation);
    } catch (_) {
      return _startFailed('start_failed', generation);
    } finally {
      if (generation == _lifecycleGeneration) _startingConnectionId = null;
      _transitioning = false;
    }
  }

  Future<EasytierNodeStatus> _startFailed(String code, int generation) async {
    try {
      await _backend.close();
    } catch (_) {
      // Native close is best-effort during an already failed start.
    } finally {
      if (generation == _lifecycleGeneration) {
        _clearTransport();
        _status = EasytierNodeStatus(state: 'error', lastError: code);
      }
    }
    return _status;
  }

  TlsClientFactory tlsClientFactoryFor(SavedConnection connection) {
    if (_connectionId != connection.id ||
        _activeConnection?.host != connection.host ||
        _activeConnection?.port != connection.port ||
        _dialer == null) {
      throw StateError('The embedded EasyTier node is not running');
    }
    return TlsClientFactory(tailnetDialer: _dialer);
  }

  Future<EasytierNodeStatus> refreshStatus() async {
    try {
      final next = await _backend.status();
      _status = next;
      return _status;
    } on EasytierNativeException catch (error) {
      _status = EasytierNodeStatus(state: 'error', lastError: error.code);
      return _status;
    }
  }

  Future<void> close() async {
    _lifecycleGeneration++;
    _startingConnectionId = null;
    if (_transitioning) {
      _clearTransport();
      _status = const EasytierNodeStatus(state: 'stopped');
      return;
    }
    _transitioning = true;
    try {
      await _backend.close();
      _clearTransport();
      _status = const EasytierNodeStatus(state: 'stopped');
    } finally {
      _transitioning = false;
    }
  }

  Future<EasytierNodeStatus> recoverAfterResume() async {
    final connection = _activeConnection;
    if (connection == null || _transitioning) return _status;
    final current = await refreshStatus();
    if (current.isRunning || _activeConnection?.id != connection.id) {
      return _status;
    }
    await close();
    return start(connection);
  }

  void _clearTransport() {
    _connectionId = null;
    _activeConnection = null;
    _dialer = null;
  }
}
