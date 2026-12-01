part of '../core.dart';

extension ResourceCenterApi on McDevApi {
  /// Fetches the PE weekly new hot ranking batch from the developer platform.
  /// When [dateId] is omitted and [fallbackPreviousWeek] is true, an empty
  /// latest Thursday batch automatically falls back once to the previous week.
  Future<WeeklyNewBatch> fetchPeWeeklyNew({
    String? dateId,
    String? kind,
    bool fallbackPreviousWeek = true,
    DateTime? now,
  }) async {
    if (kind != null &&
        kind.isNotEmpty &&
        !leaderboardKinds.containsKey(kind)) {
      throw ArgumentError.value(kind, 'kind', '无效的资源分类');
    }
    final targetDateId = dateId != null
        ? _validateDateId(dateId)
        : WeeklyNewBatch.latestWeeklyNewDateId(now);
    final batch = await _fetchPeWeeklyNewForDate(targetDateId, kind: kind);
    if (dateId == null && fallbackPreviousWeek && batch.items.isEmpty) {
      final previousDateId = WeeklyNewBatch.previousWeeklyNewDateId(
        targetDateId,
      );
      return _fetchPeWeeklyNewForDate(previousDateId, kind: kind);
    }
    return batch;
  }

  /// Public, unauthenticated PC ranking catalog with concurrent batch cover,
  /// batch price, and concurrency-limited detail enrichment.
  Future<ResourceCenterPageResult> fetchPcPublicCatalog({
    String metric = 'download',
    int itemType = pcPublicItemTypeComponent,
    int offset = 0,
    int length = 16,
  }) async {
    if (metric != 'download' && metric != 'like') {
      throw ArgumentError.value(metric, 'metric', '仅支持 download 或 like');
    }
    if (!pcPublicItemTypes.containsKey(itemType)) {
      throw ArgumentError.value(itemType, 'itemType', '无效的端游资源类型');
    }
    if (offset < 0 || length < 1 || length > 100) {
      throw ArgumentError('无效的分页参数');
    }

    final uri = Uri.https(
      'x19mclobt.nie.netease.com',
      metric == 'like'
          ? '/item-like-info/query/ranking-list'
          : '/item-download-info/query/ranking-list',
    );
    final body = {
      'ranking_type': 1,
      'item_type': itemType,
      'offset': offset,
      'length': length,
    };

    late final Map<String, dynamic> result;
    try {
      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw McDevException('端游公开榜单暂时无法获取，请稍后重试', uri);
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw McDevException('端游公开榜单响应格式异常', uri);
      }
      if (decoded['code'] != 0) {
        throw McDevException('端游公开榜单暂时无法获取，请稍后重试', uri);
      }
      if (decoded['entities'] is! List) {
        throw McDevException('端游公开榜单响应格式异常', uri);
      }
      result = decoded;
    } on TimeoutException {
      throw McDevException('端游公开榜单请求超时，请重试', uri);
    } on FormatException {
      throw McDevException('端游公开榜单响应格式异常', uri);
    } on http.ClientException {
      throw McDevException('无法连接端游资源服务，请检查网络后重试', uri);
    }

    final rawRows = ResourceOptions.maps(result['entities']);
    final rows = <Map<String, dynamic>>[];
    final ids = <String>[];
    for (final row in rawRows) {
      final id = LeaderboardResourceDetail._text(
        row['entity_id'] ?? row['item_id'],
      );
      if (id.isEmpty) continue;
      rows.add(row);
      ids.add(id);
    }
    final total =
        LeaderboardResourceDetail._count(result['total']) ??
        (offset + rows.length);
    if (rows.isEmpty) {
      return ResourceCenterPageResult(
        items: const [],
        total: total,
        hasMore: false,
      );
    }

    final coversFuture = _tryFetchPcBatchCovers(ids);
    final pricesFuture = _tryFetchPcBatchPrices(ids);
    final detailsFuture = _mapWithConcurrency<String, Map<String, dynamic>?>(
      ids,
      6,
      _tryFetchPcItemEntity,
    );

