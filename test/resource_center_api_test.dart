import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcdev_income/core.dart';

http.Response _jsonResponse(Object payload, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(payload),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void _expectPublicHeadersOnly(http.Request request) {
  final lowerKeys = request.headers.keys.map((k) => k.toLowerCase()).toList();
  expect(lowerKeys, ['content-type']);
  expect(request.headers['Cookie'], isNull);
  expect(request.headers['cookie'], isNull);
  expect(request.headers['Authorization'], isNull);
  expect(request.headers['ACCOUNT-TOKEN'], isNull);
}

void main() {
  group('WeeklyNewBatch date helpers', () {
    test('computes latest Thursday in Beijing time around Thu 18:00 CST', () {
      // 2026-11-26 is a Thursday.
      // Thu 17:59:59 CST == 09:59:59 UTC -> previous Thursday 20261119
      expect(
        WeeklyNewBatch.latestWeeklyNewDateId(
          DateTime.utc(2026, 11, 26, 9, 59, 59),
        ),
        '20261119',
      );
      // Thu 18:00:00 CST == 10:00:00 UTC -> this Thursday 20261126
      expect(
        WeeklyNewBatch.latestWeeklyNewDateId(
          DateTime.utc(2026, 11, 26, 10, 0, 0),
        ),
        '20261126',
      );
      // Fri 00:30:00 CST == Thu 16:30:00 UTC -> 20261126
      expect(
        WeeklyNewBatch.latestWeeklyNewDateId(
          DateTime.utc(2026, 11, 26, 16, 30, 0),
        ),
        '20261126',
      );
      // Wed 23:59:59 CST == Wed 15:59:59 UTC -> previous Thursday 20261119
      expect(
        WeeklyNewBatch.latestWeeklyNewDateId(
          DateTime.utc(2026, 11, 25, 15, 59, 59),
        ),
        '20261119',
      );
    });

    test('recentWeeklyNewDateIds, previous/next and formatDateId work', () {
      final ids = WeeklyNewBatch.recentWeeklyNewDateIds(
        count: 4,
        now: DateTime.utc(2026, 11, 26, 10, 0, 0),
      );
      expect(ids, ['20261126', '20261119', '20261112', '20261105']);
      expect(WeeklyNewBatch.previousWeeklyNewDateId('20261126'), '20261119');
      expect(WeeklyNewBatch.nextWeeklyNewDateId('20261119'), '20261126');
      expect(WeeklyNewBatch.formatDateId('20261126'), '2026-11-26');
      expect(
        () => WeeklyNewBatch.recentWeeklyNewDateIds(count: 0),
        throwsArgumentError,
      );
      expect(
        () => WeeklyNewBatch.previousWeeklyNewDateId('20260230'),
        throwsArgumentError,
      );
    });
  });

  group('extractResourceId', () {
    test('extracts pure IDs, URL params, and long IDs; rejects keywords', () {
      expect(
        extractResourceId('4691475574483455010'),
        '4691475574483455010',
      );
      expect(extractResourceId('  12345  '), '12345');
      expect(
        extractResourceId(
          'https://mc.163.com/share?channel_id=5&item_id=4685624094850259947&from=h5',
        ),
        '4685624094850259947',
      );
      expect(
        extractResourceId('https://mcdev.webapp.163.com/#/item?iid=4635523327531425944'),
        '4635523327531425944',
      );
      expect(
        extractResourceId('快来试试这个模组 https://share.163.com/res/4691475574483455010'),
        '4691475574483455010',
      );

      for (final keyword in [
        '',
        '   ',
        '惊变100天',
        '枪械模组 2026',
        'Minecraft 1.20.1',
        '2026',
        '01234567890',
        'awesome_mod',
      ]) {
        expect(extractResourceId(keyword), isNull, reason: 'input="$keyword"');
      }
    });
  });

  group('fetchPeWeeklyNew', () {
    test('parses weekly new batch fields cleanly', () async {
      late http.Request captured;
      final api = McDevApi(
        cookie: 'dev-cookie=abc',
        category: 'pe',
        client: MockClient((request) async {
          captured = request;
          return _jsonResponse({
            'status': 'ok',
            'data': {
              'data': [
                {
                  'rn_all': 1,
                  'iid': '4691475574483455010',
                  'res_name': '深海遗迹',
                  'developer_name': '方块工坊',
                  'icon_url': 'https://example.test/icon.png',
                  'cnt_buy_this': 8540,
                  'avg_role_time': 42.5,
                  'star_adjusted': 4.8,
                  'start_date': '20261120',
                  'end_date': '20261126',
                  'week_of_year': 48,
                },
              ],
            },
          });
        }),
      );
      addTearDown(api.close);

      final batch = await api.fetchPeWeeklyNew(dateId: '20261126');
      expect(captured.url.path, '/square/us_hot_item_week_rank/');
      expect(captured.url.queryParameters, {'dateid': '20261126'});
      expect(captured.headers['Cookie'], 'dev-cookie=abc');
      expect(batch.dateId, '20261126');
      expect(batch.startDate, '20261120');
      expect(batch.endDate, '20261126');
      expect(batch.weekOfYear, 48);
      expect(batch.items, hasLength(1));

      final item = batch.items.single;
      expect(item.id, '4691475574483455010');
      expect(item.name, '深海遗迹');
      expect(item.author, '方块工坊');
      expect(item.rank, 1);
      expect(item.iconUrl, 'https://example.test/icon.png');
      expect(item.periodDownloads, 8540);
      expect(item.avgPlayMinutes, 42.5);
      expect(item.rating, 4.8);
      expect(item.sourceLabel, '本周上新');
      expect(item.isDesktop, isFalse);
      expect(item.isNew, isTrue);

      final entry = item.toLeaderboardEntry();
      expect(entry.hasResourceDetails, isTrue);
      expect(entry.isDesktop, isFalse);
      expect(entry.id, item.id);
      expect(item.toJson()['period_downloads'], 8540);
    });

    test('automatically falls back once to previous Thursday when empty', () async {
      final requestedDates = <String>[];
      final api = McDevApi(
        cookie: 'dev-cookie=abc',
        category: 'pe',
        client: MockClient((request) async {
          final dateId = request.url.queryParameters['dateid']!;
          requestedDates.add(dateId);
          if (dateId == '20261126') {
            return _jsonResponse({'status': 'ok', 'data': {'data': []}});
          }
          return _jsonResponse({
            'status': 'ok',
            'data': {
              'data': [
                {
                  'rn_all': 1,
                  'iid': '4691000000000000001',
                  'res_name': '上周热门',
                  'developer_name': '作者A',
                  'start_date': '20261113',
                  'end_date': '20261119',
                  'week_of_year': 47,
                },
              ],
            },
          });
        }),
      );
      addTearDown(api.close);

      final batch = await api.fetchPeWeeklyNew(
        now: DateTime.utc(2026, 11, 26, 10, 0, 0),
      );
      expect(requestedDates, ['20261126', '20261119']);
      expect(batch.dateId, '20261119');
      expect(batch.items.single.name, '上周热门');
    });

    test('throws McDevException on malformed weekly new response', () async {
      final api = McDevApi(
        cookie: 'dev-cookie=abc',
        category: 'pe',
        client: MockClient(
          (_) async => _jsonResponse({'status': 'ok', 'data': {'unexpected': 1}}),
        ),
      );
      addTearDown(api.close);

      await expectLater(
        api.fetchPeWeeklyNew(dateId: '20261126'),
        throwsA(isA<McDevException>()),
      );
    });
  });

  group('fetchPcPublicCatalog', () {
    test(
      'merges batch covers, prices and details; isolates cookies; tolerates single item failure',
      () async {
        final requests = <http.Request>[];
        var inFlightDetails = 0;
        var maxInFlightDetails = 0;

        final ids = List.generate(8, (i) => '463552332753142590$i');
        final api = McDevApi(
          cookie: 'secret-developer-cookie=private',
          category: 'java',
          client: MockClient((request) async {
            requests.add(request);
            _expectPublicHeadersOnly(request);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            switch (request.url.path) {
              case '/item-download-info/query/ranking-list':
                expect(body, {
                  'ranking_type': 1,
                  'item_type': 2,
                  'offset': 16,
                  'length': 8,
                });
                return _jsonResponse({
                  'code': 0,
                  'total': 49765,
                  'entities': [
                    for (var i = 0; i < ids.length; i++)
                      {'entity_id': ids[i], 'count': 1000 - i * 10},
                  ],
                });
              case '/item-channel/query/search-item-channel-list-by-id':
                expect(body['channel_id'], 11);
                return _jsonResponse({
                  'code': 0,
                  'entities': [
                    for (final id in ids)
                      {
                        'item_id': id,
                        'title_image_url': 'https://example.test/$id.png',
                      },
                  ],
                });
              case '/item-price/query/search-by-items':
                return _jsonResponse({
                  'code': 0,
                  'entities': [
                    {'item_id': ids[0], 'diamonds': 200, 'points': 0},
                    {'item_id': ids[1], 'diamonds': 0, 'points': 0},
                  ],
                });
              case '/item/query/search-by-iid':
                inFlightDetails++;
                maxInFlightDetails = max(maxInFlightDetails, inFlightDetails);
                await Future<void>.delayed(const Duration(milliseconds: 5));
                inFlightDetails--;
                final id = body['item_id'] as String;
                if (id == ids[2]) {
                  return http.Response('boom', 500);
                }
                return _jsonResponse({
                  'code': 0,
                  'entity': {
                    'entity_id': id,
                    'name': '端游组件-$id',
                    'developer_name': '作者-$id',
                    'brief_summary': '简介-$id',
                    'item_version': '1.0.$id',
                    'publish_time': 1772340871,
                    'download_num': 50000,
                    'like_num': 1200,
                  },
                });
              default:
                throw StateError('Unexpected path: ${request.url.path}');
            }
          }),
        );
        addTearDown(api.close);

        final page = await api.fetchPcPublicCatalog(
          metric: 'download',
          itemType: pcPublicItemTypeComponent,
          offset: 16,
          length: 8,
        );
        expect(maxInFlightDetails, lessThanOrEqualTo(6));
        expect(page.total, 49765);
        expect(page.hasMore, isTrue);
        expect(page.items, hasLength(8));

        final first = page.items[0];
        expect(first.rank, 17);
        expect(first.name, '端游组件-${ids[0]}');
        expect(first.iconUrl, 'https://example.test/${ids[0]}.png');
        expect(first.priceLabel, '200 钻石');
        expect(first.periodDownloads, 1000);
        expect(first.downloads, 50000);
        expect(first.likes, 1200);
        expect(first.publishedAt, isNotNull);
        expect(first.sourceLabel, '端游下载');

        expect(page.items[1].priceLabel, '免费');
        expect(page.items[3].priceLabel, isNull);

        // Failed search-by-iid keeps fallback name, rank, cover and ranking stats.
        final degraded = page.items[2];
        expect(degraded.id, ids[2]);
        expect(degraded.name, '组件 #${ids[2]}');
        expect(degraded.rank, 19);
        expect(degraded.iconUrl, 'https://example.test/${ids[2]}.png');
        expect(degraded.periodDownloads, 980);
      },
    );

    test('supports like ranking endpoint', () async {
      final api = McDevApi(
        cookie: 'secret',
        category: 'java',
        client: MockClient((request) async {
          _expectPublicHeadersOnly(request);
          if (request.url.path == '/item-like-info/query/ranking-list') {
            return _jsonResponse({
              'code': 0,
              'total': 1,
              'entities': [
                {'entity_id': '4623799230384822949', 'count': 42, 'like_count': 414704},
              ],
            });
          }
          if (request.url.path == '/item/query/search-by-iid') {
            return _jsonResponse({
              'code': 0,
              'entity': {
                'entity_id': '4623799230384822949',
                'name': '高赞光影',
                'developer_name': '光影作者',
                'like_num': 414704,
              },
            });
          }
          return _jsonResponse({'code': 0, 'entities': []});
        }),
      );
      addTearDown(api.close);

      final page = await api.browseResourceCenter(
        channel: 'pc_like',
        start: 0,
        span: 10,
      );
      expect(page.hasMore, isFalse);
      expect(page.items.single.name, '高赞光影');
      expect(page.items.single.sourceLabel, '端游点赞');
      expect(page.items.single.likes, 414704);
      expect(page.items.single.metricText, '累计点赞 414704');
    });
  });

  group('fetchLeaderboardResource PC enrichment & PE extra fields', () {
    test('PE detail parses developerId, timestamps, weekDownloads and tags', () async {
      final api = McDevApi(
        cookie: 'dev-cookie',
        category: 'pe',
        client: MockClient((request) async {
          _expectPublicHeadersOnly(request);
          return _jsonResponse({
            'code': 0,
            'entity': {
              'item_id': '4685624094850259947',
              'res_name': '森林探险',
              'developer_id': 66320322,
              'developer_name': '戴夫邻居史蒂夫',
              'create_time': 1772340871,
              'refresh_time': 1775813123,
              'week_download_num': 3210,
              'tags': ['生存', '冒险', '生存'],
            },
          });
        }),
      );
      addTearDown(api.close);

      final detail = await api.fetchResourceDetailById(
        '4685624094850259947',
        isDesktop: false,
      );
      expect(detail.developerId, '66320322');
      expect(
        detail.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1772340871000, isUtc: true),
      );
      expect(
        detail.updatedAt,
        DateTime.fromMillisecondsSinceEpoch(1775813123000, isUtc: true),
      );
      expect(detail.weekDownloads, 3210);
      expect(detail.tags, ['生存', '冒险']);
    });

    test('PC detail enriches cover, price, cached MC versions and related items', () async {
      const pcId = '4635523327531425944';
      var versionDictCalls = 0;
      final api = McDevApi(
        cookie: 'dev-cookie',
        category: 'java',
        client: MockClient((request) async {
          _expectPublicHeadersOnly(request);
          switch (request.url.path) {
            case '/item/query/search-by-iid':
              return _jsonResponse({
                'code': 0,
                'entity': {
                  'entity_id': pcId,
                  'name': '连锁采集',
                  'developer_name': '方块工作室',
                  'item_version': '8.4',
                  'publish_time': 1772340871,
                  'download_num': 9794198,
                  'like_num': 182677,
                },
              });
            case '/item-channel/query/search-by-item-channel':
              return _jsonResponse({
                'code': 0,
                'entity': {
                  'item_id': pcId,
                  'title_image_url': 'https://example.test/cover.png',
                },
              });
            case '/item-price/query/search-by-items':
              return _jsonResponse({
                'code': 0,
                'entities': [
                  {'item_id': pcId, 'diamonds': 0, 'points': 100},
                ],
              });
            case '/item-mc-version/query/search-by-items':
              return _jsonResponse({
                'code': 0,
                'entities': [
                  {'item_id': pcId, 'mc_version_id': '10'},
                  {'item_id': pcId, 'mc_version_id': 13},
                ],
              });
            case '/mc-version/query/search-by-ids':
              versionDictCalls++;
              return _jsonResponse({
                'code': 0,
                'entities': [
                  {'entity_id': '10', 'name': '1.12.2'},
                  {'entity_id': '13', 'name': '1.18.2'},
                ],
              });
            case '/item/query/related':
              return _jsonResponse({
                'code': 0,
                'entities': [
                  {'entity_id': pcId, 'name': '自身应被排除'},
                  {
                    'entity_id': '4635523327531425999',
                    'name': '一键砍树',
                    'developer_name': '作者B',
                    'download_num': 12345,
                  },
                ],
              });
            default:
              throw StateError('Unexpected path: ${request.url.path}');
          }
        }),
      );
      addTearDown(api.close);

      final first = await api.fetchResourceDetailById(pcId, isDesktop: true);
      expect(first.iconUrl, 'https://example.test/cover.png');
      expect(first.diamonds, 0);
      expect(first.points, 100);
      expect(first.priceLabel, '100 绿宝石');
      expect(first.mcVersions, ['1.12.2', '1.18.2']);
      expect(first.relatedItems, hasLength(1));
      expect(first.relatedItems.single.id, '4635523327531425999');
      expect(first.relatedItems.single.sourceLabel, '相关推荐');
      expect(
        first.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1772340871000, isUtc: true),
      );
      expect(versionDictCalls, 1);

      // Second call reuses the in-memory MC version dictionary cache.
      final second = await api.fetchResourceDetailById(pcId, isDesktop: true);
      expect(second.mcVersions, ['1.12.2', '1.18.2']);
      expect(versionDictCalls, 1);
    });

    test('PC detail degrades gracefully when enrichment endpoints fail', () async {
      const pcId = '4635523327531425944';
      final api = McDevApi(
        cookie: 'dev-cookie',
        category: 'java',
        client: MockClient((request) async {
          if (request.url.path == '/item/query/search-by-iid') {
            return _jsonResponse({
              'code': 0,
              'entity': {
                'entity_id': pcId,
                'name': '连锁采集',
                'developer_name': '方块工作室',
              },
            });
          }
          throw http.ClientException('enrichment offline');
        }),
      );
      addTearDown(api.close);

      final detail = await api.fetchResourceDetailById(pcId, isDesktop: true);
      expect(detail.name, '连锁采集');
      expect(detail.iconUrl, isNull);
      expect(detail.priceLabel, isNull);
      expect(detail.mcVersions, isEmpty);
      expect(detail.relatedItems, isEmpty);
    });
  });

  group('fetchPeDeveloperProfile', () {
    test('signs id, isolates cookies, and parses developer profile fields', () async {
      late http.Request captured;
      final api = McDevApi(
        cookie: 'private-cookie=123',
        category: 'pe',
        client: MockClient((request) async {
          captured = request;
          return _jsonResponse({
            'code': 0,
            'entity': {
              'developer_info_id': 66320322,
              'developer_name': '戴夫邻居史蒂夫',
              'nickname': '备用昵称',
              'short_intro': '<p>官方开发者账号</p>',
              'fellow_num': 139730,
              'headimg': 'https://example.test/dev.png',
              'grade': 17,
              'class_name': '创造大师',
            },
          });
        }),
      );
      addTearDown(api.close);

      final profile = await api.fetchPeDeveloperProfile('66320322');
      expect(
        captured.url.toString(),
        'https://g79apigatewayobt.nie.netease.com/h5/pe-developer-homepage/load_developer_homepage/get/',
      );
      _expectPublicHeadersOnly(captured);
      final expectedSign = md5
          .convert(utf8.encode('id=66320322&mc#h5page#web'))
          .toString();
      expect(jsonDecode(captured.body), {
        'id': '66320322',
        'sign': expectedSign,
      });

      expect(profile.id, '66320322');
      expect(profile.name, '戴夫邻居史蒂夫');
      expect(profile.introHtml, '<p>官方开发者账号</p>');
      expect(profile.followers, 139730);
      expect(profile.avatarUrl, 'https://example.test/dev.png');
      expect(profile.grade, 17);
      expect(profile.className, '创造大师');
    });

    test('validates developerId and handles missing/error responses', () async {
      final api = McDevApi(
        cookie: '',
        category: 'pe',
        client: MockClient((_) async => _jsonResponse({'code': 16, 'entity': null})),
      );
      addTearDown(api.close);

      await expectLater(
        api.fetchPeDeveloperProfile('../bad'),
        throwsArgumentError,
      );
      await expectLater(
        api.fetchPeDeveloperProfile('66320322'),
        throwsA(isA<McDevException>()),
      );
    });
  });

  group('searchResourceCenter', () {
    test('direct ID lookup works without cookie and returns empty on not found', () async {
      final api = McDevApi(
        cookie: '',
        category: 'pe',
        client: MockClient((request) async {
          _expectPublicHeadersOnly(request);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['item_id'] == '4685624094850259947') {
            return _jsonResponse({
              'code': 0,
              'entity': {
                'item_id': '4685624094850259947',
                'res_name': '森林探险',
                'developer_name': '方块工作室',
                'download_num': 21322,
              },
            });
          }
          return _jsonResponse({'code': 16, 'entity': null});
        }),
      );
      addTearDown(api.close);

      final found = await api.searchResourceCenter(
        'https://mc.163.com/share?item_id=4685624094850259947',
        platform: ResourceCenterPlatform.pe,
      );
      expect(found.total, 1);
      expect(found.items.single.name, '森林探险');
      expect(found.items.single.sourceLabel, 'ID 直查');

      final missing = await api.searchResourceCenter(
        '4685624094850259999',
        platform: ResourceCenterPlatform.pe,
      );
      expect(missing.items, isEmpty);
      expect(missing.total, 0);
      expect(missing.scopeNote, contains('4685624094850259999'));
    });

    test('PE keyword search aggregates sources, deduplicates and ranks by relevance', () async {
      final api = McDevApi(
        cookie: 'dev-cookie=ok',
        category: 'pe',
        client: MockClient((request) async {
          final path = request.url.path;
          final q = request.url.queryParameters;
          if (path == '/square/us_hot_item_week_rank/') {
            return _jsonResponse({
              'status': 'ok',
              'data': {
                'data': [
                  {
                    'rn_all': 1,
                    'iid': '100001',
                    'res_name': '惊变',
                    'developer_name': '团队A',
                  },
                  {
                    'rn_all': 2,
                    'iid': '100002',
                    'res_name': '惊变生存100天',
                    'developer_name': '团队B',
                  },
                ],
              },
            });
          }
          if (path == '/square/rank_list/' && q['type'] == 'pe_download' && q['first_type'] == '2') {
            return _jsonResponse({
              'status': 'ok',
              'data': {
                'count': 2,
                'data': [
                  {
                    'rank': 1,
                    'item_id': '100001',
                    'item_name': '惊变',
                    'developer_name': '团队A',
                  },
                  {
                    'rank': 3,
                    'item_id': '100003',
                    'item_name': '终极惊变世界',
                    'developer_name': '团队C',
                  },
                ],
              },
            });
          }
          if (path == '/square/rank_list/' && q['type'] == 'pe_sell' && q['first_type'] == '2') {
            return http.Response('upstream error', 503);
          }
          if (path == '/square/rank_list_item_info/' && q['type'] == 'pe_sell') {
            return _jsonResponse({
              'status': 'ok',
              'data': [
                {
                  'goods_id': '100004',
                  'goods_name': '末日挑战',
                  'developer_name': '惊变工作室',
                },
              ],
            });
          }
          return _jsonResponse({'status': 'ok', 'data': {'count': 0, 'data': []}});
        }),
      );
      addTearDown(api.close);

      final result = await api.searchResourceCenter(
        '惊变',
        platform: ResourceCenterPlatform.pe,
      );
      expect(result.items.map((e) => e.id).toList(), [
        '100001', // exact name match
        '100002', // name prefix match
        '100003', // name contains match
        '100004', // author match
      ]);
      expect(result.items.first.sourceLabel, '本周上新 · 免费榜');
    });

    test('PC keyword search uses authenticated boards when cookie is set', () async {
      final visitedHosts = <String>{};
      final api = McDevApi(
        cookie: 'dev-cookie=ok',
        category: 'java',
        client: MockClient((request) async {
          visitedHosts.add(request.url.host);
          final q = request.url.queryParameters;
          if (request.url.path == '/square/rank_list/' &&
              q['type'] == 'pc_download' &&
              q['first_type'] == '3') {
            expect(q['span'], '100');
            return _jsonResponse({
              'status': 'ok',
              'data': {
                'count': 2,
                'data': [
                  {
                    'rank': 1,
                    'item_id': '4635523327531425944',
                    'item_name': '连锁采集',
                    'developer_name': '方块工作室',
                  },
                  {
                    'rank': 2,
                    'item_id': '4635523327531425945',
                    'item_name': '家具大全',
                    'developer_name': '装饰大师',
                  },
                ],
              },
            });
          }
          return _jsonResponse({'status': 'ok', 'data': {'count': 0, 'data': []}});
        }),
      );
      addTearDown(api.close);

      final result = await api.searchResourceCenter(
        '连锁',
        platform: ResourceCenterPlatform.pc,
      );
      expect(visitedHosts, {'mc-launcher.webapp.163.com'});
      expect(result.items.single.name, '连锁采集');
      expect(result.items.single.sourceLabel, '端游下载');
    });

    test('PC keyword search falls back to public catalog when cookie is empty', () async {
      final scannedOffsets = <int>[];
      final api = McDevApi(
        cookie: '',
        category: 'java',
        client: MockClient((request) async {
          _expectPublicHeadersOnly(request);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.url.path == '/item-download-info/query/ranking-list') {
            final offset = body['offset'] as int;
            scannedOffsets.add(offset);
            if (offset == 16) {
              return _jsonResponse({
                'code': 0,
                'total': 40,
                'entities': [
                  {'entity_id': '4635523327531425944', 'count': 500},
                ],
              });
            }
            return _jsonResponse({'code': 0, 'total': 40, 'entities': []});
          }
          if (request.url.path == '/item/query/search-by-iid') {
            return _jsonResponse({
              'code': 0,
              'entity': {
                'entity_id': '4635523327531425944',
                'name': '连锁采集',
                'developer_name': '方块工作室',
              },
            });
          }
          return _jsonResponse({'code': 0, 'entities': []});
        }),
      );
      addTearDown(api.close);

      final result = await api.searchResourceCenter(
        '连锁',
        platform: ResourceCenterPlatform.pc,
        pcScanPages: 2,
      );
      scannedOffsets.sort();
      expect(scannedOffsets, [0, 16]);
      expect(result.items.single.name, '连锁采集');
      expect(result.scopeNote, contains('未登录'));
    });
  });
}
