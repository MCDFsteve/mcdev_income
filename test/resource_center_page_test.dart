import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcdev_income/main.dart';
import 'package:oreui_flutter/oreui_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_test.dart' show host, viewport;

const _peItemId = '4685624094850259947';
const _peWeeklyItemId = '4685624094850259999';
const _pePrevWeekItemId = '4685624094850259888';
const _pcItemId = '4635523327531425944';
const _pcRelatedId = '4635523327531425955';
const _developerId = '1008611';

class ResourceCenterBackend {
  ResourceCenterBackend({
    this.cookie = 'developer-cookie=valid',
    this.canUsRank = true,
  });

  final String cookie;
  final bool canUsRank;
  final requests = <http.Request>[];
  final pcRankingBodies = <Map<String, dynamic>>[];

  http.Response _json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  McDevApi api() => McDevApi(
    cookie: cookie,
    category: 'pe',
    client: MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      final q = request.url.queryParameters;

      if (path.startsWith('/users/')) {
        return _json({
          'status': 'ok',
          'data': {'can_us_rank': canUsRank},
        });
      }

      if (path == '/square/us_hot_item_week_rank/') {
        final dateId = q['dateid'] ?? '';
        if (dateId == '20261119') {
          return _json({
            'status': 'ok',
            'data': [
              {
                'iid': _pePrevWeekItemId,
                'res_name': '上周雪域城堡',
                'developer_name': '北境工坊',
                'rn_all': 1,
                'cnt_buy_this': 4321,
                'star_adjusted': 4.6,
                'start_date': '20261113',
                'end_date': '20261119',
              },
            ],
          });
        }
        return _json({
          'status': 'ok',
          'data': [
            {
              'iid': _peWeeklyItemId,
              'res_name': '本周龙之谷',
              'developer_name': '方块工作室',
              'rn_all': 1,
              'cnt_buy_this': 8765,
              'star_adjusted': 4.8,
              'start_date': '20261120',
              'end_date': '20261126',
            },
            {
              'iid': _peItemId,
              'res_name': '森林探险',
              'developer_name': '森林作者',
              'rn_all': 2,
              'cnt_buy_this': 3210,
              'star_adjusted': 4.2,
              'start_date': '20261120',
              'end_date': '20261126',
            },
          ],
        });
      }

      if (path == '/square/rank_list_item_info/') {
        return _json({'status': 'ok', 'data': []});
      }

      if (path.startsWith('/square/')) {
        final type = q['type'] ?? 'pe_download';
        final firstType = q['first_type'] ?? '2';
        return _json({
          'status': 'ok',
          'data': {
            'count': 2,
            'data': [
              {
                'rank': 1,
                'item_id': _peItemId,
                'item_name': '$type-$firstType-森林探险',
                'developer_name': '方块工作室',
                'rank_metric_value': 9900,
                'star_adjusted': 4.5,
              },
            ],
          },
        });
      }

      if (path == '/item-download-info/query/ranking-list' ||
          path == '/item-like-info/query/ranking-list') {
        final body = Map<String, dynamic>.from(
          jsonDecode(request.body) as Map,
        );
        pcRankingBodies.add(body);
        final offset = (body['offset'] as num?)?.toInt() ?? 0;
        final itemType = (body['item_type'] as num?)?.toInt() ?? 2;
        final isLike = path.contains('like');
        final itemId = offset >= 16
            ? '4635523327531425999'
            : (itemType == 1 ? '4635523327531425977' : _pcItemId);
        return _json({
          'code': 0,
          'total': 32,
          'entities': [
            {
              'entity_id': itemId,
              'count': isLike ? 5500 : 12345,
              'like_count': 5500,
            },
          ],
        });
      }

      if (path == '/item-channel/query/search-item-channel-list-by-id') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final ids = (body['item_id_list'] as List).cast<String>();
        return _json({
          'code': 0,
          'entities': [
            for (final id in ids)
              {
                'item_id': id,
                'title_image_url': 'https://example.test/cover-$id.png',
              },
          ],
        });
      }

