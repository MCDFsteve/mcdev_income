import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcdev_income/main.dart';
import 'package:oreui_flutter/oreui_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_test.dart' show host, viewport;

http.Response _jsonOk(Object data) => http.Response(
  jsonEncode({'status': 'ok', 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class _LifecycleProbe extends StatefulWidget {
  const _LifecycleProbe({required this.onInit, required this.onDispose});

  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Center(child: Text('探针页'));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'HomeShell preserves all persistent tab states across 900px breakpoint',
    (tester) async {
      viewport(tester, const Size(1100, 800));
      var probeInits = 0;
      var probeDisposes = 0;
      final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);
      addTearDown(themeMode.dispose);

      await tester.pumpWidget(
        AppThemeController(
          notifier: themeMode,
          child: MaterialApp(
            theme: oreAppTheme(),
            scrollBehavior: const OreScrollBehavior(),
            home: HomeShell(
              developmentSupported: false,
              resourceCenterPageBuilder: (_) => _LifecycleProbe(
                onInit: () => probeInits++,
                onDispose: () => probeDisposes++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('资源中心'));
      await tester.pumpAndSettle();
      expect(probeInits, 1);
      expect(probeDisposes, 0);

      final homeBefore = tester.state(find.byType(HomePage, skipOffstage: false));
      final incomeBefore = tester.state(
        find.byType(IncomePage, skipOffstage: false),
      );
      final modsBefore = tester.state(find.byType(ModsPage, skipOffstage: false));
      final resourceBefore = tester.state(
        find.byType(ResourceManagementPage, skipOffstage: false),
      );
      final mailboxBefore = tester.state(find.byType(MailboxButton));
      final mailboxWidgetBefore = tester.widget<MailboxButton>(
        find.byType(MailboxButton),
      );
      expect(mailboxWidgetBefore.refreshToken, isNull);

      // Resize across 900px: wide -> narrow -> wide
      tester.view.physicalSize = const Size(800, 800);
      await tester.pumpAndSettle();

      expect(probeInits, 1);
      expect(probeDisposes, 0);
      expect(
        identical(
          homeBefore,
          tester.state(find.byType(HomePage, skipOffstage: false)),
        ),
        isTrue,
      );
      expect(
        identical(
          incomeBefore,
          tester.state(find.byType(IncomePage, skipOffstage: false)),
        ),
        isTrue,
      );
      expect(
        identical(
          modsBefore,
          tester.state(find.byType(ModsPage, skipOffstage: false)),
        ),
        isTrue,
      );
      expect(
        identical(
          resourceBefore,
          tester.state(find.byType(ResourceManagementPage, skipOffstage: false)),
        ),
        isTrue,
      );
      expect(
        identical(mailboxBefore, tester.state(find.byType(MailboxButton))),
        isTrue,
      );

      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpAndSettle();

      expect(probeInits, 1);
      expect(probeDisposes, 0);
      expect(
        identical(
          modsBefore,
          tester.state(find.byType(ModsPage, skipOffstage: false)),
        ),
        isTrue,
      );
      expect(
        identical(mailboxBefore, tester.state(find.byType(MailboxButton))),
        isTrue,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('MailboxButton refreshes on sessionRevision and unsubscribes', (
    tester,
  ) async {
    var unread = 2;
    var requests = 0;

    McDevApi api() => McDevApi(
      cookie: 'test',
      category: 'pe',
      client: MockClient((r) async {
        if (r.url.path == '/mailbox/unread/count') {
          requests++;
          return _jsonOk({'count': unread});
        }
        throw StateError('Unexpected request: ${r.url}');
      }),
    );

    await tester.pumpWidget(host(MailboxButton(apiFactory: api)));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('2'), findsOneWidget);

    unread = 5;
    LoginCookieHelper.sessionRevision.value++;
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('5'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    LoginCookieHelper.sessionRevision.value++;
    await tester.pump();
    expect(requests, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ModsPage ignores stale category response on rapid PE/Java switch', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    final slowPeMods = Completer<void>();

    McDevApi api(String category) => McDevApi(
      cookie: 'test',
      category: category,
      client: MockClient((r) async {
        if (r.url.path.startsWith('/items/categories/')) {
          if (category == 'pe') {
            await slowPeMods.future;
          }
          return _jsonOk({
            'count': 1,
            'item': [
              {
                'item_id': category == 'pe' ? 'pe-1' : 'java-1',
                'item_name': category == 'pe' ? 'PE 慢响应组件' : 'Java 新组件',
                'price': 0,
                'status': 'online',
              },
            ],
          });
        }
        if (r.url.path == '/data_analysis/day_detail/') {
          return _jsonOk({
            'data': [
              {
                'iid': category == 'pe' ? 'pe-1' : 'java-1',
                'download_num': category == 'pe' ? 111 : 999,
              },
            ],
          });
        }
        throw StateError('Unexpected request: ${r.url}');
      }),
    );

    await tester.pumpWidget(host(ModsPage(apiFactory: api)));
    await tester.pump();

    // Switch to Java while PE request is still pending.
    await tester.tap(find.text('Java'));
    await tester.pumpAndSettle();
    expect(find.text('Java 新组件'), findsOneWidget);
    expect(find.text('PE 慢响应组件'), findsNothing);

    // Complete slow PE response; it must be discarded.
    slowPeMods.complete();
    await tester.pumpAndSettle();
    expect(find.text('Java 新组件'), findsOneWidget);
    expect(find.text('PE 慢响应组件'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ModsPage ignores stale sales response after switching category', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    final slowPeSales = Completer<void>();

    McDevApi api(String category) => McDevApi(
      cookie: 'test',
      category: category,
      client: MockClient((r) async {
        if (r.url.path.startsWith('/items/categories/')) {
          return _jsonOk({
            'count': 1,
            'item': [
              {
                'item_id': 'shared-id',
                'item_name': category == 'pe' ? 'PE 组件' : 'Java 组件',
                'price': 0,
                'status': 'online',
              },
            ],
          });
        }
        if (r.url.path == '/data_analysis/day_detail/') {
          if (category == 'pe') {
            await slowPeSales.future;
          }
          return _jsonOk({
            'data': [
              {
                'iid': 'shared-id',
                'download_num': category == 'pe' ? 111 : 999,
              },
            ],
          });
        }
        throw StateError('Unexpected request: ${r.url}');
      }),
    );

    await tester.pumpWidget(host(ModsPage(apiFactory: api)));
    await tester.pump();
    await tester.pump();
    expect(find.text('PE 组件'), findsOneWidget);

    await tester.tap(find.text('Java'));
    await tester.pumpAndSettle();
    expect(find.text('Java 组件'), findsOneWidget);
    expect(find.text('总销量: 999'), findsOneWidget);

    slowPeSales.complete();
    await tester.pumpAndSettle();
    expect(find.text('Java 组件'), findsOneWidget);
    expect(find.text('总销量: 999'), findsOneWidget);
    expect(find.text('总销量: 111'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomePage ignores stale overview response after session switch', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    final slowFirstOverview = Completer<void>();
    var overviewCall = 0;

    McDevApi api() => McDevApi(
      cookie: 'test',
      category: 'pe',
      client: MockClient((r) async {
        if (r.url.path == '/data_analysis/overview/') {
          final current = ++overviewCall;
          if (current == 1) {
            await slowFirstOverview.future;
            return _jsonOk({'this_month_diamond': 111111});
          }
          return _jsonOk({'this_month_diamond': 222222});
        }
        if (r.url.path.startsWith('/users/')) {
          return _jsonOk({'can_us_rank': true});
        }
        if (r.url.path.startsWith('/square/')) {
          return _jsonOk({'count': 0, 'data': []});
        }
        throw StateError('Unexpected request: ${r.url}');
      }),
    );

    await tester.pumpWidget(host(HomePage(apiFactory: api)));
    await tester.pump();

    LoginCookieHelper.sessionRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text('222,222'), findsOneWidget);

    slowFirstOverview.complete();
    await tester.pumpAndSettle();
    expect(find.text('222,222'), findsOneWidget);
    expect(find.text('111,111'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ModsPage refreshes on sessionRevision and removes listener', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    var account = 'A';
    var listCalls = 0;

    McDevApi api(String category) => McDevApi(
      cookie: 'test',
      category: category,
      client: MockClient((r) async {
        if (r.url.path.startsWith('/items/categories/')) {
          listCalls++;
          return _jsonOk({
            'count': 1,
            'item': [
              {
                'item_id': 'mod-$account',
                'item_name': '账号$account模组',
                'price': 0,
                'status': 'online',
              },
            ],
          });
        }
        if (r.url.path == '/data_analysis/day_detail/') {
          return _jsonOk({'data': []});
        }
        throw StateError('Unexpected request: ${r.url}');
      }),
    );

    await tester.pumpWidget(host(ModsPage(apiFactory: api)));
    await tester.pumpAndSettle();
    expect(find.text('账号A模组'), findsOneWidget);
    expect(listCalls, 1);

    account = 'B';
    LoginCookieHelper.sessionRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text('账号B模组'), findsOneWidget);
    expect(find.text('账号A模组'), findsNothing);
    expect(listCalls, 2);

    await tester.pumpWidget(const SizedBox());
    LoginCookieHelper.sessionRevision.value++;
    await tester.pump();
    expect(listCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ResourceManagementPage refreshes on sessionRevision and removes listener',
    (tester) async {
      viewport(tester, const Size(1280, 900));
      var account = 'A';
      var listCalls = 0;

      McDevApi api() => McDevApi(
        cookie: 'test',
        category: 'pe',
        client: MockClient((r) async {
          if (r.url.path == '/items/categories/pe/') {
            listCalls++;
            return _jsonOk({
              'count': 1,
              'item': [
                {
                  'item_id': 'res-$account',
                  'item_name': '账号$account作品',
                  'status': 'online',
                  'price': 0,
                },
              ],
            });
          }
          if (r.url.path.startsWith('/users/')) {
            return _jsonOk({});
          }
          throw StateError('Unexpected request: ${r.url}');
        }),
      );

      await tester.pumpWidget(host(ResourceManagementPage(apiFactory: api)));
      await tester.pumpAndSettle();
      expect(find.text('账号A作品'), findsOneWidget);
      expect(listCalls, 1);

      account = 'B';
      LoginCookieHelper.sessionRevision.value++;
      await tester.pumpAndSettle();
      expect(find.text('账号B作品'), findsOneWidget);
      expect(find.text('账号A作品'), findsNothing);
      expect(listCalls, 2);

      await tester.pumpWidget(const SizedBox());
      LoginCookieHelper.sessionRevision.value++;
      await tester.pump();
      expect(listCalls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('IncomePage refreshes on sessionRevision and removes listener', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    var modCount = 1;
    var listCalls = 0;

    McDevApi api(String category) => McDevApi(
      cookie: 'test',
      category: category,
      client: MockClient((r) async {
        if (r.url.path.startsWith('/items/categories/')) {
          listCalls++;
          return _jsonOk({
            'count': modCount,
            'item': [
              for (var i = 1; i <= modCount; i++)
                {
                  'item_id': 'inc-$i',
                  'item_name': '收益模组$i',
                  'price': 100,
                  'status': 'online',
                },
            ],
          });
        }
        throw StateError('Unexpected request: ${r.url}');
      }),
    );

    await tester.pumpWidget(host(IncomePage(apiFactory: api)));
    await tester.pumpAndSettle();
    expect(find.text('当前：全部（1）'), findsOneWidget);
    expect(listCalls, 1);

    modCount = 2;
    LoginCookieHelper.sessionRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text('当前：全部（2）'), findsOneWidget);
    expect(listCalls, 2);

    await tester.pumpWidget(const SizedBox());
    LoginCookieHelper.sessionRevision.value++;
    await tester.pump();
    expect(listCalls, 2);
    expect(tester.takeException(), isNull);
  });
}
