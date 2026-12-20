import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'easytier_settings.dart';

const bool easytierNativeBuildEnabled = bool.fromEnvironment(
  'ARES_EMBEDDED_EASYTIER',
  defaultValue: true,
);

final class EasytierNodeStatus {
  const EasytierNodeStatus({
    required this.state,
    this.virtualIp = '',
    this.lastError,
    this.dialError,
  });

  final String state;
  final String virtualIp;
  final String? lastError;
  final String? dialError;

  bool get isRunning => state == 'running';

  Map<String, Object?> toJson() => <String, Object?>{
    'state': state,
    'virtual_ip': virtualIp,
    if (lastError != null) 'last_error': lastError,
    if (dialError != null) 'dial_error': dialError,
  };
}

final class EasytierNativeStartResult {
  const EasytierNativeStartResult({
    required this.status,
    required this.proxyHost,
    required this.proxyPort,
    required this.proxyUsername,
    required this.proxyPassword,
  });

  final EasytierNodeStatus status;
  final String proxyHost;
  final int proxyPort;
  final String proxyUsername;
  final String proxyPassword;
}

abstract interface class EasytierNodeBackend {
  Future<bool> isAvailable();

  Future<EasytierNativeStartResult> start(EasytierConnectionSettings settings);

  Future<EasytierNodeStatus> status();
  Future<void> close();
}

typedef EasytierBlockingRunner =
    Future<T> Function<T>(FutureOr<T> Function() callback);

Future<T> _runOnHelperIsolate<T>(FutureOr<T> Function() callback) =>
    Isolate.run(callback);

final class FfiEasytierNodeBackend implements EasytierNodeBackend {
  FfiEasytierNodeBackend({EasytierBlockingRunner? runner})
    : _runner = runner ?? _runOnHelperIsolate;

  final EasytierBlockingRunner _runner;

  @override
  Future<bool> isAvailable() => _runner(_isAvailableSync);

  @override
  Future<EasytierNativeStartResult> start(
    EasytierConnectionSettings settings,
  ) => _runner(() => _startSync(settings));

  @override
  Future<EasytierNodeStatus> status() => _runner(_statusSync);

  @override
  Future<void> close() => _runner(_closeSync);
}

typedef _StartNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _StartDart = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _NoArgsNative = Pointer<Utf8> Function();
typedef _NoArgsDart = Pointer<Utf8> Function();
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);

DynamicLibrary _openLibrary() {
  if (!easytierNativeBuildEnabled) {
    throw const EasytierNativeException('native_library_unavailable');
  }
  try {
    return DynamicLibrary.open('libares_easytier.so');
  } catch (_) {
    throw const EasytierNativeException('native_library_unavailable');
  }
}

bool _isAvailableSync() {
  if (!easytierNativeBuildEnabled) return false;
  try {
    final library = _openLibrary();
    for (final symbol in const <String>[
      'ares_et_start',
      'ares_et_status_json',
      'ares_et_close',
      'ares_et_free',
    ]) {
      library.lookup(symbol);
    }
    return true;
  } catch (_) {
    return false;
  }
}

class EasytierNativeException implements Exception {
  final String code;
  const EasytierNativeException(this.code);

  @override
  String toString() => 'Embedded EasyTier native error ($code).';
}

Map<String, dynamic> _decodeAndFree(Pointer<Utf8> pointer, _FreeDart free) {
  if (pointer == nullptr) {
    throw const EasytierNativeException('native_result_unavailable');
  }
  try {
    final decoded = jsonDecode(pointer.toDartString());
    if (decoded is! Map<String, dynamic>) {
      throw const EasytierNativeException('invalid_native_result');
    }
    return decoded;
  } on EasytierNativeException {
    rethrow;
  } catch (_) {
    throw const EasytierNativeException('invalid_native_result');
  } finally {
    free(pointer);
  }
}

Never _throwNativeError(Map<String, dynamic> json) {
  const allowed = <String>{
    'already_started',
    'invalid_configuration',
    'host_failed',
    'start_failed',
    'start_timeout',
    'credential_generation_failed',
    'loopback_failed',
    'status_unavailable',
  };
  final code = json['error'];
  throw EasytierNativeException(
    code is String && allowed.contains(code) ? code : 'native_operation_failed',
  );
}

EasytierNodeStatus _statusFromJson(Map<String, dynamic> json) {
  if (json['ok'] != true) _throwNativeError(json);
  final state = json['state'];
  final virtualIp = json['virtual_ip'] ?? '';
  final dialError = json['last_dial_error'];
  if (state is! String || state.length > 64 || virtualIp is! String) {
    throw const EasytierNativeException('invalid_native_result');
  }
  return EasytierNodeStatus(
    state: state,
    virtualIp: virtualIp,
    dialError: dialError is String && dialError.isNotEmpty ? dialError : null,
  );
}

EasytierNativeStartResult _startSync(EasytierConnectionSettings settings) {
  final library = _openLibrary();
  final start = library.lookupFunction<_StartNative, _StartDart>(
    'ares_et_start',
  );
  final free = library.lookupFunction<_FreeNative, _FreeDart>('ares_et_free');
  final config = jsonEncode(settings.toNativeConfig());
  final pointer = config.toNativeUtf8(allocator: malloc);
  try {
    final result = _decodeAndFree(start(pointer), free);
    if (result['ok'] != true) _throwNativeError(result);
    final host = result['proxy_host'];
    final port = result['proxy_port'];
    final username = result['proxy_username'];
    final password = result['proxy_password'];
    if (host is! String ||
        port is! int ||
        username is! String ||
        password is! String) {
      throw const EasytierNativeException('invalid_native_result');
    }
    return EasytierNativeStartResult(
      status: _statusFromJson(result),
      proxyHost: host,
      proxyPort: port,
      proxyUsername: username,
      proxyPassword: password,
    );
  } finally {
    final length = pointer.length;
    pointer.cast<Uint8>().asTypedList(length + 1).fillRange(0, length + 1, 0);
    malloc.free(pointer);
  }
}

EasytierNodeStatus _statusSync() {
  final library = _openLibrary();
  final call = library.lookupFunction<_NoArgsNative, _NoArgsDart>(
    'ares_et_status_json',
  );
  final free = library.lookupFunction<_FreeNative, _FreeDart>('ares_et_free');
  return _statusFromJson(_decodeAndFree(call(), free));
}

void _closeSync() {
  final library = _openLibrary();
  final call = library.lookupFunction<_NoArgsNative, _NoArgsDart>(
    'ares_et_close',
  );
  final free = library.lookupFunction<_FreeNative, _FreeDart>('ares_et_free');
  final result = _decodeAndFree(call(), free);
  if (result['ok'] != true) _throwNativeError(result);
}