    final covers = await coversFuture;
    final prices = await pricesFuture;
    final details = await detailsFuture;

    final sourceLabel = metric == 'like' ? '端游点赞' : '端游下载';
    final items = <ResourceCenterItem>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final id = ids[i];
      final detail = details[i];
      final price = prices[id];
      final rank = offset + i + 1;
      final rowCount = LeaderboardResourceDetail._count(row['count']);
      final rowLikeCount = LeaderboardResourceDetail._count(row['like_count']);

      final downloads = detail == null
          ? null
          : LeaderboardResourceDetail._count(detail['download_num']);
      final likes =
          (detail == null
              ? null
              : LeaderboardResourceDetail._count(detail['like_num'])) ??
          rowLikeCount;
      final periodDownloads = metric == 'download' ? rowCount : null;
      final metricText = metric == 'like'
          ? (likes != null
                ? '累计点赞 $likes'
                : rowCount != null
                ? '近期点赞 $rowCount'
                : '')
          : (periodDownloads != null
                ? '近期下载 $periodDownloads'
                : downloads != null
                ? '总下载 $downloads'
                : '');

      if (detail != null) {
        items.add(
          ResourceCenterItem.fromPcEntityJson(
            detail,
            rank: rank,
            sourceLabel: sourceLabel,
            iconUrl: covers[id],
            diamonds: price?.diamonds,
            points: price?.points,
            periodDownloads: periodDownloads,
            fallbackLikes: rowLikeCount,
            metricText: metricText,
          ),
        );
      } else {
        items.add(
          ResourceCenterItem(
            id: id,
            name: '组件 #$id',
            author: '',
            isDesktop: true,
            iconUrl: covers[id],
            rank: rank,
            sourceLabel: sourceLabel,
            likes: likes,
            periodDownloads: periodDownloads,
            diamonds: price?.diamonds,
            points: price?.points,
            metricText: metricText,
          ),
        );
      }
    }

    return ResourceCenterPageResult(
      items: items,
      total: total,
      hasMore: rows.isNotEmpty && offset + rows.length < total,
    );
  }

  /// Unified browsing entry across all zero-extra-login channels.
  Future<ResourceCenterPageResult> browseResourceCenter({
    required String channel,
    String kind = 'mods',
    int start = 0,
    int span = 20,
    String? weekDateId,
    int pcItemType = pcPublicItemTypeComponent,
    bool fallbackPreviousWeek = true,
  }) async {
    switch (channel) {
      case 'pe_week_new':
        final batch = await fetchPeWeeklyNew(
          dateId: weekDateId,
          fallbackPreviousWeek: fallbackPreviousWeek,
        );
        return ResourceCenterPageResult(
          items: batch.items,
          total: batch.items.length,
          hasMore: false,
          weekBatch: batch,
        );
      case 'pe_hot':
      case 'pe_download':
      case 'pe_sell':
        final page = await fetchLeaderboard(
          type: channel,
          kind: kind,
          start: start,
          span: span,
        );
        final sourceLabel = resourceCenterChannels[channel];
        final items = [
          for (final entry in page.items)
            ResourceCenterItem.fromLeaderboardEntry(
              entry,
              sourceLabel: sourceLabel,
            ),
        ];
        return ResourceCenterPageResult(
          items: items,
          total: page.total,
          hasMore: items.isNotEmpty && start + items.length < page.total,
        );
      case 'pc_download':
      case 'pc_like':
        return fetchPcPublicCatalog(
          metric: channel == 'pc_like' ? 'like' : 'download',
          itemType: pcItemType,
          offset: start,
          length: span,
        );
      default:
        throw ArgumentError.value(channel, 'channel', '无效的资源中心频道');
    }
  }

  /// Searches the resource center by direct ID or multi-source keyword matching.
  Future<ResourceCenterPageResult> searchResourceCenter(
    String query, {
    required ResourceCenterPlatform platform,
    bool includeHot = true,
    int pcScanPages = 3,
  }) async {
    if (pcScanPages <= 0) {
      throw ArgumentError.value(pcScanPages, 'pcScanPages', '必须大于 0');
    }
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return ResourceCenterPageResult(items: const [], total: 0, hasMore: false);
    }

    final directId = extractResourceId(trimmed);
    if (directId != null) {
      try {
        final detail = await fetchResourceDetailById(
          directId,
          isDesktop: platform.isDesktop,
        );
        final item = ResourceCenterItem.fromDetail(
          directId,
          detail,
          sourceLabel: 'ID 直查',
        );
        return ResourceCenterPageResult(
          items: [item],
          total: 1,
          hasMore: false,
          scopeNote: '按资源 ID 精确直查（公开接口，免登录）',
        );
      } on McDevException {
        return ResourceCenterPageResult(
          items: const [],
          total: 0,
          hasMore: false,
          scopeNote: '未找到 ID 为 $directId 的${platform.label}资源（可能已下架或属于另一平台）',
        );
      }
    }

    if (platform == ResourceCenterPlatform.pe) {
      return _searchPeResourceCenter(trimmed, includeHot: includeHot);
    }
    return _searchPcResourceCenter(trimmed, pcScanPages: pcScanPages);
  }

  Future<WeeklyNewBatch> _fetchPeWeeklyNewForDate(
    String dateId, {
    String? kind,
  }) async {
    final params = <String, String>{
      'dateid': dateId,
      if (kind != null && kind.isNotEmpty)
        'first_type': '${leaderboardFirstType('pe_download', kind)}',
    };
    final uri = Uri.https(
      'mc-launcher.webapp.163.com',
      '/square/us_hot_item_week_rank/',
      params,
    );
    final result = await _getJson(uri);
    final data = result['data'];

    List<Map<String, dynamic>> rows;
    Map<String, dynamic>? meta;
    if (data is List) {
      rows = ResourceOptions.maps(data);
    } else if (data is Map) {
      meta = Map<String, dynamic>.from(data);
      final rawList = meta['data'] ?? meta['list'] ?? meta['items'];
      if (rawList is! List) {
        throw McDevException('每周新品榜响应格式异常', uri);
      }
      rows = ResourceOptions.maps(rawList);
    } else {
      throw McDevException('每周新品榜响应格式异常', uri);
    }

    final items = <ResourceCenterItem>[];
    for (var i = 0; i < rows.length; i++) {
      final item = ResourceCenterItem.fromWeeklyNewJson(
        rows[i],
        fallbackRank: i + 1,
      );
      if (item.id.isNotEmpty) {
        items.add(item);
      }
    }

    final firstRow = rows.isNotEmpty ? rows.first : null;
    final startDate = _pickDateField(
      meta?['start_date'] ?? firstRow?['start_date'],
      fallback: WeeklyNewBatch._formatUtcDateId(
        WeeklyNewBatch._parseDateId(dateId).subtract(const Duration(days: 6)),
      ),
    );
    final endDate = _pickDateField(
      meta?['end_date'] ?? firstRow?['end_date'],
      fallback: dateId,
    );
    final weekOfYear = LeaderboardResourceDetail._count(
      meta?['week_of_year'] ?? firstRow?['week_of_year'],
    );

    return WeeklyNewBatch(
      dateId: dateId,
      startDate: startDate,
      endDate: endDate,
      weekOfYear: weekOfYear,
      items: items,
    );
  }

  Future<ResourceCenterPageResult> _searchPeResourceCenter(
    String query, {
    required bool includeHot,
  }) async {
    if (cookie.isEmpty) {
      return ResourceCenterPageResult(
        items: const [],
        total: 0,
        hasMore: false,
        scopeNote: '手游关键词检索需要登录开发者账号，未登录时可直接输入资源 ID 精确直查',
      );
    }

    final tasks = <Future<List<ResourceCenterItem>> Function()>[
      () async {
        final batch = await fetchPeWeeklyNew();
        return batch.items;
      },
      for (final kind in leaderboardKinds.keys)
        () async {
          final page = await fetchLeaderboard(
            type: 'pe_download',
            kind: kind,
            start: 0,
            span: 50,
          );
          return [
            for (final entry in page.items)
              ResourceCenterItem.fromLeaderboardEntry(
                entry,
                sourceLabel: '免费榜',
              ),
          ];
        },
      () => _fetchRankListItemInfo(
        type: 'pe_download',
        query: query,
        sourceLabel: '免费榜',
      ),
      for (final kind in leaderboardKinds.keys)
        () async {
          final page = await fetchLeaderboard(
            type: 'pe_sell',
            kind: kind,
            start: 0,
            span: 50,
          );
          return [
            for (final entry in page.items)
              ResourceCenterItem.fromLeaderboardEntry(
                entry,
                sourceLabel: '畅销榜',
              ),
          ];
        },
      () => _fetchRankListItemInfo(
        type: 'pe_sell',
        query: query,
        sourceLabel: '畅销榜',
      ),
      if (includeHot)
        for (final kind in leaderboardKinds.keys)
          () async {
            final page = await fetchLeaderboard(
              type: 'pe_hot',
              kind: kind,
              start: 0,
              span: 50,
            );
            return [
              for (final entry in page.items)
                ResourceCenterItem.fromLeaderboardEntry(
                  entry,
                  sourceLabel: '热门飙升',
                ),
            ];
          },
    ];

    final batches = await _mapWithConcurrency(tasks, 6, (task) async {
      try {
        return await task();
      } catch (_) {
        return const <ResourceCenterItem>[];
      }
    });

    final merged = _mergeAndDeduplicate(batches);
    final matched = _filterAndRankMatches(merged, query);
    final scope = includeHot
        ? '已检索本周上新、热门飙升、免费榜与畅销榜（全站搜索需游戏登录，可直接输入资源 ID 精确直查）'
        : '已检索本周上新、免费榜与畅销榜（全站搜索需游戏登录，可直接输入资源 ID 精确直查）';
    return ResourceCenterPageResult(
      items: matched,
      total: matched.length,
      hasMore: false,
      scopeNote: scope,
    );
  }

  Future<ResourceCenterPageResult> _searchPcResourceCenter(
    String query, {
    required int pcScanPages,
  }) async {
    if (cookie.isNotEmpty) {
      final tasks = <Future<List<ResourceCenterItem>> Function()>[
        for (final type in const ['pc_download', 'pc_like'])
          for (final kind in leaderboardKinds.keys)
            () async {
              final page = await fetchLeaderboard(
                type: type,
                kind: kind,
                start: 0,
                span: 100,
              );
              final label = resourceCenterChannels[type];
              return [
                for (final entry in page.items)
                  ResourceCenterItem.fromLeaderboardEntry(
                    entry,
                    sourceLabel: label,
                  ),
              ];
            },
      ];

      var anySucceeded = false;
      final batches = await _mapWithConcurrency(tasks, 6, (task) async {
        try {
          final items = await task();
          anySucceeded = true;
          return items;
        } catch (_) {
          return const <ResourceCenterItem>[];
        }
      });

      if (anySucceeded) {
        final merged = _mergeAndDeduplicate(batches);
        final matched = _filterAndRankMatches(merged, query);
        return ResourceCenterPageResult(
          items: matched,
          total: matched.length,
          hasMore: false,
          scopeNote: '已检索端游下载榜与点赞榜（多分类前 100 名），亦可直接输入资源 ID 精确直查',
        );
      }
    }

    const pageSize = 16;
    final pages = List<int>.generate(pcScanPages, (index) => index);
    final batches = await _mapWithConcurrency(pages, 3, (pageIndex) async {
      try {
        final page = await fetchPcPublicCatalog(
          metric: 'download',
          itemType: pcPublicItemTypeComponent,
          offset: pageIndex * pageSize,
          length: pageSize,
        );
        return page.items;
      } catch (_) {
        return const <ResourceCenterItem>[];
      }
    });

    final merged = _mergeAndDeduplicate(batches);
    final matched = _filterAndRankMatches(merged, query);
    return ResourceCenterPageResult(
      items: matched,
      total: matched.length,
      hasMore: false,
      scopeNote:
          '未登录开发者账号，已扫描端游公开下载榜前 ${pcScanPages * pageSize} 条，亦可直接输入资源 ID 精确直查',
    );
  }

  Future<List<ResourceCenterItem>> _fetchRankListItemInfo({
    required String type,
    required String query,
    required String sourceLabel,
  }) async {
    final uri = Uri.https(
      'mc-launcher.webapp.163.com',
      '/square/rank_list_item_info/',
      {'type': type, 'item_name': query, 'start': '0', 'span': '100'},
    );
    final payload = await _getJson(uri);
    final data = payload['data'];
    final rawList = data is List
        ? data
        : (data is Map ? (data['data'] ?? data['list'] ?? data['items']) : null);
    if (rawList is! List) return const [];
    final rows = ResourceOptions.maps(rawList);
    final items = <ResourceCenterItem>[];
    for (final row in rows) {
      final id = LeaderboardResourceDetail._text(
        row['item_id'] ?? row['goods_id'] ?? row['iid'],
      );
      if (id.isEmpty) continue;
      final name = LeaderboardResourceDetail._text(
        row['item_name'] ?? row['goods_name'] ?? row['res_name'],
      );
      items.add(
        ResourceCenterItem(
          id: id,
          name: name.isNotEmpty ? name : '未命名',
          author: LeaderboardResourceDetail._text(row['developer_name']),
          isDesktop: type.startsWith('pc_'),
          iconUrl: LeaderboardResourceDetail._imageUrl(row['icon_url']),
          rank: LeaderboardResourceDetail._count(row['rank']),
          sourceLabel: sourceLabel,
        ),
      );
    }
    return items;
  }

  Future<Map<String, String>> _tryFetchPcBatchCovers(List<String> ids) async {
    final payload = await _tryPostPublicJson(
      Uri.https(
        'x19mclobt.nie.netease.com',
        '/item-channel/query/search-item-channel-list-by-id',
      ),
      {'item_id_list': ids, 'channel_id': 11},
    );
    final entities = payload?['entities'];
    if (entities is! List) return const {};
    final covers = <String, String>{};
    for (final raw in entities) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final id = LeaderboardResourceDetail._text(
        row['item_id'] ?? row['entity_id'],
      );
      final url = LeaderboardResourceDetail._imageUrl(row['title_image_url']);
      if (id.isNotEmpty && url != null) {
        covers[id] = url;
      }
    }
    return covers;
  }

  Future<Map<String, ({int? diamonds, int? points})>> _tryFetchPcBatchPrices(
    List<String> ids,
  ) async {
    final payload = await _tryPostPublicJson(
      Uri.https(
        'x19mclobt.nie.netease.com',
        '/item-price/query/search-by-items',
      ),
      {'item_ids': ids},
    );
    final entities = payload?['entities'];
    if (entities is! List) return const {};
    final prices = <String, ({int? diamonds, int? points})>{};
    for (final raw in entities) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final id = LeaderboardResourceDetail._text(
        row['item_id'] ?? row['entity_id'],
      );
      if (id.isEmpty) continue;
      final diamonds = LeaderboardResourceDetail._count(
        row['diamonds'] ?? row['diamond'],
      );
      final points = LeaderboardResourceDetail._count(row['points']);
      if (diamonds != null || points != null) {
        prices[id] = (diamonds: diamonds, points: points);
      }
    }
    return prices;
  }

  Future<Map<String, dynamic>?> _tryFetchPcItemEntity(String itemId) async {
    final payload = await _tryPostPublicJson(
      Uri.https('x19mclobt.nie.netease.com', '/item/query/search-by-iid'),
      {'item_id': itemId},
    );
    final entity = payload?['entity'];
    if (entity is! Map<String, dynamic>) return null;
    final entityId = LeaderboardResourceDetail._text(
      entity['entity_id'] ?? entity['item_id'],
    );
    if (entityId.isNotEmpty && entityId != itemId) return null;
    return entity;
  }

  static String _validateDateId(String dateId) {
    final trimmed = dateId.trim();
    WeeklyNewBatch._parseDateId(trimmed);
    return trimmed;
  }

  static String _pickDateField(Object? raw, {required String fallback}) {
    final text = LeaderboardResourceDetail._text(raw);
    return text.isNotEmpty ? text : fallback;
  }

  static List<ResourceCenterItem> _mergeAndDeduplicate(
    List<List<ResourceCenterItem>> batches,
  ) {
    final byId = <String, ResourceCenterItem>{};
    for (final batch in batches) {
      for (final item in batch) {
        if (item.id.isEmpty) continue;
        final existing = byId[item.id];
        if (existing == null) {
          byId[item.id] = item;
        } else {
          byId[item.id] = existing.copyWith(
            name: existing.name == '未命名' && item.name != '未命名'
                ? item.name
                : existing.name,
            author: existing.author.isEmpty ? item.author : existing.author,
            iconUrl: existing.iconUrl ?? item.iconUrl,
            summary: existing.summary.isEmpty ? item.summary : existing.summary,
            downloads: existing.downloads ?? item.downloads,
            likes: existing.likes ?? item.likes,
            periodDownloads: existing.periodDownloads ?? item.periodDownloads,
            rating: existing.rating ?? item.rating,
            avgPlayMinutes: existing.avgPlayMinutes ?? item.avgPlayMinutes,
            diamonds: existing.diamonds ?? item.diamonds,
            points: existing.points ?? item.points,
            publishedAt: existing.publishedAt ?? item.publishedAt,
            version: existing.version.isEmpty ? item.version : existing.version,
            metricText: existing.metricText.isEmpty
                ? item.metricText
                : existing.metricText,
            sourceLabel: _combineSourceLabels(
              existing.sourceLabel,
              item.sourceLabel,
            ),
            isNew: existing.isNew || item.isNew,
          );
        }
      }
    }
    return byId.values.toList();
  }

  static String _combineSourceLabels(String current, String incoming) {
    final parts = <String>{
      for (final part in current.split(' · '))
        if (part.trim().isNotEmpty) part.trim(),
      for (final part in incoming.split(' · '))
        if (part.trim().isNotEmpty) part.trim(),
    };
    return parts.join(' · ');
  }

  static List<ResourceCenterItem> _filterAndRankMatches(
    List<ResourceCenterItem> items,
    String query,
  ) {
    final needle = query.toLowerCase();
    final scored = <({ResourceCenterItem item, int score, int order})>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final score = _matchPriority(item, needle);
      if (score != null) {
        scored.add((item: item, score: score, order: i));
      }
    }
    scored.sort((a, b) {
      final byScore = a.score.compareTo(b.score);
      if (byScore != 0) return byScore;
      final rankA = a.item.rank ?? 999999;
      final rankB = b.item.rank ?? 999999;
      final byRank = rankA.compareTo(rankB);
      if (byRank != 0) return byRank;
      return a.order.compareTo(b.order);
    });
    return [for (final entry in scored) entry.item];
  }

  static int? _matchPriority(ResourceCenterItem item, String needle) {
    final name = item.name.toLowerCase();
    if (name == needle) return 0;
    if (name.startsWith(needle)) return 1;
    if (name.contains(needle)) return 2;
    if (item.author.toLowerCase().contains(needle)) return 3;
    if (item.id.toLowerCase().contains(needle)) return 4;
    return null;
  }

  static Future<List<T>> _mapWithConcurrency<S, T>(
    List<S> items,
    int maxConcurrency,
    Future<T> Function(S item) task,
  ) async {
    if (items.isEmpty) return const [];
    final results = List<T?>.filled(items.length, null);
    var nextIndex = 0;
    final workerCount = min(maxConcurrency, items.length);

    Future<void> worker() async {
      while (true) {
        final current = nextIndex++;
        if (current >= items.length) break;
        results[current] = await task(items[current]);
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
    return [for (final value in results) value as T];
  }
}
