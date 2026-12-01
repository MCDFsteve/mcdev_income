part of '../core.dart';

final _pcMcVersionCache = Expando<Map<String, String>>('pcMcVersionCache');

extension LeaderboardResourceApi on McDevApi {
  /// Public resource queries. Never use the authenticated platform helpers:
  /// these hosts do not need the developer cookie or any WeChat credentials.
  Future<LeaderboardResourceDetail> fetchLeaderboardResource(
    LeaderboardEntry entry,
  ) async {
    if (!entry.hasResourceDetails) throw ArgumentError('该条目没有有效的资源 ID');
    final uri = entry.isDesktop
        ? Uri.https('x19mclobt.nie.netease.com', '/item/query/search-by-iid')
        : Uri.https(
            'g79apigatewayobt.nie.netease.com',
            '/h5/pe-item-detail-v2',
          );
    final body = <String, dynamic>{
      if (!entry.isDesktop) 'channel_id': 5,
      'item_id': entry.id,
    };
    if (!entry.isDesktop) {
      // Public H5 sharing-page signature; this salt is not an account secret.
      body['sign'] = md5
          .convert(
            utf8.encode('channel_id=5&item_id=${entry.id}&mc#h5page#web'),
          )
          .toString();
    }

    late final LeaderboardResourceDetail baseDetail;
    try {
      final response = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw McDevException('资源详情暂时无法获取，请稍后重试', uri);
      }
      final result = jsonDecode(utf8.decode(response.bodyBytes));
      if (result is! Map<String, dynamic>) {
        throw McDevException('资源详情响应格式异常', uri);
      }
      if (result['code'] != 0) {
        throw McDevException(
          result['code'] == 16 ? '暂时找不到该资源，可能已下架' : '资源详情暂时无法获取，请稍后重试',
          uri,
        );
      }
      final entity = result['entity'];
      if (entity is! Map<String, dynamic> ||
          '${entity['item_id'] ?? entity['entity_id']}' != entry.id) {
        throw McDevException('资源详情响应格式异常', uri);
      }
      baseDetail = LeaderboardResourceDetail.fromJson(
        entity,
        isDesktop: entry.isDesktop,
      );
    } on TimeoutException {
      throw McDevException('资源详情请求超时，请重试', uri);
    } on FormatException {
      throw McDevException('资源详情响应格式异常', uri);
    } on http.ClientException {
      throw McDevException('无法连接资源服务，请检查网络后重试', uri);
    }

    if (!entry.isDesktop) {
      return baseDetail;
    }

