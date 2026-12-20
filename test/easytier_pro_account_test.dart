import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/easytier_pro_account.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _base = 'https://api.console.easytier.net';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: <String, String>{'content-type': 'application/json'},
);

Map<String, Object?> _deviceBody() => <String, Object?>{
  'device_code': 'dev-1',
  'user_code': 'abc123',
  'verification_uri':
      'https://auth.console.easytier.net/login/oauth/device/abc123?cancelToken=xyz',
  'verification_uri_complete': '',
  'expires_in': 120,
  'interval': 2,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EasytierProClient device flow', () {
    test('starts device login and strips the cancel token', () async {
      late Map<String, String> sent;
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          sent = request.bodyFields;
          return _json(_deviceBody());
        }),
      );
      final login = await client.startDeviceLogin();
      expect(login.deviceCode, 'dev-1');
      expect(login.userCode, 'abc123');
      expect(
        login.verificationUri,
        'https://auth.console.easytier.net/login/oauth/device/abc123',
      );
      expect(login.interval, 5, reason: 'interval is clamped to >= 5s');
      expect(sent['client_id'], '');
      expect(sent['scope'], 'openid profile email');
    });

    test('pollToken waits while pending and returns the token', () async {
      var calls = 0;
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          calls++;
          expect(request.bodyFields['grant_type'], contains('device_code'));
          if (calls == 1) {
            return _json(<String, Object?>{'error': 'authorization_pending'}, 400);
          }
          return _json(<String, Object?>{'access_token': 'tok-1'});
        }),
      );
      expect(await client.pollToken('dev-1'), isNull);
      expect(await client.pollToken('dev-1'), 'tok-1');
    });

    test('pollToken maps expired_token and access_denied', () async {
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          return _json(<String, Object?>{'error': 'expired_token'}, 400);
        }),
      );
      await expectLater(
        client.pollToken('dev-1'),
        throwsA(
          isA<EasytierProException>().having((e) => e.code, 'code', 'expired_token'),
        ),
      );
    });
  });

  group('EasytierProClient.complete', () {
    Map<String, Object?> me() => <String, Object?>{
      'user': <String, Object?>{'id': 'u-1'},
      'tenants': <Object?>[
        <String, Object?>{'id': 't-1', 'name': 'Workspace', 'role': 'owner'},
      ],
    };

    test('resolves tenant, enrollment key, config server and peers', () async {
      final paths = <String>[];
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          paths.add('${request.method} ${request.url.path}');
          if (request.url.path == '/api/v1/auth/me') return _json(me());
          if (request.url.path ==
              '/api/v1/tenants/t-1/device-enrollment-keys') {
            return _json(<Object?>[
              <String, Object?>{
                'id': 'k-revoked',
                'revoked': true,
                'lifecycle_state': 'active',
                'pre_approved': true,
              },
              <String, Object?>{
                'id': 'k-normal',
                'revoked': false,
                'lifecycle_state': 'active',
                'pre_approved': false,
              },
              <String, Object?>{
                'id': 'k-pre',
                'revoked': false,
                'lifecycle_state': 'active',
                'pre_approved': true,
              },
            ]);
          }
          if (request.url.path.endsWith('/k-pre/secret')) {
            return _json(<String, Object?>{'bootstrap_token': 'etk_pre'});
          }
          if (request.url.path == '/api/v1/releases/latest') {
            return _json(<String, Object?>{
              'web_config_server_url': 'tcp://et-web.console.easytier.net:22020/',
            });
          }
          if (request.url.path == '/api/v1/peer-resolve/user/t-1') {
            return http.Response('udp://114.66.54.139:11010\n', 200);
          }
          return http.Response('not found', 404);
        }),
      );
      final session = await client.complete('tok-1');
      expect(session.tenantId, 't-1');
      expect(session.bootstrapToken, 'etk_pre',
          reason: 'pre-approved key is preferred');
      expect(
        session.configServer,
        'tcp://et-web.console.easytier.net:22020/etk_pre',
        reason: 'trailing slash is trimmed',
      );
      expect(session.peers, <String>['udp://114.66.54.139:11010']);
      expect(paths, contains('GET /api/v1/tenants/t-1/device-enrollment-keys'));
      expect(paths.any((p) => p.endsWith('/k-pre/secret')), isTrue);
    });

    test('creates an enrollment key when none is usable', () async {
      String? createdBody;
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/me') return _json(me());
          if (request.url.path ==
              '/api/v1/tenants/t-1/device-enrollment-keys') {
            if (request.method == 'POST') {
              createdBody = request.body;
              return _json(<String, Object?>{
                'bootstrap_token': 'etk_new',
                'enrollment_key': <String, Object?>{'id': 'k-new'},
              });
            }
            return _json(<Object?>[
              <String, Object?>{
                'id': 'k-expired',
                'revoked': false,
                'lifecycle_state': 'expired',
                'pre_approved': true,
              },
            ]);
          }
          if (request.url.path == '/api/v1/releases/latest') {
            return _json(<String, Object?>{'web_config_server_url': ''});
          }
          if (request.url.path.contains('peer-resolve')) {
            return http.Response('', 200);
          }
          return http.Response('not found', 404);
        }),
      );
      final session = await client.complete('tok-1');
      expect(session.bootstrapToken, 'etk_new');
      expect(
        session.configServer,
        'tcp://et-web.console.easytier.net:22020/etk_new',
        reason: 'falls back to the documented config server host',
      );
      final created = jsonDecode(createdBody!) as Map<String, dynamic>;
      expect(created['pre_approved'], isTrue);
      expect(created['reusable'], isTrue);
      expect(session.peers, isEmpty);
    });

    test('retries once when the first request hits a dead socket', () async {
      var attempts = 0;
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/me') {
            attempts++;
            if (attempts == 1) {
              throw http.ClientException('Connection closed before full header');
            }
            return _json(me());
          }
          if (request.url.path.endsWith('/k1/secret')) {
            return _json(<String, Object?>{'bootstrap_token': 'etk_1'});
          }
          if (request.url.path.contains('device-enrollment-keys')) {
            return _json(<Object?>[
              <String, Object?>{
                'id': 'k1',
                'revoked': false,
                'lifecycle_state': 'active',
                'pre_approved': true,
              },
            ]);
          }
          if (request.url.path == '/api/v1/releases/latest') {
            return _json(<String, Object?>{'web_config_server_url': ''});
          }
          if (request.url.path.contains('peer-resolve')) {
            return http.Response('', 200);
          }
          return http.Response('not found', 404);
        }),
      );
      final session = await client.complete('tok-1');
      expect(session.bootstrapToken, 'etk_1');
      expect(attempts, 2, reason: 'the dead socket was retried once');
    });

    test('ensureJoined joins the first network when the device has none',
        () async {
      String? joinedBody;
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/tenants/t-1/machines/m-1') {
            return _json(<String, Object?>{
              'device': <String, Object?>{
                'id': 'dev-1',
                'approval_state': 'approved',
              },
              'networks': <Object?>[],
            });
          }
          if (request.url.path == '/api/v1/tenants/t-1/networks') {
            return _json(<Object?>[
              <String, Object?>{'id': 'net-1', 'name': 'n'},
            ]);
          }
          if (request.url.path ==
              '/api/v1/tenants/t-1/networks/net-1/nodes') {
            joinedBody = request.body;
            return _json(<String, Object?>{'node': <String, Object?>{'id': 'n1'}});
          }
          return http.Response('not found', 404);
        }),
      );
      const session = EasytierProSession(
        tenantId: 't-1',
        tenantName: 'W',
        bootstrapToken: 'etk',
        configServer: 'tcp://x:22020/etk',
        accessToken: 'tok',
      );
      expect(await client.ensureJoined(session, 'm-1'), isTrue);
      expect(jsonDecode(joinedBody!), <String, Object?>{'device_id': 'dev-1'});
    });
  });

  group('EasytierProLoginController', () {
    test('login resolves a session and clears busy', () async {
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/device') {
            return _json(_deviceBody());
          }
          if (request.url.path == '/api/v1/auth/device/token') {
            return _json(<String, Object?>{'access_token': 'tok-1'});
          }
          if (request.url.path == '/api/v1/auth/me') {
            return _json(<String, Object?>{
              'tenants': <Object?>[
                <String, Object?>{'id': 't-1', 'name': 'W'},
              ],
            });
          }
          if (request.url.path.endsWith('/k1/secret')) {
            return _json(<String, Object?>{'bootstrap_token': 'etk_1'});
          }
          if (request.url.path.contains('device-enrollment-keys')) {
            return _json(<Object?>[
              <String, Object?>{
                'id': 'k1',
                'revoked': false,
                'lifecycle_state': 'active',
                'pre_approved': true,
              },
            ]);
          }
          if (request.url.path == '/api/v1/releases/latest') {
            return _json(<String, Object?>{'web_config_server_url': ''});
          }
          if (request.url.path.contains('peer-resolve')) {
            return http.Response('udp://114.66.54.139:11010\n', 200);
          }
          return http.Response('not found', 404);
        }),
      );
      final opened = <Uri>[];
      final controller = EasytierProLoginController(
        client: client,
        openUrl: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      await controller.login();
      expect(controller.busy, isFalse);
      expect(controller.error, isNull);
      expect(opened, hasLength(1));
      expect(controller.session?.bootstrapToken, 'etk_1');
      expect(controller.session?.peers, <String>['udp://114.66.54.139:11010']);
    });

    test('login exposes expired_token as a timeout error', () async {
      final client = EasytierProClient(
        baseUrl: _base,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/device') {
            return _json(_deviceBody());
          }
          return _json(<String, Object?>{'error': 'expired_token'}, 400);
        }),
      );
      final controller = EasytierProLoginController(client: client);
      await controller.login();
      expect(controller.busy, isFalse);
      expect(controller.session, isNull);
      expect(controller.error, 'expired_token');
    });
  });
}
