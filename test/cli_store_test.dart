import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcdev_income/cli/cli.dart';
import 'package:mcdev_income/core.dart';
import 'package:mcdev_income/storage/desktop_secret_store_io.dart';

http.Response _jsonOk(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class _StoreBackend {
  final requests = <http.Request>[];
  final cookiesSeen = <String>[];
  bool emptyLatestWeek = false;
  String latestWeekDateId = WeeklyNewBatch.latestWeeklyNewDateId();

  McDevApi api(String cookie, String category) {
    cookiesSeen.add(cookie);
    return McDevApi(
      cookie: cookie,
      category: category,
      client: MockClient((request) async {
        requests.add(request);
        final host = request.url.host;
        final path = request.url.path;

        if (host == 'mc-launcher.webapp.163.com') {
          if (path == '/square/us_hot_item_week_rank/') {
            final dateId = request.url.queryParameters['dateid'] ?? '';
            if (emptyLatestWeek && dateId == latestWeekDateId) {
              return _jsonOk({'status': 'ok', 'data': []});
            }
            return _jsonOk({
              'status': 'ok',
              'data': [
                {
                  'iid': '4660000000000000001',
                  'res_name': '惊变生存扩展',
                  'developer_name': '像素工坊',
                  'icon_url': 'https://img.test/pe-new-1.png',
                  'rn_all': 1,
                  'cnt_buy_this': 12800,
                  'star_adjusted': 4.8,
                  'avg_role_time': 36.5,
                  'start_date': '20260327',
                  'end_date': dateId,
                  'week_of_year': 14,
                },
                {
                  'iid': '4660000000000000002',
                  'res_name': '空岛遗迹',
                  'developer_name': '海风团队',
                  'icon_url': 'https://img.test/pe-new-2.png',
                  'rn_all': 2,
                  'cnt_buy_this': 8600,
                  'star_adjusted': 4.6,
                  'start_date': '20260327',
                  'end_date': dateId,
                  'week_of_year': 14,
                },
              ],
            });
          }

          if (path == '/square/us_rank_list/' || path == '/square/rank_list/') {
            final type = request.url.queryParameters['type'] ?? '';
            final start =
                int.tryParse(request.url.queryParameters['start'] ?? '0') ?? 0;
            if (type.startsWith('pc_')) {
              return _jsonOk({
                'status': 'ok',
                'data': {
                  'count': 1,
                  'data': [
                    {
                      'item_id': '5770000000000000099',
                      'item_name': '端游惊变整合包',
                      'developer_name': '方块社',
                      'icon_url': 'https://img.test/pc-rank-99.png',
                      'rank': start + 1,
                      'rank_metric_value': 9900,
                    },
                  ],
                },
              });
            }
            return _jsonOk({
              'status': 'ok',
              'data': {
                'count': 3,
                'data': [
                  {
                    'item_id': '4660000000000000010',
                    'item_name': '星穹武器库',
                    'developer_name': '星河工作室',
                    'icon_url': 'https://img.test/pe-rank-10.png',
                    'rank': start + 1,
                    'rank_metric_value': 54321,
                    'star_adjusted': 4.9,
                  },
                  {
                    'item_id': '4660000000000000011',
                    'item_name': '惊变黎明',
                    'developer_name': '像素工坊',
                    'icon_url': 'https://img.test/pe-rank-11.png',
                    'rank': start + 2,
                    'rank_metric_value': 42000,
                    'star_adjusted': 4.7,
                  },
                ],
              },
            });
          }

          if (path == '/square/rank_list_item_info/') {
            return _jsonOk({
              'status': 'ok',
              'data': [
                {
                  'item_id': '4660000000000000012',
                  'item_name': '惊变起源',
                  'developer_name': '像素工坊',
                  'icon_url': 'https://img.test/pe-info-12.png',
                  'rank': 5,
                },
              ],
            });
          }
        }

        if (host == 'x19mclobt.nie.netease.com') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (path == '/item-download-info/query/ranking-list' ||
              path == '/item-like-info/query/ranking-list') {
            final offset = body['offset'] as int? ?? 0;
            if (offset > 0) {
              return _jsonOk({'code': 0, 'total': 2, 'entities': []});
            }
            return _jsonOk({
              'code': 0,
              'total': 2,
              'entities': [
                {
                  'entity_id': '5770000000000000001',
                  'count': 3200,
                  'like_count': 410,
                },
                {
                  'entity_id': '5770000000000000002',
                  'count': 1500,
                  'like_count': 220,
                },
              ],
            });
          }

          if (path == '/item-channel/query/search-item-channel-list-by-id') {
            return _jsonOk({
              'code': 0,
              'entities': [
                {
                  'item_id': '5770000000000000001',
                  'title_image_url': 'https://img.test/pc-cover-1.png',
                },
                {
                  'item_id': '5770000000000000002',
                  'title_image_url': 'https://img.test/pc-cover-2.png',
                },
              ],
            });
          }

          if (path == '/item-channel/query/search-by-item-channel') {
            final itemId = '${body['item_id']}';
            return _jsonOk({
              'code': 0,
              'entity': {
                'item_id': itemId,
                'title_image_url': 'https://img.test/pc-cover-$itemId.png',
              },
            });
          }

          if (path == '/item-price/query/search-by-items') {
            final ids = (body['item_ids'] as List).cast<String>();
            return _jsonOk({
              'code': 0,
              'entities': [
                for (final id in ids)
                  {
                    'item_id': id,
                    'diamonds': id.endsWith('1') ? 300 : 0,
                    'points': id.endsWith('1') ? 0 : 0,
                  },
              ],
            });
          }

          if (path == '/item/query/search-by-iid') {
            final itemId = '${body['item_id']}';
            return _jsonOk({
              'code': 0,
              'entity': {
                'entity_id': itemId,
                'name': itemId.endsWith('1') ? '端游惊变模组' : '机械动力工坊',
                'developer_name': '红石研究院',
                'brief_summary': '端游公开简介',
                'download_num': 88000,
                'like_num': 1234,
                'item_version': '1.2.3',
                'publish_time': 1711929600,
                'refresh_time': 1712016000,
                'tags': [
                  {'name': '科技'},
                  {'name': '冒险'},
                ],
              },
            });
          }

          if (path == '/item-mc-version/query/search-by-items') {
            final itemId = (body['item_ids'] as List).first.toString();
            return _jsonOk({
              'code': 0,
              'entities': [
                {'item_id': itemId, 'mc_version_id': 'v1201'},
                {'item_id': itemId, 'mc_version_id': 'v1192'},
              ],
            });
          }

          if (path == '/mc-version/query/search-by-ids') {
            return _jsonOk({
              'code': 0,
              'entities': [
                {'entity_id': 'v1201', 'name': '1.20.1'},
                {'entity_id': 'v1192', 'name': '1.19.2'},
              ],
            });
          }

          if (path == '/item/query/related') {
            return _jsonOk({
              'code': 0,
              'entities': [
                {
                  'entity_id': '5770000000000000009',
                  'name': '扩展配饰包',
                  'developer_name': '红石研究院',
                  'download_num': 4500,
                  'title_image_url': 'https://img.test/pc-rel-9.png',
                },
              ],
            });
          }
        }

        if (host == 'g79apigatewayobt.nie.netease.com') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (path == '/h5/pe-item-detail-v2') {
            final itemId = '${body['item_id']}';
            return _jsonOk({
              'code': 0,
              'entity': {
                'item_id': itemId,
                'res_name': '惊变生存扩展',
                'developer_name': '像素工坊',
                'developer_id': '98765432',
                'mod_version': '2.4.0',
                'info': '<p>完整手游玩法简介</p>',
                'vanity_number': '#123456',
                'download_num': 256000,
                'week_download_num': 12800,
                'like_num': 9800,
                'stars': 4.8,
                'remark_num': 420,
                'comment_count': 610,
                'diamond': 600,
                'points': 0,
                'title_image_url': 'https://img.test/pe-cover.png',
                'pic_url_list': [
                  'https://img.test/pe-cover.png',
                  'https://img.test/pe-shot-1.png',
                ],
                'create_time': 1711929600,
                'refresh_time': 1712102400,
                'tags': ['生存', '冒险'],
              },
            });
          }

          if (path == '/h5/pe-user-comment') {
            final itemId = '${body['item_id']}';
            return _jsonOk({
              'code': 0,
              'entity': {
                'entity_id': itemId,
                'master_comment_count': 50,
                'top_comment_list': [
                  {
                    'comment_id': '9001',
                    'nickname': '像素工坊',
                    'user_comment': '欢迎反馈问题',
                    'stars': 0,
                    'publish_time': 1712016000,
                    'good_num': 88,
                    'commented_num': 5,
                    'is_developer': 1,
                  },
                ],
                'hot_comment_list': [],
                'comment_list': [
                  {
                    'comment_id': '9002',
                    'nickname': '玩家甲',
                    'user_comment': '非常好玩',
                    'stars': 5,
                    'publish_time': 1712102400,
                    'good_num': 12,
                    'commented_num': 1,
                    'is_developer': 0,
                  },
                ],
              },
            });
          }

          if (path == '/h5/pe-developer-homepage/load_developer_homepage/get/') {
            final devId = '${body['id']}';
            return _jsonOk({
              'code': 0,
              'entity': {
                'developer_info_id': devId,
                'developer_name': '像素工坊',
                'short_intro': '<p>专注高质量生存模组</p>',
                'fellow_num': 15200,
                'headimg': 'https://img.test/dev-avatar.png',
                'grade': 5,
                'class_name': '明星开发者',
              },
            });
          }
        }

        throw StateError('Unexpected request: ${request.method} ${request.url}');
      }),
    );
  }
}