    return _enrichPcResourceDetail(entry.id, baseDetail);
  }

  /// Convenience wrapper to fetch a public resource detail directly by ID.
  Future<LeaderboardResourceDetail> fetchResourceDetailById(
    String itemId, {
    required bool isDesktop,
  }) {
    final entry = LeaderboardEntry(
      {'item_id': itemId.trim()},
      type: isDesktop ? 'pc_download' : 'pe_download',
      fallbackRank: 1,
    );
    return fetchLeaderboardResource(entry);
  }

  /// Public mobile developer homepage profile. Never sends developer cookies.
  Future<PeDeveloperProfile> fetchPeDeveloperProfile(String developerId) async {
    final trimmed = developerId.trim();
    if (!RegExp(r'^[1-9]\d{0,31}$').hasMatch(trimmed)) {
      throw ArgumentError.value(developerId, 'developerId', '无效的开发者 ID');
    }
    final uri = Uri.https(
      'g79apigatewayobt.nie.netease.com',
      '/h5/pe-developer-homepage/load_developer_homepage/get/',
    );
    final body = <String, dynamic>{
      'id': trimmed,
      'sign': md5.convert(utf8.encode('id=$trimmed&mc#h5page#web')).toString(),
    };

    try {
      final response = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw McDevException('开发者资料暂时无法获取，请稍后重试', uri);
      }
      final result = jsonDecode(utf8.decode(response.bodyBytes));
      if (result is! Map<String, dynamic>) {
        throw McDevException('开发者资料响应格式异常', uri);
      }
      if (result['code'] != 0) {
        throw McDevException(
          result['code'] == 16 ? '暂时找不到该开发者资料' : '开发者资料暂时无法获取，请稍后重试',
          uri,
        );
      }
      final entity = result['entity'];
      if (entity is! Map<String, dynamic> ||
          (entity['developer_info_id'] != null &&
              '${entity['developer_info_id']}' != trimmed)) {
        throw McDevException('开发者资料响应格式异常', uri);
      }
      return PeDeveloperProfile.fromJson(entity);
    } on TimeoutException {
      throw McDevException('开发者资料请求超时，请重试', uri);
    } on FormatException {
      throw McDevException('开发者资料响应格式异常', uri);
    } on http.ClientException {
      throw McDevException('无法连接开发者服务，请检查网络后重试', uri);
    }
  }

  Future<LeaderboardResourceDetail> _enrichPcResourceDetail(
    String itemId,
    LeaderboardResourceDetail detail,
  ) async {
    final coverFuture = _tryFetchPcCoverUrl(itemId);
    final priceFuture = _tryFetchPcPrice(itemId);
    final versionsFuture = _tryFetchPcMcVersions(itemId);
    final relatedFuture = _tryFetchPcRelatedItems(itemId);

    final coverUrl = await coverFuture;
    final price = await priceFuture;
    final mcVersions = await versionsFuture;
    final relatedItems = await relatedFuture;

    final resolvedIcon = detail.iconUrl ?? coverUrl;
    final resolvedImages = resolvedIcon == null
        ? detail.images
        : [
            for (final url in detail.images)
              if (url != resolvedIcon) url,
          ];

    return detail.copyWith(
      iconUrl: resolvedIcon,
      images: resolvedImages,
      diamonds: detail.diamonds ?? price?.diamonds,
      points: detail.points ?? price?.points,
      mcVersions: mcVersions.isNotEmpty ? mcVersions : detail.mcVersions,
      relatedItems: relatedItems.isNotEmpty
          ? relatedItems
          : detail.relatedItems,
    );
  }

  Future<Map<String, dynamic>?> _tryPostPublicJson(
    Uri uri,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic> || decoded['code'] != 0) {
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _tryFetchPcCoverUrl(String itemId) async {
    final payload = await _tryPostPublicJson(
      Uri.https(
        'x19mclobt.nie.netease.com',
        '/item-channel/query/search-by-item-channel',
      ),
      {'item_id': itemId, 'channel_id': 11},
    );
    if (payload == null) return null;
    final candidates = <Map<String, dynamic>>[];
    final entity = payload['entity'];
    if (entity is Map) {
      candidates.add(Map<String, dynamic>.from(entity));
    }
    final entities = payload['entities'];
    if (entities is List) {
      for (final raw in entities) {
        if (raw is Map) {
          candidates.add(Map<String, dynamic>.from(raw));
        }
      }
    }
    for (final row in candidates) {
      final rowItemId = LeaderboardResourceDetail._text(row['item_id']);
      if (rowItemId.isNotEmpty && rowItemId != itemId) continue;
      final url = LeaderboardResourceDetail._imageUrl(row['title_image_url']);
      if (url != null) return url;
    }
    return null;
  }

  Future<({int? diamonds, int? points})?> _tryFetchPcPrice(
    String itemId,
  ) async {
    final payload = await _tryPostPublicJson(
      Uri.https(
        'x19mclobt.nie.netease.com',
        '/item-price/query/search-by-items',
      ),
      {
        'item_ids': [itemId],
      },
    );
    final entities = payload?['entities'];
    if (entities is! List || entities.isEmpty) return null;
    Map<String, dynamic>? match;
    for (final raw in entities) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final rowId = LeaderboardResourceDetail._text(
        row['item_id'] ?? row['entity_id'],
      );
      if (rowId == itemId) {
        match = row;
        break;
      }
      match ??= rowId.isEmpty ? row : null;
    }
    if (match == null) return null;
    final diamonds = LeaderboardResourceDetail._count(
      match['diamonds'] ?? match['diamond'],
    );
    final points = LeaderboardResourceDetail._count(match['points']);
    if (diamonds == null && points == null) return null;
    return (diamonds: diamonds, points: points);
  }

  Future<List<String>> _tryFetchPcMcVersions(String itemId) async {
    final payload = await _tryPostPublicJson(
      Uri.https(
        'x19mclobt.nie.netease.com',
        '/item-mc-version/query/search-by-items',
      ),
      {
        'item_ids': [itemId],
      },
    );
    final entities = payload?['entities'];
    if (entities is! List || entities.isEmpty) return const [];

    final versionIds = <String>[];
    final seenIds = <String>{};
    for (final raw in entities) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final rowItemId = LeaderboardResourceDetail._text(row['item_id']);
      if (rowItemId.isNotEmpty && rowItemId != itemId) continue;
      final versionId = LeaderboardResourceDetail._text(row['mc_version_id']);
      if (versionId.isNotEmpty && seenIds.add(versionId)) {
        versionIds.add(versionId);
      }
    }
    if (versionIds.isEmpty) return const [];

    final cache = _pcMcVersionCache[this] ??= <String, String>{};
    final missingIds = [
      for (final id in versionIds)
        if (!cache.containsKey(id)) id,
    ];
    if (missingIds.isNotEmpty) {
      final dictPayload = await _tryPostPublicJson(
        Uri.https(
          'x19mclobt.nie.netease.com',
          '/mc-version/query/search-by-ids',
        ),
        {'entity_ids': missingIds},
      );
      final dictEntities = dictPayload?['entities'];
      if (dictEntities is List) {
        for (final raw in dictEntities) {
          if (raw is! Map) continue;
          final row = Map<String, dynamic>.from(raw);
          final id = LeaderboardResourceDetail._text(
            row['entity_id'] ?? row['id'],
          );
          final name = LeaderboardResourceDetail._text(
            row['name'] ?? row['mc_version_name'] ?? row['version'],
          );
          if (id.isNotEmpty && name.isNotEmpty) {
            cache[id] = name;
          }
        }
      }
    }

    final resolved = <String>{};
    for (final id in versionIds) {
      final name = cache[id];
      if (name != null && name.isNotEmpty) {
        resolved.add(name);
      }
    }
    return List.unmodifiable(resolved);
  }

  Future<List<ResourceCenterItem>> _tryFetchPcRelatedItems(
    String itemId,
  ) async {
    final payload = await _tryPostPublicJson(
      Uri.https('x19mclobt.nie.netease.com', '/item/query/related'),
      {'item_id': itemId, 'offset': 0, 'length': 8},
    );
    final entities = payload?['entities'];
    if (entities is! List || entities.isEmpty) return const [];

    final items = <ResourceCenterItem>[];
    final seen = <String>{itemId};
    for (final raw in entities) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final item = ResourceCenterItem.fromPcEntityJson(
        row,
        sourceLabel: '相关推荐',
      );
      if (item.id.isNotEmpty &&
          RegExp(r'^[1-9]\d{0,31}$').hasMatch(item.id) &&
          seen.add(item.id)) {
        items.add(item);
      }
    }
    return List.unmodifiable(items);
  }

  /// Public mobile comments, with newest ordinary comments first.
  /// [length] is the cumulative number of ordinary comments, not a page size.
  /// Pinned and hot comments are returned separately by the service and merged
  /// by the model. No developer cookie or WeChat credentials are sent.
  Future<LeaderboardResourceComments> fetchLeaderboardResourceComments(
    LeaderboardEntry entry, {
    int length = 20,
  }) async {
    if (!entry.hasResourceDetails) throw ArgumentError('该条目没有有效的资源 ID');
    if (entry.isDesktop) {
      // A PC item passed to the PE endpoint misleadingly succeeds with no rows.
      throw UnsupportedError('当前公开接口暂不提供端游评论');
    }
    if (length <= 0) throw ArgumentError.value(length, 'length', '必须大于 0');

    final uri = Uri.https(
      'g79apigatewayobt.nie.netease.com',
      '/h5/pe-user-comment',
    );
    final body = <String, dynamic>{
      'item_id': entry.id,
      'length': length,
      'sort_type': 0,
      'order': 0,
    };
    final keys = body.keys.toList()..sort();
    body['sign'] = md5
        .convert(
          utf8.encode(
            '${keys.map((key) => '$key=${body[key]}&').join()}mc#h5page#web',
          ),
        )
        .toString();

    try {
      final response = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw McDevException('评论暂时无法获取，请稍后重试', uri);
      }
      final result = jsonDecode(utf8.decode(response.bodyBytes));
      if (result is! Map<String, dynamic>) {
        throw McDevException('评论响应格式异常', uri);
      }
      if (result['code'] != 0) {
        throw McDevException(
          result['code'] == 16 ? '暂时找不到该资源，可能已下架' : '评论暂时无法获取，请稍后重试',
          uri,
        );
      }
      final entity = result['entity'];
      if (entity is! Map<String, dynamic> ||
          '${entity['entity_id']}' != entry.id ||
          entity['comment_list'] is! List ||
          (entity['top_comment_list'] != null &&
              entity['top_comment_list'] is! List) ||
          (entity['hot_comment_list'] != null &&
              entity['hot_comment_list'] is! List)) {
        throw McDevException('评论响应格式异常', uri);
      }
      return LeaderboardResourceComments.fromJson(
        entity,
        requestedLength: length,
      );
    } on TimeoutException {
      throw McDevException('评论请求超时，请重试', uri);
    } on FormatException {
      throw McDevException('评论响应格式异常', uri);
    } on http.ClientException {
      throw McDevException('无法连接评论服务，请检查网络后重试', uri);
    }
  }
}
