import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcdev_income/cli/cli.dart';
import 'package:mcdev_income/core.dart';
import 'package:mcdev_income/logging/app_logger_io.dart' as app_logger;
import 'package:mcdev_income/main.dart' show LoginCookieHelper;
import 'package:mcdev_income/storage/app_secret_store.dart';
import 'package:mcdev_income/storage/desktop_secret_store_io.dart';
import 'package:mcdev_income/storage/linux_secret_store.dart';
import 'package:mcdev_income/storage/windows_secret_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('1. URS nextUrls whitelist and redirect protection', () {
    late _MemoryPreferences preferences;
    late MemorySecretStore secrets;
    late http.Client Function() previousClientFactory;
    late Future<PreferenceStore> Function() previousPreferences;
    late Future<SecretStore> Function() previousSecrets;

    setUp(() {
      previousClientFactory = LoginService.clientFactory;
      previousPreferences = CoreRuntime.preferences;
      previousSecrets = CoreRuntime.secrets;
      preferences = _MemoryPreferences();
      secrets = MemorySecretStore();
      CoreRuntime.preferences = () async => preferences;
      CoreRuntime.secrets = () async => secrets;
    });

    tearDown(() {
      LoginService.clientFactory = previousClientFactory;
      CoreRuntime.preferences = previousPreferences;
      CoreRuntime.secrets = previousSecrets;
    });

    test('isTrustedUrsCookieUri validates host, scheme, port and userInfo', () {
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://dl.reg.163.com/dl/zj/mail/go'),
        ),
        isTrue,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://auth.netease.com/set'),
        ),
        isTrue,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://sub.126.com/cookie'),
        ),
        isTrue,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(Uri.parse('https://126.net/cookie')),
        isTrue,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://mail.yeah.net/cookie'),
        ),
        isTrue,
      );

      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('http://dl.reg.163.com/dl/zj/mail/go'),
        ),
        isFalse,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://evil.example/steal'),
        ),
        isFalse,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://163.com.evil.example/steal'),
        ),
        isFalse,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://163.com@evil.example/steal'),
        ),
        isFalse,
      );
      expect(
        LoginService.isTrustedUrsCookieUri(
          Uri.parse('https://dl.reg.163.com:8443/steal'),
        ),
        isFalse,
      );
    });

    test(
      'blocks untrusted nextUrls, untrusted redirects, and enforces cap & followRedirects=false',
      () async {
        final requestedHosts = <String>[];
        final getRequests = <http.Request>[];
        var trustedGetCalls = 0;

        LoginService.clientFactory = () => MockClient((request) async {
          requestedHosts.add(request.url.host);
          if (request.method == 'POST' && request.url.path == '/dl/zj/mail/ini') {
            return http.Response(
              jsonEncode({'ret': 201, 'capFlag': 0, 'capId': 'cap'}),
              200,
              headers: {'set-cookie': 'URS_SESSION=init; Path=/; Secure'},
            );
          }
          if (request.method == 'POST' &&
              request.url.path == '/dl/zj/mail/powGetP') {
            return http.Response(
              jsonEncode({
                'ret': 200,
                'pVInfo': {'needCheck': false},
              }),
              200,
            );
          }
          if (request.method == 'POST' && request.url.path == '/dl/zj/mail/gt') {
            return http.Response(
              jsonEncode({'ret': 200, 'tk': 'ticket-1'}),
              200,
            );
          }
          if (request.method == 'POST' && request.url.path == '/dl/zj/mail/l') {
            return http.Response(
              jsonEncode({
                'ret': 200,
                'nextUrls': [
                  'https://evil.example/exfil',
                  'https://163.com.evil.example/dl/zj/mail/go?ticket=bad',
                  'https://dl.reg.163.com/dl/zj/mail/go?ticket=good',
                  'https://reg.163.com/step1',
                  for (var i = 0; i < 20; i++) 'https://sub.126.com/extra/$i',
                ],
              }),
              200,
            );
          }
          if (request.method == 'POST' && request.url.path == '/dl/zj/mail/go') {
            return http.Response(
              jsonEncode({'ret': 200}),
              200,
              headers: {
                'set-cookie':
                    'S_INFO=s-val; Path=/; Secure, P_INFO=p-val; Path=/; Secure',
              },
            );
          }
          if (request.method == 'GET') {
            getRequests.add(request);
            expect(request.followRedirects, isFalse);
            if (request.url.host == 'reg.163.com' &&
                request.url.path == '/step1') {
              return http.Response(
                '',
                302,
                headers: {
                  'location': 'https://login.netease.com/step2',
                  'set-cookie': 'STEP1=ok; Path=/',
                },
              );
            }
            if (request.url.host == 'login.netease.com' &&
                request.url.path == '/step2') {
              return http.Response(
                '',
                302,
                headers: {
                  'location': 'https://evil.example/redirect-steal',
                  'set-cookie': 'STEP2=ok; Path=/',
                },
              );
            }
            trustedGetCalls++;
            return http.Response('', 200);
          }
          if (request.method == 'POST' && request.url.path == '/users/login') {
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          throw StateError('Unexpected request: ${request.method} ${request.url}');
        });

        final session = await LoginService.loginWithEmail(
          email: 'dev@163.com',
          password: 'test-password',
        );

        expect(requestedHosts, isNot(contains('evil.example')));
        expect(requestedHosts, isNot(contains('163.com.evil.example')));
        expect(requestedHosts, contains('reg.163.com'));
        expect(requestedHosts, contains('login.netease.com'));
        expect(session.cookies, containsPair('STEP1', 'ok'));
        expect(session.cookies, containsPair('STEP2', 'ok'));
        // 4 initial entries + 12 extra entries = 16 max inspected entries.
        expect(trustedGetCalls, 12);
        expect(getRequests, isNotEmpty);
      },
    );
  });

  group('2. VDF background isolate execution and parameter safety caps', () {
    late _MemoryPreferences preferences;
    late MemorySecretStore secrets;
    late http.Client Function() previousClientFactory;
    late Future<PreferenceStore> Function() previousPreferences;
    late Future<SecretStore> Function() previousSecrets;

    setUp(() {
      previousClientFactory = LoginService.clientFactory;
      previousPreferences = CoreRuntime.preferences;
      previousSecrets = CoreRuntime.secrets;
      preferences = _MemoryPreferences();
      secrets = MemorySecretStore();
      CoreRuntime.preferences = () async => preferences;
      CoreRuntime.secrets = () async => secrets;
    });

    tearDown(() {
      LoginService.clientFactory = previousClientFactory;
      CoreRuntime.preferences = previousPreferences;
      CoreRuntime.secrets = previousSecrets;
    });

    test('solves valid VDF proof in background isolate during login', () async {
      var sawLoginCall = false;
      LoginService.clientFactory = () => MockClient((request) async {
        if (request.url.path == '/dl/zj/mail/ini') {
          return http.Response(
            jsonEncode({'ret': 201, 'capFlag': 0, 'capId': 'cap'}),
            200,
          );
        }
        if (request.url.path == '/dl/zj/mail/powGetP') {
          return http.Response(
            jsonEncode({
              'ret': 200,
              'pVInfo': {
                'needCheck': true,
                'hashFunc': 'VDF_FUNCTION',
                'sid': 'vdf-sid-1',
                'minTime': 1,
                'maxTime': 50,
                'args': {
                  'puzzle': 'p1',
                  'mod': 'ff7f',
                  'x': '1234',
                  't': 5,
                },
              },
            }),
            200,
          );
        }
        if (request.url.path == '/dl/zj/mail/gt') {
          return http.Response(jsonEncode({'ret': 200, 'tk': 'tk1'}), 200);
        }
        if (request.url.path == '/dl/zj/mail/l') {
          sawLoginCall = true;
          return http.Response(
            jsonEncode({
              'ret': 200,
              'nextUrls': ['https://dl.reg.163.com/dl/zj/mail/go?ticket=ok'],
            }),
            200,
          );
        }
        if (request.url.path == '/dl/zj/mail/go') {
          return http.Response(
            jsonEncode({'ret': 200}),
            200,
            headers: {
              'set-cookie': 'S_INFO=s; Path=/, P_INFO=p; Path=/',
            },
          );
        }
        if (request.url.path == '/users/login') {
          return http.Response(jsonEncode({'status': 'ok'}), 200);
        }
        throw StateError('Unexpected: ${request.url}');
      });

      final session = await LoginService.loginWithEmail(
        email: 'dev@163.com',
        password: 'test-password',
      );
      expect(sawLoginCall, isTrue);
      expect(session.cookies['S_INFO'], 's');
    });

    for (final caseEntry in <String, Map<String, dynamic>>{
      'excessive maxTime': {
        'needCheck': true,
        'hashFunc': 'VDF_FUNCTION',
        'sid': 'sid',
        'minTime': 10,
        'maxTime': 600000,
        'args': {'puzzle': 'p', 'mod': 'ff7f', 'x': '12', 't': 5},
      },
      'excessive modulus bit-width': {
        'needCheck': true,
        'hashFunc': 'VDF_FUNCTION',
        'sid': 'sid',
        'minTime': 1,
        'maxTime': 50,
        'args': {
          'puzzle': 'p',
          'mod': 'f' * 2048,
          'x': '12',
          't': 5,
        },
      },
      'zero modulus': {
        'needCheck': true,
        'hashFunc': 'VDF_FUNCTION',
        'sid': 'sid',
        'minTime': 1,
        'maxTime': 50,
        'args': {'puzzle': 'p', 'mod': '0', 'x': '12', 't': 5},
      },
    }.entries) {
      test('rejects malicious VDF parameters (${caseEntry.key})', () async {
        LoginService.clientFactory = () => MockClient((request) async {
          if (request.url.path == '/dl/zj/mail/ini') {
            return http.Response(
              jsonEncode({'ret': 201, 'capFlag': 0, 'capId': 'cap'}),
              200,
            );
          }
          if (request.url.path == '/dl/zj/mail/powGetP') {
            return http.Response(
              jsonEncode({'ret': 200, 'pVInfo': caseEntry.value}),
              200,
            );
          }
          throw StateError('Should fail before ${request.url}');
        });

        await expectLater(
          LoginService.loginWithEmail(
            email: 'dev@163.com',
            password: 'test-password',
          ),
          throwsA(isA<McDevException>()),
        );
      });
    }
  });

  group('3. 401 expiry deduplication, sessionRevision & McDevApi hardening', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      AppSecretStore.testOverride = null;
    });

    test(
      'concurrent notifySessionExpired deduplicates writes, events and increments sessionRevision once',
      () async {
        final slowStore = _SlowSecretStore();
        slowStore.values['login_session_v1'] = jsonEncode({
          'version': 1,
          'email': 'active@163.com',
          'kind': 'domestic',
          'expires_at': DateTime.now()
              .add(const Duration(days: 2))
              .millisecondsSinceEpoch,
          'cookies': {'S_INFO': 'live-s', 'P_INFO': 'live-p'},
        });
        AppSecretStore.testOverride = slowStore;

        final events = <String?>[];
        final sub = LoginCookieHelper.onSessionExpired.listen(events.add);
        addTearDown(sub.cancel);

        final beforeRevision = LoginCookieHelper.sessionRevision.value;
        await Future.wait([
          LoginCookieHelper.notifySessionExpired(),
          LoginCookieHelper.notifySessionExpired(),
          LoginCookieHelper.notifySessionExpired(),
          LoginCookieHelper.notifySessionExpired(),
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(slowStore.writeCount, 1);
        expect(events, ['active@163.com']);
        expect(LoginCookieHelper.sessionRevision.value, beforeRevision + 1);
      },
    );

    test(
      'fetchIncomeWithRetry does not retry 401/403/404 or business errors',
      () async {
        final mod = ModItem(id: '123', name: '测试作品');
        final range = IncomeDateRange(
          start: DateTime(2026, 9, 1),
          end: DateTime(2026, 9, 2),
        );

        for (final status in [401, 403, 404]) {
          var calls = 0;
          final api = McDevApi(
            cookie: 'S_INFO=x',
            category: 'pe',
            client: MockClient((_) async {
              calls++;
              return http.Response('{"status":"error"}', status);
            }),
          );
          await expectLater(
            api.fetchIncomeWithRetry(mod, range),
            throwsA(
              isA<McDevException>().having(
                (e) => e.statusCode,
                'statusCode',
                status,
              ),
            ),
          );
          expect(calls, 1, reason: 'HTTP $status must not be retried');
        }

        var businessCalls = 0;
        final businessApi = McDevApi(
          cookie: 'S_INFO=x',
          category: 'pe',
          client: MockClient((_) async {
            businessCalls++;
            return http.Response(
              jsonEncode({'status': 'error', 'msg': '无效作品'}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        await expectLater(
          businessApi.fetchIncomeWithRetry(mod, range),
          throwsA(isA<McDevException>()),
        );
        expect(businessCalls, 1);
      },
    );

    test('fetchIncomeWithRetry still retries transient 5xx errors', () async {
      final mod = ModItem(id: '123', name: '测试作品');
      final range = IncomeDateRange(
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 9, 2),
      );
      var calls = 0;
      final api = McDevApi(
        cookie: 'S_INFO=x',
        category: 'pe',
        client: MockClient((_) async {
          calls++;
          if (calls == 1) {
            return http.Response('{"status":"error"}', 503);
          }
          return http.Response(
            jsonEncode({
              'status': 'ok',
              'data': {
                'total_diamonds': 500,
                'total_points': 10,
                'count': 0,
                'orders': [],
              },
            }),
            200,
          );
        }),
      );

      final summary = await api.fetchIncomeWithRetry(mod, range);
      expect(calls, 2);
      expect(summary.totalDiamonds, 500);
      expect(summary.error, isNull);
    });

    test('McDevApi.close only closes internally owned client', () {
      final external = _TrackingClient();
      final api = McDevApi(cookie: 'x', category: 'pe', client: external);
      api.close();
      expect(external.closed, isFalse);
      external.close();
      expect(external.closed, isTrue);
    });

    test('rejects invalid URL path segments across resource and income APIs', () async {
      final api = McDevApi(
        cookie: 'x',
        category: '../evil',
        client: MockClient((_) async => throw StateError('must not send')),
      );
      await expectLater(api.fetchMods(), throwsArgumentError);

      final validApi = McDevApi(
        cookie: 'x',
        category: 'pe',
        client: MockClient((_) async => throw StateError('must not send')),
      );
      final badSegments = ['../admin', 'a/b', 'id with space', 'bad\nseg', ''];
      for (final bad in badSegments) {
        await expectLater(
          validApi.fetchResources(resourceCategory: bad),
          throwsArgumentError,
        );
        await expectLater(
          validApi.fetchResourceDetail(resourceCategory: 'pe', itemId: bad),
          throwsArgumentError,
        );
        await expectLater(
          validApi.saveResource(
            resourceCategory: 'pe',
            itemId: bad == '' ? 'bad/id' : bad,
            payload: {},
          ),
          throwsArgumentError,
        );
        await expectLater(
          validApi.changeResourceStatus(
            resourceCategory: 'pe',
            itemId: '123',
            action: bad,
          ),
          throwsArgumentError,
        );
        await expectLater(
          validApi.deleteResource(resourceCategory: 'pe', itemId: bad),
          throwsArgumentError,
        );
        await expectLater(
          validApi.fetchResourceFeedbacks(resourceCategory: 'pe', itemId: bad),
          throwsArgumentError,
        );
        await expectLater(
          validApi.resourcePostAction(
            resourceCategory: 'pe',
            itemId: '123',
            action: bad,
            payload: {},
          ),
          throwsArgumentError,
        );
        await expectLater(
          validApi.fetchIncome(
            ModItem(id: bad, name: 'x'),
            IncomeDateRange(
              start: DateTime(2026, 9, 1),
              end: DateTime(2026, 9, 2),
            ),
          ),
          throwsArgumentError,
        );
      }
    });

    test(
      'encodeSignedResourceJson preserves commas and colons inside string values',
      () async {
        final formatted = encodeSignedResourceJson({
          'url': 'https://x19.fp.ps.netease.com/file/a,b?k="v":1',
          'tags': ['x,y', 'a":b'],
          'meta': {'nested': '1,2,3', 'count': 4},
        });
        expect(
          formatted,
          '{"url": "https://x19.fp.ps.netease.com/file/a,b?k=\\"v\\":1", '
          '"tags": ["x,y", "a\\":b"], '
          '"meta": {"nested": "1,2,3", "count": 4}}',
        );

        final api = McDevApi(
          cookie: 'S_INFO=x',
          category: 'pe',
          client: MockClient((request) async {
            if (request.url.path == '/filepicker/file_token') {
              return http.Response(
                jsonEncode({
                  'status': 'ok',
                  'data': {'token': 'tok'},
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'url': 'https://x19.fp.ps.netease.com/file/a,b',
                'note': 'key":val,keep',
                'fsize': 3,
              }),
              200,
              headers: {'x-ntes-signature': 'sig-1'},
            );
          }),
        );
        final uploaded = await api.uploadResourceFile(
          name: 'a,b.zip',
          length: 3,
          stream: Stream.value([1, 2, 3]),
          fileType: 'zip_package',
        );
        expect(
          uploaded.body,
          '{"url": "https://x19.fp.ps.netease.com/file/a,b", '
          '"note": "key\\":val,keep", "fsize": 3}',
        );
      },
    );
  });

  group('4. CSV formula injection defense', () {
    test('neutralizes formula prefixes while keeping pure numbers intact', () {
      expect(formatSafeCsvCell('=SUM(A1:A2)'), '"\'=SUM(A1:A2)"');
      expect(formatSafeCsvCell('+cmd|/C calc!A0'), '"\'+cmd|/C calc!A0"');
      expect(formatSafeCsvCell('-1+1'), '"\'-1+1"');
      expect(formatSafeCsvCell('@SUM(1,2)'), '"\'@SUM(1,2)"');
      expect(formatSafeCsvCell('\t=1+1'), '"\'\t=1+1"');
      expect(formatSafeCsvCell('\r=1+1'), '"\'\r=1+1"');

      // Pure numbers (including negative decimals) must not be altered.
      expect(formatSafeCsvCell(-12.34), '"-12.34"');
      expect(formatSafeCsvCell('-12.34'), '"-12.34"');
      expect(formatSafeCsvCell(-2), '"-2"');
      expect(formatSafeCsvCell('+42'), '"+42"');
      expect(formatSafeCsvCell('normal,"text"'), '"normal,""text"""');
    });

    test('buildLeaderboardCsv neutralizes malicious entry fields', () {
      final csv = buildLeaderboardCsv([
        LeaderboardExportRow(
          type: 'pe_hot',
          kind: 'mods',
          entry: LeaderboardEntry(
            {
              'rank': 1,
              'item_id': '100',
              'item_name': '=HYPERLINK("https://evil.example")',
              'developer_name': '@author',
              'rank_change': -3,
            },
            type: 'pe_hot',
            fallbackRank: 1,
          ),
        ),
      ]);
      expect(csv, contains('"\'=HYPERLINK(""https://evil.example"")"'));
      expect(csv, contains('"\'@author"'));
      expect(csv, contains('"-3"'));
    });

    test('CLI income CSV neutralizes formula-prefixed mod names', () async {
      resetTestDesktopSecretStores();
      final temp = await Directory.systemTemp.createTemp('mcdev-csv-test-');
      addTearDown(() async {
        resetTestDesktopSecretStores();
        await temp.delete(recursive: true);
      });

      final csvPath = '${temp.path}/income.csv';
      final output = <String>[];
      final exitCode = await McdevCli(
        output: output.add,
        diagnostic: (_) {},
        environment: {'MCDEV_COOKIE': 'S_INFO=test'},
        apiFactory: (cookie, category) => McDevApi(
          cookie: cookie,
          category: category,
          client: MockClient((r) async {
            if (r.url.path == '/items/categories/pe/') {
              return http.Response(
                jsonEncode({
                  'status': 'ok',
                  'data': {
                    'count': 1,
                    'item': [
                      {
                        'item_id': '101',
                        'item_name': '=cmd|calc',
                        'price': 100,
                        'status': 'online',
                      },
                    ],
                  },
                }),
                200,
              );
            }
            if (r.url.path.contains('day_detail')) {
              return http.Response(
                jsonEncode({
                  'status': 'ok',
                  'data': {'data': []},
                }),
                200,
              );
            }
            if (r.url.path.endsWith('/incomes/')) {
              return http.Response(
                jsonEncode({
                  'status': 'ok',
                  'data': {
                    'total_diamonds': 1000,
                    'total_points': 0,
                    'count': 1,
                    'orders': [],
                  },
                }),
                200,
              );
            }
            throw StateError('Unexpected: ${r.url}');
          }),
        ),
      ).run([
        '--home',
        temp.path,
        'income',
        '--from',
        '2026-09-01',
        '--to',
        '2026-09-02',
        '--csv',
        csvPath,
      ]);

      expect(exitCode, 0);
      final csvText = await File(csvPath).readAsString();
      expect(csvText, contains('"\'=cmd|calc"'));
      expect(csvText, contains('"1000"'));
    });
  });

  group('5. Async logging, rotation and mobile path safety', () {
    tearDown(() async {
      await app_logger.resetForTesting();
    });

    test('writes queued logs asynchronously in order and rotates at size limit', () async {
      final temp = await Directory.systemTemp.createTemp('mcdev-log-test-');
      addTearDown(() => temp.delete(recursive: true));

      await app_logger.init(
        logDirectory: temp.path,
        maxFileBytes: 256,
      );
      for (var i = 0; i < 12; i++) {
        app_logger.info('entry-$i-${'x' * 40}');
      }
      await app_logger.flush();

      final logFile = File('${temp.path}${Platform.pathSeparator}app.log');
      final backupFile = File('${temp.path}${Platform.pathSeparator}app.log.1');
      expect(await logFile.exists(), isTrue);
      expect(await backupFile.exists(), isTrue);
      expect(await logFile.length(), lessThanOrEqualTo(256));
      final combined =
          '${await backupFile.readAsString()}${await logFile.readAsString()}';
      expect(combined, contains('entry-11-'));
    });

    test('resolveLogDirectoryForPlatform uses systemTemp on Android/iOS', () {
      final androidDir = app_logger.resolveLogDirectoryForPlatform(
        appFolderName: 'ConsMelt',
        isWindows: false,
        isMacOS: false,
        isLinux: false,
        isAndroid: true,
        isIOS: false,
        environment: const {},
        systemTempPath: '/data/local/tmp',
        pathSeparator: '/',
      );
      final iosDir = app_logger.resolveLogDirectoryForPlatform(
        appFolderName: 'ConsMelt',
        isWindows: false,
        isMacOS: false,
        isLinux: false,
        isAndroid: false,
        isIOS: true,
        environment: const {},
        systemTempPath: '/private/var/mobile/tmp',
        pathSeparator: '/',
      );
      expect(androidDir, '/data/local/tmp/ConsMelt/logs');
      expect(iosDir, '/private/var/mobile/tmp/ConsMelt/logs');
    });

    test('init handles unwritable path gracefully without throwing', () async {
      final temp = await Directory.systemTemp.createTemp('mcdev-log-ro-');
      addTearDown(() => temp.delete(recursive: true));
      final blockingFile = File('${temp.path}/not_a_dir');
      await blockingFile.writeAsString('file');

      await app_logger.init(logDirectory: '${blockingFile.path}/nested');
      expect(app_logger.logFilePath, isNull);
      app_logger.info('still safe without file');
      await app_logger.flush();
    });
  });

  group('6. Native secret store consistency', () {
    test(
      'LinuxSecretStore uses unified attributes and migrates legacy FFI entries',
      () async {
        final temp = await Directory.systemTemp.createTemp('mcdev-linux-sec-');
        addTearDown(() => temp.delete(recursive: true));

        final backend = _InMemoryLinuxBackend();
        // Seed a legacy FFI entry (xdg:schema without `service` attribute).
        await backend.store(
          schemaName: 'com.aimessoft.consmelt.session',
          matchSchemaName: true,
          label: 'legacy',
          attributes: {'scope': 'scopeA', 'key': 'session'},
          value: '{"legacy":true}',
        );

        final store = LinuxSecretStore(
          scope: 'scopeA',
          lockPath: '${temp.path}/secrets.lock',
          backend: backend,
        );

        // Reading migrates legacy entry to canonical attributes and removes legacy.
        expect(await store.read('session'), '{"legacy":true}');
        expect(
          await backend.lookup(
            schemaName: 'org.freedesktop.Secret.Generic',
            matchSchemaName: false,
            attributes: {
              'service': 'com.aimessoft.consmelt.session',
              'scope': 'scopeA',
              'key': 'session',
            },
          ),
          '{"legacy":true}',
        );
        expect(
          await backend.lookup(
            schemaName: 'com.aimessoft.consmelt.session',
            matchSchemaName: true,
            attributes: {'scope': 'scopeA', 'key': 'session'},
          ),
          isNull,
        );

        // Overwriting & deleting uses the unified canonical attributes.
        await store.write('session', '{"updated":true}');
        expect(await store.read('session'), '{"updated":true}');
        await store.delete('session');
        expect(await store.read('session'), isNull);
      },
    );

    test(
      'WindowsSecretStore generational chunking prevents old/new chunk mixing on crash',
      () async {
        final temp = await Directory.systemTemp.createTemp('mcdev-win-sec-');
        addTearDown(() => temp.delete(recursive: true));

        final backend = _InMemoryWindowsBackend();
        final store = WindowsSecretStore(
          directory: temp.path,
          scope: 'scopeW',
          lockPath: '${temp.path}/secrets.lock',
          credentialBackend: backend,
        );

        final payloadV1 = 'A' * 5000;
        await store.write('k', payloadV1);
        expect(await store.read('k'), payloadV1);
        final v1Targets = backend.entries.keys.toSet();
        expect(v1Targets.length, 4); // manifest + 3 chunks

        // Simulate failure on the 2nd chunk write during payloadV2 overwrite.
        backend.resetWriteCounter();
        backend.failOnWriteCall = 2;
        final payloadV2 = 'B' * 5000;
        await expectLater(
          store.write('k', payloadV2),
          throwsStateError,
        );
        backend.failOnWriteCall = null;

        // Previous value must remain 100% intact with zero mixed chunks and no orphan chunks.
        expect(await store.read('k'), payloadV1);
        expect(backend.entries.keys.toSet(), v1Targets);

        // Successful generational overwrite cleans up all old-generation chunks.
        await store.write('k', payloadV2);
        expect(await store.read('k'), payloadV2);
        expect(backend.entries.keys.length, 4);
        final v2ChunkKeys = backend.entries.keys
            .where((k) => k.contains('#'))
            .toSet();
        final v1ChunkKeys = v1Targets.where((k) => k.contains('#')).toSet();
        expect(v2ChunkKeys.intersection(v1ChunkKeys), isEmpty);

        // Backward compatibility: legacy un-generationed chunks still read and clean up.
        backend.entries.clear();
        backend.entries['mcdev_income:scopeW:legacy'] = Uint8List.fromList(
          utf8.encode(jsonEncode({'__mcdev_chunks__': 2})),
        );
        backend.entries['mcdev_income:scopeW:legacy#0'] = Uint8List.fromList(
          utf8.encode('hello-'),
        );
        backend.entries['mcdev_income:scopeW:legacy#1'] = Uint8List.fromList(
          utf8.encode('world'),
        );
        expect(await store.read('legacy'), 'hello-world');
        await store.write('legacy', 'small');
        expect(await store.read('legacy'), 'small');
        expect(backend.entries.containsKey('mcdev_income:scopeW:legacy#0'), isFalse);
        expect(backend.entries.containsKey('mcdev_income:scopeW:legacy#1'), isFalse);
      },
    );
  });
}

class _MemoryPreferences implements PreferenceStore {
  final values = <String, Object>{};
  @override
  String? getString(String key) => values[key] as String?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  Set<String> getKeys() => values.keys.toSet();
  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> setInt(String key, int value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    values.remove(key);
    return true;
  }

  @override
  Future<void> apply(Map<String, Object?> changes) async {
    for (final entry in changes.entries) {
      if (entry.value == null) {
        values.remove(entry.key);
      } else {
        values[entry.key] = entry.value!;
      }
    }
  }
}

class _SlowSecretStore implements SecretStore {
  final values = <String, String>{};
  var writeCount = 0;

  @override
  Future<String?> read(String key) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    writeCount++;
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _TrackingClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    throw UnimplementedError();
  }

  @override
  void close() {
    closed = true;
  }
}

class _InMemoryLinuxBackend implements LinuxSecretBackend {
  final _items = <({String schema, Map<String, String> attrs, String value})>[];

  bool _matches(
    ({String schema, Map<String, String> attrs, String value}) item, {
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) {
    if (matchSchemaName && item.schema != schemaName) return false;
    for (final entry in attributes.entries) {
      if (item.attrs[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  Future<String?> lookup({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) async {
    for (final item in _items) {
      if (_matches(
        item,
        schemaName: schemaName,
        matchSchemaName: matchSchemaName,
        attributes: attributes,
      )) {
        return item.value;
      }
    }
    return null;
  }

  @override
  Future<void> store({
    required String schemaName,
    required bool matchSchemaName,
    required String label,
    required Map<String, String> attributes,
    required String value,
  }) async {
    await clear(
      schemaName: schemaName,
      matchSchemaName: matchSchemaName,
      attributes: attributes,
    );
    _items.add((
      schema: schemaName,
      attrs: Map<String, String>.from(attributes),
      value: value,
    ));
  }

  @override
  Future<void> clear({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) async {
    _items.removeWhere(
      (item) => _matches(
        item,
        schemaName: schemaName,
        matchSchemaName: matchSchemaName,
        attributes: attributes,
      ),
    );
  }
}

class _InMemoryWindowsBackend implements WindowsCredentialBackend {
  final entries = <String, Uint8List>{};
  int? failOnWriteCall;
  int _writeCounter = 0;

  void resetWriteCounter() {
    _writeCounter = 0;
  }

  @override
  Uint8List? readRaw(String targetName) => entries[targetName];

  @override
  void writeRaw(String targetName, Uint8List bytes) {
    _writeCounter++;
    if (failOnWriteCall != null && _writeCounter == failOnWriteCall) {
      throw StateError('Simulated CredWriteW crash');
    }
    entries[targetName] = Uint8List.fromList(bytes);
  }

  @override
  void deleteRaw(String targetName) {
    entries.remove(targetName);
  }
}