      if (path == '/item-channel/query/search-by-item-channel') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final id = '${body['item_id']}';
        return _json({
          'code': 0,
          'entity': {
            'item_id': id,
            'title_image_url': 'https://example.test/cover-$id.png',
          },
        });
      }

      if (path == '/item-price/query/search-by-items') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final ids = (body['item_ids'] as List).cast<String>();
        return _json({
          'code': 0,
          'entities': [
            for (final id in ids)
              {'item_id': id, 'diamonds': id == _pcItemId ? 150 : 0, 'points': 0},
          ],
        });
      }

      if (path == '/item-mc-version/query/search-by-items') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final ids = (body['item_ids'] as List).cast<String>();
        return _json({
          'code': 0,
          'entities': [
            for (final id in ids) ...[
              {'item_id': id, 'mc_version_id': 'v1'},
              {'item_id': id, 'mc_version_id': 'v2'},
            ],
          ],
        });
      }

      if (path == '/mc-version/query/search-by-ids') {
        return _json({
          'code': 0,
          'entities': [
            {'entity_id': 'v1', 'name': '1.12.2'},
            {'entity_id': 'v2', 'name': '1.20.1'},
          ],
        });
      }

      if (path == '/item/query/related') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final id = '${body['item_id']}';
        if (id == _pcRelatedId) {
          return _json({'code': 0, 'entities': []});
        }
        return _json({
          'code': 0,
          'entities': [
            {
              'entity_id': _pcRelatedId,
              'name': '一键整理背包',
              'developer_name': '效率工坊',
              'download_num': 88888,
            },
          ],
        });
      }

      if (path == '/item/query/search-by-iid') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final id = '${body['item_id']}';
        if (id == _pcRelatedId) {
          return _json({
            'code': 0,
            'entity': {
              'entity_id': _pcRelatedId,
              'name': '一键整理背包',
              'developer_name': '效率工坊',
              'item_version': '2.1',
              'download_num': 88888,
              'like_num': 4200,
              'publish_time': 1760000000,
              'brief_summary': '自动整理箱子与物品栏。',
            },
          });
        }
        if (id == '4635523327531425999') {
          return _json({
            'code': 0,
            'entity': {
              'entity_id': id,
              'name': '第二页端游组件',
              'developer_name': '分页作者',
              'item_version': '1.0',
              'download_num': 54321,
              'like_num': 1234,
              'publish_time': 1760000000,
              'brief_summary': '这是第二页的组件简介。',
            },
          });
        }
        if (id == '4635523327531425977') {
          return _json({
            'code': 0,
            'entity': {
              'entity_id': id,
              'name': '端游精选游戏',
              'developer_name': '玩法工坊',
              'item_version': '3.0',
              'download_num': 99999,
              'like_num': 6666,
              'publish_time': 1760000000,
              'brief_summary': '多人联机冒险地图。',
            },
          });
        }
        return _json({
          'code': 0,
          'entity': {
            'entity_id': id,
            'name': '连锁采集',
            'developer_name': '端游工作室',
            'item_version': '8.4',
            'download_num': 9794198,
            'like_num': 182677,
            'publish_time': 1763596800,
            'brief_summary': '支持自定义矿石与树木连锁采集。',
          },
        });
      }

      if (path == '/h5/pe-item-detail-v2') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final id = '${body['item_id']}';
        return _json({
          'code': 0,
          'entity': {
            'item_id': id,
            'res_name': id == _peWeeklyItemId ? '本周龙之谷' : '森林探险',
            'developer_name': '方块工作室',
            'developer_id': _developerId,
            'mod_version': '3.7',
            'download_num': '21322',
            'week_download_num': 4567,
            'stars': 4.8,
            'remark_num': 472,
            'comment_count': 530,
            'diamond': 300,
            'points': 0,
            'create_time': 1762819200,
            'refresh_time': 1764028800,
            'normal_number': '6702266',
            'info': '<p><strong>探索龙之谷世界</strong></p>',
          },
        });
      }

      if (path == '/h5/pe-developer-homepage/load_developer_homepage/get/') {
        return _json({
          'code': 0,
          'entity': {
            'developer_info_id': _developerId,
            'developer_name': '方块工作室',
            'class_name': '明星开发者',
            'grade': 6,
            'fellow_num': 12345,
            'short_intro': '<p>专注高质量冒险模组制作。</p>',
          },
        });
      }

      throw StateError('Unexpected request: ${request.method} ${request.url}');
    }),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('PE weekly new loads by default and switches to previous week', (
    tester,
  ) async {
    viewport(tester, const Size(1200, 800));
    final backend = ResourceCenterBackend();
    await tester.pumpWidget(
      host(
        ResourceCenterPage(
          apiFactory: backend.api,
          now: () => DateTime.utc(2026, 11, 26, 12),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('本周龙之谷'), findsOneWidget);
    expect(find.text('2026-11-20 ~ 11-26'), findsOneWidget);
    final nextWeekBtn = tester.widget<OreIconButton>(
      find.byKey(const ValueKey('resource-center-next-week')),
    );
    expect(nextWeekBtn.onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('resource-center-prev-week')));
    await tester.pumpAndSettle();

    expect(find.text('上周雪域城堡'), findsOneWidget);
    expect(find.text('2026-11-13 ~ 11-19'), findsOneWidget);
    expect(
      backend.requests.any(
        (r) =>
            r.url.path == '/square/us_hot_item_week_rank/' &&
            r.url.queryParameters['dateid'] == '20261119',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('PE channel switching and hiding pe_hot without can_us_rank', (
    tester,
  ) async {
    viewport(tester, const Size(1200, 800));
    final restricted = ResourceCenterBackend(canUsRank: false);
    await tester.pumpWidget(
      host(
        ResourceCenterPage(
          apiFactory: restricted.api,
          now: () => DateTime.utc(2026, 11, 26, 12),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('resource-center-channel-pe_hot')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('resource-center-channel-pe_download')),
    );
    await tester.pumpAndSettle();
    expect(find.text('pe_download-2-森林探险'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('resource-center-pe-kind-maps')));
    await tester.pumpAndSettle();
    expect(find.text('pe_download-1-森林探险'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('resource-center-channel-pe_sell')),
    );
    await tester.pumpAndSettle();
    expect(find.text('pe_sell-1-森林探险'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unauthenticated user sees PE login prompt, can browse PC catalog and paginate',
    (tester) async {
      viewport(tester, const Size(1200, 800));
      final backend = ResourceCenterBackend(cookie: '');
      await tester.pumpWidget(
        host(
          ResourceCenterPage(
            apiFactory: backend.api,
            now: () => DateTime.utc(2026, 11, 26, 12),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('resource-center-login-button')),
        findsOneWidget,
      );

      await tester.tap(find.text('端游 (PC)'));
      await tester.pumpAndSettle();

      expect(find.text('连锁采集'), findsOneWidget);
      expect(find.textContaining('150 钻石'), findsOneWidget);
      expect(find.text('支持自定义矿石与树木连锁采集。'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('resource-center-next-page')));
      await tester.pumpAndSettle();

      expect(find.text('第二页端游组件'), findsOneWidget);
      expect(
        backend.pcRankingBodies.any((body) => body['offset'] == 16),
        isTrue,
      );

      await tester.tap(find.byKey(const ValueKey('resource-center-pc-type-1')));
      await tester.pumpAndSettle();
      expect(find.text('端游精选游戏'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('PE keyword search aggregates results and clears back to browse', (
    tester,
  ) async {
    viewport(tester, const Size(1200, 800));
    final backend = ResourceCenterBackend();
    await tester.pumpWidget(
      host(
        ResourceCenterPage(
          apiFactory: backend.api,
          now: () => DateTime.utc(2026, 11, 26, 12),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('resource-center-search-field')),
      '森林',
    );
    await tester.tap(
      find.byKey(const ValueKey('resource-center-search-button')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('找到 1 条结果'), findsOneWidget);
    expect(find.text('森林探险'), findsOneWidget);
    expect(find.textContaining('本周上新'), findsWidgets);

    await tester.tap(
      find.byKey(const ValueKey('resource-center-clear-search')),
    );
    await tester.pumpAndSettle();

    expect(find.text('本周龙之谷'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unauthenticated direct ID lookup opens PE detail with metadata and developer profile',
    (tester) async {
      viewport(tester, const Size(1200, 800));
      final backend = ResourceCenterBackend(cookie: '');
      await tester.pumpWidget(
        host(
          ResourceCenterPage(
            apiFactory: backend.api,
            now: () => DateTime.utc(2026, 11, 26, 12),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('resource-center-search-field')),
        'https://example.test/share?item_id=$_peWeeklyItemId',
      );
      await tester.tap(
        find.byKey(const ValueKey('resource-center-search-button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('本周龙之谷'), findsOneWidget);
      expect(find.text('ID 直查 · 1 条结果'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('resource-center-card-$_peWeeklyItemId')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LeaderboardResourceDialog), findsOneWidget);
      expect(find.text('近 7 日下载'), findsOneWidget);
      expect(find.text('4,567'), findsOneWidget);
      expect(find.text('上架'), findsOneWidget);
      expect(find.text('更新'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('resource-developer-profile-button')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OreAlertDialog), findsOneWidget);
      expect(find.textContaining('明星开发者'), findsOneWidget);
      expect(find.textContaining('Lv.6'), findsOneWidget);
      expect(find.textContaining('12,345 粉丝'), findsOneWidget);
      expect(find.text('专注高质量冒险模组制作。', findRichText: true), findsOneWidget);

      await tester.tap(find.widgetWithText(OreButton, '关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(OreAlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PC detail displays cover, price, MC versions, and navigates related items',
    (tester) async {
      viewport(tester, const Size(1200, 800));
      final backend = ResourceCenterBackend(cookie: '');
      await tester.pumpWidget(
        host(
          ResourceCenterPage(
            apiFactory: backend.api,
            now: () => DateTime.utc(2026, 11, 26, 12),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('端游 (PC)'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('resource-center-card-$_pcItemId')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LeaderboardResourceDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('resource-title-icon')), findsOneWidget);
      expect(find.text('150 钻石'), findsWidgets);
      expect(find.text('支持版本'), findsOneWidget);
      expect(find.text('1.12.2 / 1.20.1'), findsOneWidget);
      expect(find.text('相关推荐'), findsOneWidget);
      expect(find.text('一键整理背包'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('resource-related-$_pcRelatedId')),
      );
      await tester.tap(
        find.byKey(const ValueKey('resource-related-$_pcRelatedId')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LeaderboardResourceDialog), findsOneWidget);
      expect(find.text('自动整理箱子与物品栏。'), findsOneWidget);
      expect(find.text('效率工坊'), findsNothing);
      expect(find.text('电脑版 · 效率工坊'), findsOneWidget);

      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is OreIconButton && w.tooltip == '关闭资源详情',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LeaderboardResourceDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(1200, 800), const Size(390, 844)]) {
    testWidgets('responsive layout renders cleanly without overflow at $size', (
      tester,
    ) async {
      viewport(tester, size);
      final backend = ResourceCenterBackend();
      await tester.pumpWidget(
        host(
          ResourceCenterPage(
            apiFactory: backend.api,
            now: () => DateTime.utc(2026, 11, 26, 12),
          ),
          dark: size.width < 800,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('本周龙之谷'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('端游 (PC)'));
      await tester.pumpAndSettle();
      expect(find.text('连锁采集'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('HomeShell lazily mounts ResourceCenterPage on tab selection', (
    tester,
  ) async {
    viewport(tester, const Size(1200, 800));
    var built = 0;
    await tester.pumpWidget(
      AppThemeController(
        notifier: ValueNotifier(ThemeMode.system),
        child: host(
          HomeShell(
            developmentSupported: false,
            resourceCenterPageBuilder: (_) {
              built++;
              return const Text('resource center stub');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(built, 0);

    await tester.tap(find.text('资源中心'));
    await tester.pumpAndSettle();
    expect(built, greaterThan(0));
    expect(find.text('resource center stub'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
