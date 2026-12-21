import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/connection.dart';
import 'package:hermes_android/core/services/credential_store.dart';
import 'package:hermes_android/core/services/easytier_native.dart';
import 'package:hermes_android/core/services/easytier_node.dart';
import 'package:hermes_android/core/services/easytier_settings.dart';

class _MemoryCredentials implements CredentialStore {
  final Map<String, String> values = <String, String>{};

  @override
  String? readCached(String key) => values[key];

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _FakeBackend implements EasytierNodeBackend {
  _FakeBackend({this.failWith});

  final String? failWith;
  int starts = 0;
  int closes = 0;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<EasytierNativeStartResult> start(
    EasytierConnectionSettings settings,
  ) async {
    starts++;
    if (failWith != null) {
      throw EasytierNativeException(failWith!);
    }
    return const EasytierNativeStartResult(
      status: EasytierNodeStatus(state: 'running', virtualIp: '10.144.0.9/16'),
      proxyHost: '127.0.0.1',
      proxyPort: 1080,
      proxyUsername: 'ares',
      proxyPassword: 'secret',
    );
  }

  @override
  Future<EasytierNodeStatus> status() async =>
      const EasytierNodeStatus(state: 'running', virtualIp: '10.144.0.9/16');

  @override
  Future<void> close() async => closes++;
}

SavedConnection _connection({String id = 'conn-1'}) => SavedConnection(
  id: id,
  label: 'Hermes',
  host: '10.144.0.4',
  port: 9119,
  apiKey: 'key',
);

const _manual = EasytierConnectionSettings(
  enabled: true,
  mode: EasytierMode.manual,
  networkName: 'home',
  networkSecret: 'secret',
  hostname: 'ares-android',
  ipv4: '10.144.0.9/16',
  peers: 'tcp://114.66.54.139:11010',
);

void main() {
  group('EasytierConnectionSettings', () {
    test('defaults validate when disabled', () {
      const EasytierConnectionSettings().validate();
    });

    test('config server mode needs tcp/udp URL and UUID machine id', () {
      const ok = EasytierConnectionSettings(
        enabled: true,
        configServer: 'tcp://et-web.console.easytier.net:22020/etk_abc',
        machineId: '2ea612bb-90e8-45b0-b24c-c2366d46632c',
      );
      ok.validate();
      expect(
        () => const EasytierConnectionSettings(
          enabled: true,
          configServer: 'https://example.com',
          machineId: '2ea612bb-90e8-45b0-b24c-c2366d46632c',
        ).validate(),
        throwsFormatException,
      );
      expect(
        () => const EasytierConnectionSettings(
          enabled: true,
          configServer: 'tcp://example.com:22020/etk',
          machineId: 'not-a-uuid',
        ).validate(),
        throwsFormatException,
      );
    });

    test('manual mode needs network, ipv4 prefix and valid peers', () {
      _manual.validate();
      expect(
        () => const EasytierConnectionSettings(
          enabled: true,
          mode: EasytierMode.manual,
          networkName: 'home',
          ipv4: '10.144.0.9',
        ).validate(),
        throwsFormatException,
      );
      expect(
        () => const EasytierConnectionSettings(
          enabled: true,
          mode: EasytierMode.manual,
          networkName: 'home',
          ipv4: '10.144.0.9/16',
          peers: 'not-a-peer',
        ).validate(),
        throwsFormatException,
      );
    });

    test('native config carries parsed peers and never the UI string', () {
      final config = _manual.toNativeConfig();
      expect(config['peers'], <String>['tcp://114.66.54.139:11010']);
      expect(config['network_secret'], 'secret');
    });

    test('udp peers get a tcp sibling for the embedded node only', () {
      const settings = EasytierConnectionSettings(
        enabled: true,
        mode: EasytierMode.configServer,
        machineId: '11111111-2222-4333-8444-555555555555',
        peers: 'udp://114.66.54.139:11010\ntcp://114.66.54.139:11010',
      );
      // The UI/stored list stays as entered; the native payload adds the TCP
      // fallback for the udp-only default peer.
      expect(settings.peerList, <String>[
        'udp://114.66.54.139:11010',
        'tcp://114.66.54.139:11010',
      ]);
      const udpOnly = EasytierConnectionSettings(
        enabled: true,
        mode: EasytierMode.configServer,
        machineId: '11111111-2222-4333-8444-555555555555',
      );
      expect(udpOnly.toNativeConfig()['peers'], <String>[
        'udp://114.66.54.139:11010',
        'tcp://114.66.54.139:11010',
      ]);
    });

    test('json round trip', () {
      final decoded = EasytierConnectionSettings.fromJson(_manual.toJson());
      expect(decoded.toJson(), _manual.toJson());
    });
  });

  group('EasytierSettingsStore', () {
    test('round trips and restores snapshots', () async {
      final credentials = _MemoryCredentials();
      final store = EasytierSettingsStore(credentials);
      final initial = await store.read('conn-1');
      expect(initial.settings.enabled, isFalse);
      await store.write('conn-1', _manual);
      final raw = await store.snapshotForRestore('conn-1');
      expect((await store.read('conn-1')).settings.networkName, 'home');
      await store.clear('conn-1');
      expect((await store.read('conn-1')).settings.enabled, isFalse);
      await store.restoreSnapshot('conn-1', raw);
      expect((await store.read('conn-1')).settings.networkName, 'home');
    });
  });

  group('EasytierNodeService', () {
    test('starts a node, exposes a factory and closes cleanly', () async {
      final credentials = _MemoryCredentials();
      final store = EasytierSettingsStore(credentials);
      await store.write('conn-1', _manual);
      final backend = _FakeBackend();
      final service = EasytierNodeService(
        backend: backend,
        settingsStore: store,
      );
      final connection = _connection();
      final status = await service.start(connection);
      expect(status.isRunning, isTrue);
      expect(status.virtualIp, '10.144.0.9/16');
      expect(service.isRunningFor(connection), isTrue);
      expect(service.tlsClientFactoryFor(connection).tailnetDialer, isNotNull);
      await service.close();
      expect(service.activeConnectionId, isNull);
      expect(backend.closes, greaterThan(0));
      expect(
        () => service.tlsClientFactoryFor(connection),
        throwsStateError,
      );
    });

    test('reports native failures without claiming success', () async {
      final credentials = _MemoryCredentials();
      final store = EasytierSettingsStore(credentials);
      await store.write('conn-1', _manual);
      final service = EasytierNodeService(
        backend: _FakeBackend(failWith: 'start_timeout'),
        settingsStore: store,
      );
      final status = await service.start(_connection());
      expect(status.isRunning, isFalse);
      expect(status.lastError, 'start_timeout');
    });
  });
}
