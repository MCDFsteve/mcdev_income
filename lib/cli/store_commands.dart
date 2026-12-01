part of 'cli.dart';

extension _StoreCommands on McdevCli {
  Future<McDevApi> _publicOrAuthedApi({bool preferAuth = false}) async {
    var cookie = '';
    if (preferAuth) {
      final envCookie = environment['MCDEV_COOKIE'];
      if (envCookie != null && envCookie.isNotEmpty) {
        cookie = envCookie;
      } else {
        try {
          final session = await LoginService.readLoginSession();
          if (session != null && !session.isExpired) {
            cookie = await LoginService.buildCookieHeader();
          }
        } catch (_) {
          cookie = '';
        }
      }
    }
    final client =
        apiFactory?.call(cookie, 'pe') ??
        McDevApi(cookie: cookie, category: 'pe');
    _apis.add(client);
    return client;
  }

  String _parseWeekDateId(String raw) {
    final trimmed = raw.trim();
    if (!RegExp(r'^\d{8}$').hasMatch(trimmed)) {
      throw CliFailure('invalid_input', '日期格式应为 YYYYMMDD：$raw');
    }
    final year = int.parse(trimmed.substring(0, 4));
    final month = int.parse(trimmed.substring(4, 6));
    final day = int.parse(trimmed.substring(6, 8));
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      throw CliFailure('invalid_input', '无效的日历日期：$raw');
    }
    return trimmed;
  }

  Future<Object?> _store(String action) async {
    switch (action) {
      case 'new':
        return _storeNew();
      case 'list':
        return _storeList();
      case 'search':
        return _storeSearch();
      case 'detail':
        return _storeDetail();
      case 'developer':
        return _storeDeveloper();
      default:
        throw CliFailure('unknown_command', 'store $action');
    }
  }

  Future<Map<String, dynamic>> _storeNew() async {
    final dateId = has('date') ? _parseWeekDateId(str('date')!) : null;
    final limit = integer(str('limit'), 'limit', min: 1, max: 100);
    final client = await api(forCategory: 'pe');
    final batch = await client.fetchPeWeeklyNew(dateId: dateId);
    final items = batch.items.take(limit).toList();
    return {
      'platform': 'pe',
      'channel': 'pe_week_new',
      'date_id': batch.dateId,
      'start_date': WeeklyNewBatch.formatDateId(batch.startDate),
      'end_date': WeeklyNewBatch.formatDateId(batch.endDate),
      if (batch.weekOfYear != null) 'week_of_year': batch.weekOfYear,
      'total': batch.items.length,
      'has_more': items.length < batch.items.length,
      'items': [for (final item in items) item.toJson()],
    };
  }

  Future<Map<String, dynamic>> _storeList() async {
    final requestedChannel = has('channel') ? str('channel')! : null;
    var platform = str('platform')!;
    if (!has('platform') &&
        requestedChannel != null &&
        requestedChannel.startsWith('pc_')) {
      platform = 'pc';
    }
    final isDesktop = platform == 'pc';
    final channel =
        requestedChannel ?? (isDesktop ? 'pc_download' : 'pe_week_new');

    if (isDesktop && !channel.startsWith('pc_')) {
      throw CliFailure('invalid_input', '频道 $channel 不属于端游 (pc) 平台');
    }
    if (!isDesktop && !channel.startsWith('pe_')) {
      throw CliFailure('invalid_input', '频道 $channel 不属于手游 (pe) 平台');
    }
    if (has('date') && channel != 'pe_week_new') {
      throw CliFailure('invalid_input', '--date 仅适用于 pe_week_new 频道');
    }

    final dateId = has('date') ? _parseWeekDateId(str('date')!) : null;
    final kind = str('kind')!;
    final itemTypeName = str('item-type')!;
    final pcItemType = itemTypeName == 'game'
        ? pcPublicItemTypeGame
        : pcPublicItemTypeComponent;
    final pageNum = integer(str('page'), 'page', min: 1);
    final limit = integer(
      str('limit'),
      'limit',
      fallback: isDesktop ? 16 : 50,
      min: 1,
      max: 100,
    );
    final start = (pageNum - 1) * limit;

    final client = isDesktop
        ? await _publicOrAuthedApi(preferAuth: false)
        : await api(forCategory: 'pe');
    final result = await client.browseResourceCenter(
      channel: channel,
      kind: kind,
      start: start,
      span: limit,
      weekDateId: dateId,
      pcItemType: pcItemType,
    );

    final weekBatch = result.weekBatch;
    final List<ResourceCenterItem> items;
    final bool hasMore;
    if (channel == 'pe_week_new') {
      items = start >= result.items.length
          ? const []
          : result.items.skip(start).take(limit).toList();
      hasMore = start + items.length < result.total;
    } else {
      items = result.items;
      hasMore = result.hasMore;
    }

    return {
      'platform': platform,
      'channel': channel,
      'channel_label': resourceCenterChannels[channel],
      if (!isDesktop && channel != 'pe_week_new') 'kind': kind,
      if (isDesktop) 'item_type': itemTypeName,
      if (weekBatch != null) ...{
        'date_id': weekBatch.dateId,
        'start_date': WeeklyNewBatch.formatDateId(weekBatch.startDate),
        'end_date': WeeklyNewBatch.formatDateId(weekBatch.endDate),
        if (weekBatch.weekOfYear != null) 'week_of_year': weekBatch.weekOfYear,
      },
      'page': pageNum,
      'limit': limit,
      'total': result.total,
      'has_more': hasMore,
      'next_offset': hasMore ? start + items.length : null,
      if (result.scopeNote != null && result.scopeNote!.isNotEmpty)
        'scope_note': result.scopeNote,
      'items': [for (final item in items) item.toJson()],
    };
  }

  Future<Map<String, dynamic>> _storeSearch() async {
    final query = args.rest.single.trim();
    if (query.isEmpty) {
      throw CliFailure('invalid_input', '搜索关键词或资源 ID 不能为空');
    }
    final platformName = str('platform')!;
    final platform = platformName == 'pc'
        ? ResourceCenterPlatform.pc
        : ResourceCenterPlatform.pe;
    final limit = integer(str('limit'), 'limit', min: 1, max: 100);
    final directId = extractResourceId(query);

    final McDevApi client;
    if (directId != null) {
      client = await _publicOrAuthedApi(preferAuth: false);
    } else if (platform == ResourceCenterPlatform.pc) {
      client = await _publicOrAuthedApi(preferAuth: true);
    } else {
      client = await api(forCategory: 'pe');
    }

    final result = await client.searchResourceCenter(query, platform: platform);
    final items = result.items.take(limit).toList();
    return {
      'platform': platformName,
      'query': query,
      'resolved_id': ?directId,
      'total': result.total,
      'has_more': result.hasMore || items.length < result.items.length,
      if (result.scopeNote != null && result.scopeNote!.isNotEmpty)
        'scope_note': result.scopeNote,
      'items': [for (final item in items) item.toJson()],
    };
  }

  Future<Map<String, dynamic>> _storeDetail() async {
    final rawId = args.rest.single.trim();
    final id = extractResourceId(rawId);
    if (id == null) {
      throw CliFailure('invalid_input', '无效的资源 ID 或分享链接：$rawId');
    }
    final platformName = str('platform')!;
    final isDesktop = platformName == 'pc';
    final wantComments = flag('comments');
    final wantDeveloper = flag('developer');
    final commentsLimit = integer(
      str('comments-limit'),
      'comments-limit',
      min: 1,
      max: 100,
    );

    if (isDesktop && wantComments) {
      throw CliFailure('invalid_input', '端游 (pc) 公开接口暂不支持评论查询');
    }
    if (isDesktop && wantDeveloper) {
      throw CliFailure('invalid_input', '端游 (pc) 公开接口暂不支持开发者主页资料查询');
    }

    final client = await _publicOrAuthedApi(preferAuth: false);
    final detail = await client.fetchResourceDetailById(
      id,
      isDesktop: isDesktop,
    );

    LeaderboardResourceComments? comments;
    PeDeveloperProfile? developer;
    final tasks = <Future<void>>[
      if (wantComments)
        client
            .fetchLeaderboardResourceComments(
              LeaderboardEntry(
                {'item_id': id},
                type: 'pe_download',
                fallbackRank: 1,
              ),
              length: commentsLimit,
            )
            .then((value) => comments = value),
      if (wantDeveloper && detail.developerId.isNotEmpty)
        client
            .fetchPeDeveloperProfile(detail.developerId)
            .then((value) => developer = value),
    ];
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }

    return {
      'id': id,
      'platform': platformName,
      'detail': _detailJson(id, detail),
      if (wantComments) 'comments': _commentsJson(comments!),
      if (wantDeveloper) 'developer': developer?.toJson(),
    };
  }

  Future<Map<String, dynamic>> _storeDeveloper() async {
    final developerId = args.rest.single.trim();
    if (!RegExp(r'^[1-9]\d{0,31}$').hasMatch(developerId)) {
      throw CliFailure('invalid_input', '无效的开发者 ID：$developerId');
    }
    final client = await _publicOrAuthedApi(preferAuth: false);
    final profile = await client.fetchPeDeveloperProfile(developerId);
    return {
      'platform': 'pe',
      'developer_id': developerId,
      'developer': profile.toJson(),
    };
  }

  Map<String, dynamic> _detailJson(
    String id,
    LeaderboardResourceDetail detail,
  ) => {
    'id': id,
    'platform': detail.isDesktop ? 'pc' : 'pe',
    'is_desktop': detail.isDesktop,
    'name': detail.name,
    'author': detail.author,
    if (detail.developerId.isNotEmpty) 'developer_id': detail.developerId,
    if (detail.version.isNotEmpty) 'version': detail.version,
    if (detail.componentCode.isNotEmpty) 'component_code': detail.componentCode,
    'description': detail.description,
    if (detail.downloads != null) 'downloads': detail.downloads,
    if (detail.weekDownloads != null) 'week_downloads': detail.weekDownloads,
    if (detail.likes != null) 'likes': detail.likes,
    if (detail.rating != null) 'rating': detail.rating,
    if (detail.ratingCount != null) 'rating_count': detail.ratingCount,
    if (detail.commentCount != null) 'comment_count': detail.commentCount,
    if (detail.diamonds != null) 'diamonds': detail.diamonds,
    if (detail.points != null) 'points': detail.points,
    if (detail.priceLabel != null) 'price_label': detail.priceLabel,
    if (detail.iconUrl != null) 'icon_url': detail.iconUrl,
    'images': detail.images,
    if (detail.createdAt != null)
      'created_at': detail.createdAt!.toUtc().toIso8601String(),
    if (detail.updatedAt != null)
      'updated_at': detail.updatedAt!.toUtc().toIso8601String(),
    'mc_versions': detail.mcVersions,
    'tags': detail.tags,
    'related_items': [for (final item in detail.relatedItems) item.toJson()],
  };

  Map<String, dynamic> _commentsJson(LeaderboardResourceComments page) => {
    if (page.total != null) 'total': page.total,
    'requested_length': page.requestedLength,
    'has_more': page.hasMore,
    'items': [
      for (final c in page.comments)
        {
          'id': c.id,
          'author': c.author,
          'text': c.text,
          if (c.rating != null) 'rating': c.rating,
          if (c.publishedAt != null)
            'published_at': c.publishedAt!.toUtc().toIso8601String(),
          if (c.likes != null) 'likes': c.likes,
          if (c.replyCount != null) 'reply_count': c.replyCount,
          if (c.avatarUrl != null) 'avatar_url': c.avatarUrl,
          'is_developer': c.isDeveloper,
          'is_pinned': c.isPinned,
          'is_hot': c.isHot,
        },
    ],
  };
}
