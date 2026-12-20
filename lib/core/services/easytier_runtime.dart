import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/connection.dart';
import 'credential_store.dart';
import 'easytier_native.dart';
import 'easytier_node.dart';
import 'easytier_keepalive.dart';
import 'easytier_settings.dart';
import 'tls_client_factory.dart';

/// Process-wide EasyTier activation authority. Connections that never opt in
/// never touch the native library and keep the const direct TLS factory.
final class EasytierRuntime extends ChangeNotifier with WidgetsBindingObserver {
  EasytierRuntime._();
  static final EasytierRuntime instance = EasytierRuntime._();

  EasytierNodeService? _service;
  bool _available = false;
  bool _initialized = false;
  Future<void> _lifecycleTail = Future<void>.value();
  Timer? _watchdog;
  bool _watchdogTickBusy = false;

  bool get initialized => _initialized;
  bool get nativeSupportPresent => _available;
  EasytierNodeService? get service => _service;
  EasytierNodeStatus get status =>
      _service?.status ?? const EasytierNodeStatus(state: 'unavailable');

  static TlsClientFactory factoryForConnection(SavedConnection connection) {
    if (!connection.easytierEnabled) return const TlsClientFactory();
    final service = instance._service;
    if (!instance._available || service == null) {
      throw StateError('Embedded EasyTier native support is unavailable');
    }
    return service.tlsClientFactoryFor(connection);
  }

  /// Same host-only transport constraints as the embedded Tailscale node.
  static String? unsupportedReason(SavedConnection connection) {
    if (connection.isLocalDevice) {
      return 'Embedded EasyTier is not available for the local device.';
    }
    if (connection.usesBrowserSignIn) {
      return 'Browser sign-in is not supported over embedded EasyTier.';
    }
    if (connection.dashboardPortOverride != null &&
        connection.dashboardPortOverride != connection.port) {
      return 'A separate dashboard port cannot use this host-only transport.';
    }
    final override = connection.desktopGatewayUrl?.trim();
    if (override != null && override.isNotEmpty) {
      final uri = Uri.tryParse(override);
      if (uri == null ||
          uri.host != connection.host ||
          uri.port != connection.port) {
        return 'A separate dashboard origin cannot use this transport.';
      }
    }
    if (!connection.singleLogin &&
        connection.hasDashboardAuth &&
        !connection.dashboardProxied) {
      return 'Only a same-origin proxied dashboard is supported.';
    }
    return null;
  }

  Future<void> initialize(
    List<SavedConnection> connections, {
    EasytierNodeBackend? backend,
    bool? platformSupported,
  }) async {
    if (_initialized) return;
    final android = platformSupported ?? (!kIsWeb && Platform.isAndroid);
    if (!android || !easytierNativeBuildEnabled && backend == null) {
      _initialized = true;
      _available = false;
      notifyListeners();
      return;
    }
    try {
      final actualBackend = backend ?? FfiEasytierNodeBackend();
      if (!await actualBackend.isAvailable()) {
        _available = false;
      } else {
        _service = EasytierNodeService(
          backend: actualBackend,
          settingsStore: EasytierSettingsStore(FlutterSecureCredentialStore()),
        );
        _available = true;
        WidgetsBinding.instance.addObserver(this);
      }
    } catch (_) {
      _service = null;
      _available = false;
    }
    _initialized = true;
    notifyListeners();
  }

  @visibleForTesting
  Future<void> configureForTesting(
    EasytierNodeService service, {
    bool available = true,
  }) async {
    _service = service;
    _available = available;
    _initialized = true;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTesting() {
    WidgetsBinding.instance.removeObserver(this);
    _watchdog?.cancel();
    _watchdog = null;
    _service = null;
    _available = false;
    _initialized = false;
    notifyListeners();
  }

  Future<EasytierNodeStatus> start(SavedConnection connection) async {
    if (!connection.easytierEnabled) {
      return const EasytierNodeStatus(state: 'disabled');
    }
    final reason = unsupportedReason(connection);
    if (reason != null) throw StateError(reason);
    final service = _service;
    if (!_available || service == null) {
      throw StateError('Embedded EasyTier native support is unavailable');
    }
    if (service.activeConnectionId != null &&
        !service.isRunningFor(connection)) {
      await service.close();
    }
    final result = await service.start(connection);
    if (result.isRunning) {
      unawaited(EasytierKeepAlive.start(connection.host));
    }
    _syncWatchdog();
    notifyListeners();
    return result;
  }

  Future<void> ensureStarted(SavedConnection connection) async {
    final result = await start(connection);
    final service = _service;
    if (service == null || !service.isRunningFor(connection)) {
      throw StateError(
        'Embedded EasyTier could not start (${result.lastError ?? 'stopped'})',
      );
    }
  }

  Future<void> stop(String connectionId) async {
    final service = _service;
    if (service != null && service.ownsConnection(connectionId)) {
      await service.close();
      unawaited(EasytierKeepAlive.stop());
      _syncWatchdog();
      notifyListeners();
    }
  }

  Future<void> closeForImport(Set<String> affectedIds) async {
    final service = _service;
    if (service != null && affectedIds.contains(service.activeConnectionId)) {
      await service.close();
      unawaited(EasytierKeepAlive.stop());
      _syncWatchdog();
      notifyListeners();
    }
  }

  /// Foreground watchdog: a stopped or failed embedded node is restarted from
  /// its saved settings (same machine ID, no new registration).
  void _syncWatchdog() {
    final service = _service;
    final active =
        _available && service != null && service.activeConnectionId != null;
    if (active && _watchdog == null) {
      _watchdog = Timer.periodic(
        const Duration(seconds: 12),
        (_) => unawaited(_watchdogTick()),
      );
    } else if (!active && _watchdog != null) {
      _watchdog!.cancel();
      _watchdog = null;
    }
  }

  Future<void> _watchdogTick() async {
    final service = _service;
    if (_watchdogTickBusy ||
        service == null ||
        service.activeConnectionId == null ||
        service.lifecycleBusy) {
      return;
    }
    _watchdogTickBusy = true;
    try {
      final current = await service.refreshStatus();
      if (!current.isRunning) {
        await service.recoverAfterResume();
        notifyListeners();
      }
    } catch (_) {
      // A transient native status failure is retried on the next tick.
    } finally {
      _watchdogTickBusy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _lifecycleTail = _lifecycleTail
          .then((_) async {
            final service = _service;
            if (service != null) await service.recoverAfterResume();
            _syncWatchdog();
            notifyListeners();
          })
          .catchError((Object _) {});
    }
  }
}
