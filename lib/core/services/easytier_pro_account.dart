import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

/// Client for the EasyTier Pro console account flow, mirroring the official
/// installer (EasyTier-Pro/installer): OAuth device login -> workspace ->
/// device-enrollment key bootstrap token -> config server URL.
final class EasytierProException implements Exception {
  const EasytierProException(this.code);
  final String code;
  @override
  String toString() => 'EasyTier Pro error ($code).';
}

final class EasytierProDeviceLogin {
  const EasytierProDeviceLogin({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresIn,
    required this.interval,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final int expiresIn;
  final int interval;
}

final class EasytierProSession {
  const EasytierProSession({
    required this.tenantId,
    required this.tenantName,
    required this.bootstrapToken,
    required this.configServer,
    required this.accessToken,
    this.peers = const <String>[],
  });

  final String tenantId;
  final String tenantName;
  final String bootstrapToken;
  final String configServer;
  final String accessToken;

  /// Overlay peers resolved from the console's peer-resolve endpoint. The
  /// console pushes web-owned instance configs without any [[peer]] entries,
  /// so these are appended by the embedded host.
  final List<String> peers;
}

final class EasytierProClient {
  EasytierProClient({http.Client? httpClient, String? baseUrl})
    : _http = httpClient ?? http.Client(),
      baseUrl = baseUrl ?? 'https://api.console.easytier.net';

  final http.Client _http;
  final String baseUrl;

  static const String _grantType =
      'urn:ietf:params:oauth:grant-type:device_code';

  /// A keep-alive socket often dies while the app sits in the background
  /// (browser sign-in); retry once so the first request after resume does not
  /// surface as a failed login.
  Future<http.Response> _send(
    Future<http.Response> Function(http.Client client) call,
  ) async {
    try {
      return await call(_http);
    } catch (_) {
      return await call(_http);
    }
  }

  dynamic _decode(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw EasytierProException('http_${response.statusCode}');
    }
    try {
      return jsonDecode(response.body);
    } catch (_) {
      throw const EasytierProException('invalid_response');
    }
  }

  Future<Map<String, dynamic>> _json(http.Response response) async {
    final decoded = _decode(response);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const EasytierProException('invalid_response');
  }

  Future<EasytierProDeviceLogin> startDeviceLogin() async {
    final response = await _send(
      (client) => client.post(
        Uri.parse('$baseUrl/api/v1/auth/device'),
        body: <String, String>{
          'client_id': '',
          'scope': 'openid profile email',
        },
      ),
    );
    final json = await _json(response);
    final deviceCode = json['device_code'];
    final userCode = json['user_code'];
    final uri = json['verification_uri'];
    if (deviceCode is! String || userCode is! String || uri is! String) {
      throw const EasytierProException('invalid_device_login');
    }
    final complete = json['verification_uri_complete'];
    final target = complete is String && complete.isNotEmpty ? complete : uri;
    return EasytierProDeviceLogin(
      deviceCode: deviceCode,
      userCode: userCode,
      verificationUri: target.split('?cancelToken=').first,
      expiresIn: (json['expires_in'] as num?)?.toInt() ?? 120,
      interval: ((json['interval'] as num?)?.toInt() ?? 5).clamp(5, 60),
    );
  }

  /// Returns the access token, or null while authorization is pending.
  Future<String?> pollToken(String deviceCode) async {
    final response = await _send(
      (client) => client.post(
        Uri.parse('$baseUrl/api/v1/auth/device/token'),
        body: <String, String>{
          'grant_type': _grantType,
          'device_code': deviceCode,
          'client_id': '',
        },
      ),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final json = await _json(response);
      final token = json['access_token'];
      if (token is! String || token.isEmpty) {
        throw const EasytierProException('invalid_token_response');
      }
      return token;
    }
    String code = '';
    try {
      final json = jsonDecode(response.body);
      if (json is Map && json['error'] is String) {
        code = json['error'] as String;
      }
    } catch (_) {
      // Unknown error body.
    }
    switch (code) {
      case 'authorization_pending':
      case 'slow_down':
        return null;
      case 'expired_token':
        throw const EasytierProException('expired_token');
      case 'access_denied':
        throw const EasytierProException('access_denied');
      default:
        throw const EasytierProException('login_failed');
    }
  }

  Future<dynamic> _getAny(String path, {String? bearer}) async {
    final response = await _send(
      (client) => client.get(
        Uri.parse('$baseUrl$path'),
        headers: <String, String>{
          if (bearer != null) 'authorization': 'Bearer $bearer',
        },
      ),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    String? bearer,
  }) async {
    final decoded = await _getAny(path, bearer: bearer);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const EasytierProException('invalid_response');
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, Object?> body, {
    required String bearer,
  }) async {
    final response = await _send(
      (client) => client.post(
        Uri.parse('$baseUrl$path'),
        headers: <String, String>{
          'authorization': 'Bearer $bearer',
          'content-type': 'application/json',
        },
        body: jsonEncode(body),
      ),
    );
    return _json(response);
  }

  /// Resolves the workspace, a device-enrollment bootstrap token and the
  /// config server URL for [accessToken].
  Future<EasytierProSession> complete(String accessToken) async {
    final me = await _get('/api/v1/auth/me', bearer: accessToken);
    final tenants = _firstList(me, const ['tenants', 'workspaces']);
    if (tenants.isEmpty) {
      throw const EasytierProException('no_workspace');
    }
    final tenant = Map<String, dynamic>.from(tenants.first as Map);
    final tenantId = tenant['id'] as String? ?? '';
    if (tenantId.isEmpty) throw const EasytierProException('no_workspace');
    final tenantName = tenant['name'] as String? ?? '';

    String? bootstrapToken;
    final keys = await _getAny(
      '/api/v1/tenants/$tenantId/device-enrollment-keys',
      bearer: accessToken,
    );
    final rawKeys = _asList(keys);
    final now = DateTime.now().toUtc();
    bool usable(dynamic raw) {
      if (raw is! Map) return false;
      if (raw['revoked'] == true || raw['lifecycle_state'] == 'expired') {
        return false;
      }
      final expires = raw['expires_at'];
      if (expires is String && expires.isNotEmpty) {
        final parsed = DateTime.tryParse(expires)?.toUtc();
        if (parsed != null && parsed.isBefore(now)) return false;
      }
      return true;
    }

    // Prefer pre-approved keys so a new device joins without manual approval.
    final ordered = <dynamic>[
      for (final raw in rawKeys)
        if (usable(raw) && raw['pre_approved'] == true) raw,
      for (final raw in rawKeys)
        if (usable(raw) && raw['pre_approved'] != true) raw,
    ];
    for (final raw in ordered) {
      final key = Map<String, dynamic>.from(raw as Map);
      final keyId = key['id'] as String? ?? '';
      if (keyId.isEmpty) continue;
      try {
        final secret = await _get(
          '/api/v1/tenants/$tenantId/device-enrollment-keys/$keyId/secret',
          bearer: accessToken,
        );
        final token = _findString(secret, const [
          'bootstrap_token',
          'bootstrapToken',
          'secret',
        ]);
        if (token != null && token.isNotEmpty) {
          bootstrapToken = token;
          break;
        }
      } on EasytierProException {
        // Secret unavailable for this key: try the next one.
      }
    }
    if (bootstrapToken == null) {
      final created = await _post(
        '/api/v1/tenants/$tenantId/device-enrollment-keys',
        <String, Object?>{
          'display_name': 'Ares',
          'reusable': true,
          'pre_approved': true,
        },
        bearer: accessToken,
      );
      final token = _findString(created, const [
        'bootstrap_token',
        'bootstrapToken',
        'secret',
      ]);
      if (token == null || token.isEmpty) {
        throw const EasytierProException('no_enrollment_key');
      }
      bootstrapToken = token;
    }

    String base = 'tcp://et-web.console.easytier.net:22020';
    try {
      final latest = await _get('/api/v1/releases/latest');
      final url = latest['web_config_server_url'];
      if (url is String && url.isNotEmpty) base = url;
    } on EasytierProException {
      // Keep the documented default.
    }
    final peers = await _resolvePeers(tenantId);
    return EasytierProSession(
      tenantId: tenantId,
      tenantName: tenantName,
      bootstrapToken: bootstrapToken,
      configServer: '${base.replaceAll(RegExp(r'/+$'), '')}/$bootstrapToken',
      accessToken: accessToken,
      peers: peers,
    );
  }

  /// The console's peer-resolve endpoint returns the workspace's shared public
  /// nodes as plain-text URIs (one per line), e.g. udp://114.66.54.139:11010.
  Future<List<String>> _resolvePeers(String tenantId) async {
    try {
      final response = await _send(
        (client) => client.get(
          Uri.parse(
            '$baseUrl/api/v1/peer-resolve/user/${Uri.encodeComponent(tenantId)}',
          ),
        ),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return const <String>[];
      }
      return response.body
          .split(RegExp(r'[\s,]+'))
          .map((value) => value.trim())
          .where(
            (value) =>
                value.startsWith('udp://') || value.startsWith('tcp://'),
          )
          .toList(growable: false);
    } catch (_) {
      return const <String>[];
    }
  }

  static List<dynamic> _asList(dynamic value) {
    if (value is List) return value;
    if (value is Map) {
      for (final key in const ['items', 'keys', 'data', 'results']) {
        final inner = value[key];
        if (inner is List) return inner;
      }
    }
    return const <dynamic>[];
  }

  static List<dynamic> _firstList(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value is List && value.isNotEmpty) return value;
    }
    return const <dynamic>[];
  }

  static String? _findString(dynamic source, List<String> keys) {
    if (source is! Map) return null;
    for (final key in keys) {
      final value = source[key];
      if (value is String && value.isNotEmpty) return value;
      if (value is Map) {
        final nested = _findString(value, keys);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  /// After the node connects with the bootstrap token the console registers the
  /// device for [machineId]. Joins the first workspace network when the device
  /// is not in one yet (the installer's `onboard_device` step). Returns true
  /// once the device is in a network.
  Future<bool> ensureJoined(
    EasytierProSession session,
    String machineId, {
    Duration wait = const Duration(seconds: 30),
  }) async {
    final until = DateTime.now().add(wait);
    while (true) {
      Map<String, dynamic> status;
      try {
        status = await _get(
          '/api/v1/tenants/${session.tenantId}/machines/$machineId',
          bearer: session.accessToken,
        );
      } on EasytierProException catch (e) {
        if (e.code == 'http_404' && DateTime.now().isBefore(until)) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        rethrow;
      }
      final networks = _asList(status['networks']);
      if (networks.isNotEmpty) return true;
      final device = status['device'];
      final approval = device is Map ? device['approval_state'] : null;
      if (approval == 'pending') {
        // The console must approve the device before it can join a network.
        if (DateTime.now().isAfter(until)) return false;
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      final deviceId = device is Map ? device['id'] as String? : null;
      if (deviceId != null && deviceId.isNotEmpty) {
        final nets = _asList(
          await _getAny(
            '/api/v1/tenants/${session.tenantId}/networks',
            bearer: session.accessToken,
          ),
        );
        if (nets.isEmpty) return false;
        final first = nets.first;
        if (first is! Map) return false;
        final networkId = first['id'] as String? ?? '';
        if (networkId.isEmpty) return false;
        await _post(
          '/api/v1/tenants/${session.tenantId}/networks/$networkId/nodes',
          <String, Object?>{'device_id': deviceId},
          bearer: session.accessToken,
        );
        return true;
      }
      if (DateTime.now().isAfter(until)) return false;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}

/// Drives one console device-login from a button tap to a config server URL.
final class EasytierProLoginController extends ChangeNotifier
    with WidgetsBindingObserver {
  EasytierProLoginController({
    EasytierProClient? client,
    this._openUrl,
  }) : _client = client ?? EasytierProClient();

  final EasytierProClient _client;
  final Future<bool> Function(Uri uri)? _openUrl;

  /// Console client for follow-up calls (joining a network after sign-in).
  EasytierProClient get client => _client;

  EasytierProSession? session;
  String? verificationUri;
  String? userCode;
  String? error;
  bool busy = false;
  bool _cancelled = false;
  Completer<void>? _wake;

  void cancel() {
    _cancelled = true;
    _nudge();
  }

  void _nudge() {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from the browser: poll immediately instead of waiting for the
    // next interval (or missing the code because the app was paused).
    if (state == AppLifecycleState.resumed) _nudge();
  }

  Future<void> login() async {
    if (busy) return;
    busy = true;
    error = null;
    session = null;
    verificationUri = null;
    userCode = null;
    _cancelled = false;
    WidgetsBinding.instance.addObserver(this);
    notifyListeners();
    try {
      final login = await _client.startDeviceLogin();
      verificationUri = login.verificationUri;
      userCode = login.userCode;
      notifyListeners();
      if (_openUrl != null && !_cancelled) {
        unawaited(
          _openUrl(Uri.parse(login.verificationUri)).catchError((_) => false),
        );
      }
      // The browser round trip can take longer than the code's 120 seconds.
      // Keep polling with a grace window; the server's own `expired_token`
      // answer is the only authoritative timeout.
      final deadline = DateTime.now().add(
        Duration(seconds: login.expiresIn + 90),
      );
      String? token;
      while (!_cancelled && token == null) {
        _wake = Completer<void>();
        await Future.any<void>(<Future<void>>[
          Future<void>.delayed(Duration(seconds: login.interval)),
          _wake!.future,
        ]);
        _wake = null;
        if (_cancelled) break;
        if (DateTime.now().isAfter(deadline)) {
          throw const EasytierProException('expired_token');
        }
        try {
          token = await _client.pollToken(login.deviceCode);
        } on EasytierProException catch (e) {
          if (e.code == 'expired_token' &&
              DateTime.now().isBefore(
                deadline.subtract(const Duration(seconds: 60)),
              )) {
            // Local clock skew only: keep polling until the grace ends.
            continue;
          }
          rethrow;
        }
      }
      if (token == null) {
        busy = false;
        notifyListeners();
        return;
      }
      try {
        session = await _client.complete(token);
      } catch (e) {
        error = e is EasytierProException ? e.code : 'account_failed';
        busy = false;
        notifyListeners();
        return;
      }
      busy = false;
      notifyListeners();
    } on EasytierProException catch (e) {
      error = e.code;
      busy = false;
      notifyListeners();
    } catch (_) {
      error = 'login_failed';
      busy = false;
      notifyListeners();
    } finally {
      WidgetsBinding.instance.removeObserver(this);
      _wake = null;
    }
  }
}