void main() {
  late Directory temp;
  late _StoreBackend backend;

  setUp(() async {
    resetTestDesktopSecretStores();
    temp = await Directory.systemTemp.createTemp('mcdev-cli-store-test-');
    backend = _StoreBackend();
  });

  tearDown(() async {
    resetTestDesktopSecretStores();
    await temp.delete(recursive: true);
  });

  Future<({int code, Map<String, dynamic> json})> run(
    List<String> args, {
    bool auth = true,
  }) async {
    final lines = <String>[];
    final code = await McdevCli(
      output: lines.add,
      diagnostic: (_) {},
      environment: {if (auth) 'MCDEV_COOKIE': 'test-cookie'},
      apiFactory: backend.api,
    ).run(['--home', temp.path, ...args]);
    expect(
      lines,
      hasLength(1),
      reason: 'stdout must contain exactly one JSON document',
    );
    return (code: code, json: jsonDecode(lines.single) as Map<String, dynamic>);
  }

  test('schema includes all 5 store commands with options', () async {
    final schema = await run(['schema'], auth: false);
    expect(schema.code, 0);
    final commands = (schema.json['data']['commands'] as List)
        .cast<Map<String, dynamic>>();
    final byPath = {
      for (final cmd in commands) cmd['command'] as String: cmd,
    };

    expect(
      byPath.keys,
      containsAll([
        'store new',
        'store list',
        'store search',
        'store detail',
        'store developer',
      ]),
    );

    expect(byPath['store new']!['options'].keys, containsAll(['date', 'limit']));
    expect(
      byPath['store list']!['options'].keys,
      containsAll([
        'platform',
        'channel',
        'kind',
        'item-type',
        'date',
        'page',
        'limit',
      ]),
    );
    expect(byPath['store list']!['options']['channel']['allowed'], [
      'pe_week_new',
      'pe_hot',
      'pe_download',
      'pe_sell',
      'pc_download',
      'pc_like',
    ]);
    expect(byPath['store search']!['arguments'], '<query>');
    expect(
      byPath['store detail']!['options'].keys,
      containsAll(['platform', 'comments', 'comments-limit', 'developer']),
    );
    expect(byPath['store developer']!['arguments'], '<developer_id>');
  });

  test('store new supports default latest week fallback and explicit --date', () async {
    final unauthed = await run(['store', 'new'], auth: false);
    expect(unauthed.code, 3);
    expect(unauthed.json['error']['code'], 'auth_required');

    backend.emptyLatestWeek = true;
    final latest = await run(['store', 'new']);
    expect(latest.code, 0, reason: latest.json.toString());
    final expectedFallback = WeeklyNewBatch.previousWeeklyNewDateId(
      backend.latestWeekDateId,
    );
    expect(latest.json['data']['date_id'], expectedFallback);
    expect(latest.json['data']['start_date'], '2026-03-27');
    expect(
      latest.json['data']['end_date'],
      WeeklyNewBatch.formatDateId(expectedFallback),
    );
    expect(latest.json['data']['week_of_year'], 14);
    expect(latest.json['data']['total'], 2);
    expect(latest.json['data']['has_more'], false);
    expect((latest.json['data']['items'] as List), hasLength(2));

    final specific = await run([
      'store',
      'new',
      '--date',
      '20260402',
      '--limit',
      '1',
    ]);
    expect(specific.code, 0, reason: specific.json.toString());
    expect(specific.json['data']['date_id'], '20260402');
    expect(specific.json['data']['end_date'], '2026-04-02');
    expect(specific.json['data']['total'], 2);
    expect(specific.json['data']['has_more'], true);
    expect((specific.json['data']['items'] as List), hasLength(1));
    expect(specific.json['data']['items'][0]['id'], '4660000000000000001');
  });

  test('store list covers PE channels and unauthenticated PC public catalog', () async {
    final peUnauthed = await run([
      'store',
      'list',
      '--platform',
      'pe',
      '--channel',
      'pe_sell',
    ], auth: false);
    expect(peUnauthed.code, 3);
    expect(peUnauthed.json['error']['code'], 'auth_required');

    final peHot = await run([
      'store',
      'list',
      '--platform',
      'pe',
      '--channel',
      'pe_hot',
      '--kind',
      'maps',
      '--page',
      '1',
      '--limit',
      '2',
    ]);
    expect(peHot.code, 0, reason: peHot.json.toString());
    expect(peHot.json['data']['platform'], 'pe');
    expect(peHot.json['data']['channel'], 'pe_hot');
    expect(peHot.json['data']['kind'], 'maps');
    expect(peHot.json['data']['total'], 3);
    expect(peHot.json['data']['has_more'], true);
    expect(peHot.json['data']['next_offset'], 2);
    expect((peHot.json['data']['items'] as List), hasLength(2));

    backend.cookiesSeen.clear();
    final pcPublic = await run([
      'store',
      'list',
      '--platform',
      'pc',
      '--item-type',
      'game',
    ], auth: false);
    expect(pcPublic.code, 0, reason: pcPublic.json.toString());
    expect(backend.cookiesSeen.single, isEmpty);
    expect(pcPublic.json['data']['platform'], 'pc');
    expect(pcPublic.json['data']['channel'], 'pc_download');
    expect(pcPublic.json['data']['item_type'], 'game');
    expect(pcPublic.json['data']['limit'], 16);
    expect(pcPublic.json['data']['total'], 2);
    final firstPc = pcPublic.json['data']['items'][0] as Map<String, dynamic>;
    expect(firstPc['id'], '5770000000000000001');
    expect(firstPc['icon_url'], 'https://img.test/pc-cover-1.png');
    expect(firstPc['diamonds'], 300);
    expect(firstPc['price_label'], '300 钻石');
    expect(firstPc['published_at'], '2024-04-01T00:00:00.000Z');

    final pcByChannelOnly = await run([
      'store',
      'list',
      '--channel',
      'pc_like',
    ], auth: false);
    expect(pcByChannelOnly.code, 0, reason: pcByChannelOnly.json.toString());
    expect(pcByChannelOnly.json['data']['platform'], 'pc');
    expect(pcByChannelOnly.json['data']['channel'], 'pc_like');
  });

  test('store search supports PE keyword, unauthenticated direct ID, and PC fallback', () async {
    final peKeywordUnauthed = await run([
      'store',
      'search',
      '惊变',
      '--platform',
      'pe',
    ], auth: false);
    expect(peKeywordUnauthed.code, 3);
    expect(peKeywordUnauthed.json['error']['code'], 'auth_required');

    final peKeyword = await run([
      'store',
      'search',
      '惊变',
      '--platform',
      'pe',
      '--limit',
      '2',
    ]);
    expect(peKeyword.code, 0, reason: peKeyword.json.toString());
    expect(peKeyword.json['data']['platform'], 'pe');
    expect(peKeyword.json['data']['total'], greaterThanOrEqualTo(2));
    expect((peKeyword.json['data']['items'] as List), hasLength(2));
    expect(peKeyword.json['data']['scope_note'], isNotEmpty);

    backend.cookiesSeen.clear();
    final directId = await run([
      'store',
      'search',
      'https://mc.163.com/share?item_id=4660000000000000001',
      '--platform',
      'pe',
    ], auth: false);
    expect(directId.code, 0, reason: directId.json.toString());
    expect(backend.cookiesSeen.single, isEmpty);
    expect(directId.json['data']['resolved_id'], '4660000000000000001');
    expect(directId.json['data']['total'], 1);
    expect(directId.json['data']['items'][0]['name'], '惊变生存扩展');

    backend.cookiesSeen.clear();
    final pcUnauthed = await run([
      'store',
      'search',
      '惊变',
      '--platform',
      'pc',
    ], auth: false);
    expect(pcUnauthed.code, 0, reason: pcUnauthed.json.toString());
    expect(backend.cookiesSeen.single, isEmpty);
    expect(pcUnauthed.json['data']['total'], 1);
    expect(pcUnauthed.json['data']['items'][0]['id'], '5770000000000000001');
    expect(pcUnauthed.json['data']['scope_note'], contains('未登录'));

    backend.cookiesSeen.clear();
    final pcAuthed = await run([
      'store',
      'search',
      '惊变',
      '--platform',
      'pc',
    ], auth: true);
    expect(pcAuthed.code, 0, reason: pcAuthed.json.toString());
    expect(backend.cookiesSeen.single, 'test-cookie');
    expect(pcAuthed.json['data']['total'], 1);
    expect(pcAuthed.json['data']['items'][0]['id'], '5770000000000000099');
  });

  test('store detail fetches PE with comments/developer and PC enriched metadata without auth', () async {
    backend.cookiesSeen.clear();
    final peDetail = await run([
      'store',
      'detail',
      'https://mc.163.com/share?iid=4660000000000000001',
      '--comments',
      '--comments-limit',
      '10',
      '--developer',
    ], auth: false);
    expect(peDetail.code, 0, reason: peDetail.json.toString());
    expect(backend.cookiesSeen.single, isEmpty);
    final data = peDetail.json['data'] as Map<String, dynamic>;
    expect(data['id'], '4660000000000000001');
    expect(data['platform'], 'pe');
    expect(data['detail']['name'], '惊变生存扩展');
    expect(data['detail']['developer_id'], '98765432');
    expect(data['detail']['price_label'], '600 钻石');
    expect(data['detail']['created_at'], '2024-04-01T00:00:00.000Z');
    expect(data['detail']['updated_at'], '2024-04-03T00:00:00.000Z');
    expect(data['detail']['images'], ['https://img.test/pe-shot-1.png']);
    expect(data['comments']['total'], 50);
    expect((data['comments']['items'] as List), hasLength(2));
    expect(data['comments']['items'][0]['is_pinned'], true);
    expect(
      data['comments']['items'][0]['published_at'],
      '2024-04-02T00:00:00.000Z',
    );
    expect(data['developer']['id'], '98765432');
    expect(data['developer']['name'], '像素工坊');
    expect(data['developer']['followers'], 15200);

    backend.cookiesSeen.clear();
    final pcDetail = await run([
      'store',
      'detail',
      '5770000000000000001',
      '--platform',
      'pc',
    ], auth: false);
    expect(pcDetail.code, 0, reason: pcDetail.json.toString());
    expect(backend.cookiesSeen.single, isEmpty);
    final pcData = pcDetail.json['data']['detail'] as Map<String, dynamic>;
    expect(pcData['platform'], 'pc');
    expect(pcData['icon_url'], 'https://img.test/pc-cover-5770000000000000001.png');
    expect(pcData['diamonds'], 300);
    expect(pcData['price_label'], '300 钻石');
    expect(pcData['mc_versions'], ['1.20.1', '1.19.2']);
    expect(pcData['tags'], ['科技', '冒险']);
    expect(pcData['created_at'], '2024-04-01T00:00:00.000Z');
    expect((pcData['related_items'] as List), hasLength(1));
    expect(pcData['related_items'][0]['id'], '5770000000000000009');
  });

  test('store developer queries PE developer profile without auth', () async {
    backend.cookiesSeen.clear();
    final dev = await run(['store', 'developer', '98765432'], auth: false);
    expect(dev.code, 0, reason: dev.json.toString());
    expect(backend.cookiesSeen.single, isEmpty);
    expect(dev.json['data']['platform'], 'pe');
    expect(dev.json['data']['developer_id'], '98765432');
    expect(dev.json['data']['developer']['name'], '像素工坊');
    expect(dev.json['data']['developer']['class_name'], '明星开发者');
    expect(dev.json['data']['developer']['grade'], 5);
  });

  test('validates missing positional args and invalid inputs with expected error codes', () async {
    final missingSearch = await run(['store', 'search'], auth: false);
    expect(missingSearch.code, 2);
    expect(missingSearch.json['error']['code'], 'usage');

    final missingDetail = await run(['store', 'detail'], auth: false);
    expect(missingDetail.code, 2);
    expect(missingDetail.json['error']['code'], 'usage');

    final missingDev = await run(['store', 'developer'], auth: false);
    expect(missingDev.code, 2);
    expect(missingDev.json['error']['code'], 'usage');

    final badPlatform = await run([
      'store',
      'list',
      '--platform',
      'xbox',
    ], auth: false);
    expect(badPlatform.code, 2);
    expect(badPlatform.json['error']['code'], 'usage');

    final badDateFormat = await run([
      'store',
      'new',
      '--date',
      '2026-04-02',
    ]);
    expect(badDateFormat.code, 2);
    expect(badDateFormat.json['error']['code'], 'invalid_input');

    final badCalendarDate = await run([
      'store',
      'new',
      '--date',
      '20260230',
    ]);
    expect(badCalendarDate.code, 2);
    expect(badCalendarDate.json['error']['code'], 'invalid_input');

    final channelMismatch = await run([
      'store',
      'list',
      '--platform',
      'pe',
      '--channel',
      'pc_download',
    ]);
    expect(channelMismatch.code, 2);
    expect(channelMismatch.json['error']['code'], 'invalid_input');

    final dateOnWrongChannel = await run([
      'store',
      'list',
      '--platform',
      'pe',
      '--channel',
      'pe_hot',
      '--date',
      '20260402',
    ]);
    expect(dateOnWrongChannel.code, 2);
    expect(dateOnWrongChannel.json['error']['code'], 'invalid_input');

    final blankQuery = await run(['store', 'search', '   '], auth: false);
    expect(blankQuery.code, 2);
    expect(blankQuery.json['error']['code'], 'invalid_input');

    final badDetailId = await run([
      'store',
      'detail',
      'not-a-valid-id',
    ], auth: false);
    expect(badDetailId.code, 2);
    expect(badDetailId.json['error']['code'], 'invalid_input');

    final pcComments = await run([
      'store',
      'detail',
      '5770000000000000001',
      '--platform',
      'pc',
      '--comments',
    ], auth: false);
    expect(pcComments.code, 2);
    expect(pcComments.json['error']['code'], 'invalid_input');

    final pcDeveloper = await run([
      'store',
      'detail',
      '5770000000000000001',
      '--platform',
      'pc',
      '--developer',
    ], auth: false);
    expect(pcDeveloper.code, 2);
    expect(pcDeveloper.json['error']['code'], 'invalid_input');

    final badDevId = await run(['store', 'developer', 'abc'], auth: false);
    expect(badDevId.code, 2);
    expect(badDevId.json['error']['code'], 'invalid_input');

    final badLimit = await run([
      'store',
      'list',
      '--platform',
      'pc',
      '--limit',
      '0',
    ], auth: false);
    expect(badLimit.code, 2);
    expect(badLimit.json['error']['code'], 'invalid_argument');
  });
}
