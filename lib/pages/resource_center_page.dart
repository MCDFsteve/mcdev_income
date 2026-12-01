part of '../main.dart';

class ResourceCenterPage extends StatefulWidget {
  const ResourceCenterPage({super.key, this.apiFactory, this.now});

  final McDevApi Function()? apiFactory;
  final DateTime Function()? now;

  @override
  State<ResourceCenterPage> createState() => _ResourceCenterPageState();
}

class _ResourceCenterPageState extends State<ResourceCenterPage> {
  static const _peChannelOrder = <String>[
    'pe_week_new',
    'pe_hot',
    'pe_download',
    'pe_sell',
  ];
  static const _pcChannelLabels = <String, String>{
    'pc_download': '下载榜',
    'pc_like': '点赞榜',
  };

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final _dateFormat = DateFormat('yyyy-MM-dd');

  ResourceCenterPlatform _platform = ResourceCenterPlatform.pe;
  String _peChannel = 'pe_week_new';
  String _pcChannel = 'pc_download';
  String _peKind = 'mods';
  int _pcItemType = pcPublicItemTypeComponent;
  int _start = 0;

  late List<String> _recentWeekDateIds;
  String? _selectedWeekDateId;
  WeeklyNewBatch? _currentWeekBatch;

  bool? _canAdvancedRanks;
  bool _loading = true;
  bool _needsLogin = false;
  String? _error;
  ResourceCenterPageResult? _result;
  String _activeQuery = '';

  int _requestId = 0;
  McDevApi? _activeApi;

  String get _currentChannel =>
      _platform.isDesktop ? _pcChannel : _peChannel;

  int get _pageSize => _platform.isDesktop ? 16 : 50;

  bool get _isSearching => _activeQuery.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _recentWeekDateIds = WeeklyNewBatch.recentWeeklyNewDateIds(
      count: 12,
      now: widget.now?.call(),
    );
    LoginCookieHelper.sessionRevision.addListener(_onSessionChanged);
    _loadCurrent();
  }

  @override
  void dispose() {
    LoginCookieHelper.sessionRevision.removeListener(_onSessionChanged);
    _activeApi?.close();
    _activeApi = null;
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _canAdvancedRanks = null;
    _loadCurrent();
  }

  Future<McDevApi> _createApi() async {
    if (widget.apiFactory != null) {
      return widget.apiFactory!();
    }
    final cookie = await LoginCookieHelper.buildCookieHeader();
    return McDevApi(
      cookie: cookie,
      category: _platform.isDesktop ? 'java' : 'pe',
    );
  }

  void _loadCurrent() {
    if (_isSearching) {
      _runSearch(_activeQuery);
    } else {
      _loadBrowse();
    }
  }

  Future<void> _loadBrowse() async {
    final requestId = ++_requestId;
    _activeApi?.close();
    _activeApi = null;
    setState(() {
      _loading = true;
      _error = null;
      _needsLogin = false;
    });

    McDevApi? api;
    try {
      api = await _createApi();
      if (!mounted || requestId != _requestId) {
        api.close();
        return;
      }
      _activeApi = api;

      if (!_platform.isDesktop && api.cookie.isEmpty) {
        setState(() {
          _needsLogin = true;
          _result = null;
          _loading = false;
        });
        return;
      }

      if (!_platform.isDesktop && _canAdvancedRanks == null) {
        try {
          final profile = await api.fetchDeveloperProfile();
          if (!mounted || requestId != _requestId) return;
          _canAdvancedRanks = profile.userRaw?['can_us_rank'] == true;
          if (_canAdvancedRanks == false && _peChannel == 'pe_hot') {
            _peChannel = 'pe_week_new';
            _start = 0;
          }
        } catch (_) {
          // Permission probe failure should not block other channels.
        }
      }

      final channel = _currentChannel;
      final page = await api.browseResourceCenter(
        channel: channel,
        kind: _peKind,
        start: channel == 'pe_week_new' ? 0 : _start,
        span: _pageSize,
        weekDateId: channel == 'pe_week_new' ? _selectedWeekDateId : null,
        pcItemType: _pcItemType,
        fallbackPreviousWeek:
            channel == 'pe_week_new' && _selectedWeekDateId == null,
      );
      if (!mounted || requestId != _requestId) return;

      setState(() {
        _result = page;
        if (channel == 'pe_week_new' && page.weekBatch != null) {
          _currentWeekBatch = page.weekBatch;
          _selectedWeekDateId = page.weekBatch!.dateId;
        }
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _error = error is McDevException ? error.message : error.toString();
      });
    } finally {
      if (identical(_activeApi, api)) {
        api?.close();
        _activeApi = null;
      }
      if (mounted && requestId == _requestId) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _runSearch(String rawQuery) async {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      _clearSearch();
      return;
    }

    final requestId = ++_requestId;
    _activeApi?.close();
    _activeApi = null;
    setState(() {
      _activeQuery = trimmed;
      _loading = true;
      _error = null;
      _needsLogin = false;
    });

    final isDirectId = extractResourceId(trimmed) != null;
    McDevApi? api;
    try {
      api = await _createApi();
      if (!mounted || requestId != _requestId) {
        api.close();
        return;
      }
      _activeApi = api;

      if (!isDirectId && !_platform.isDesktop && api.cookie.isEmpty) {
        setState(() {
          _needsLogin = true;
          _result = null;
          _loading = false;
        });
        return;
      }

      if (!isDirectId &&
          !_platform.isDesktop &&
          _canAdvancedRanks == null &&
          api.cookie.isNotEmpty) {
        try {
          final profile = await api.fetchDeveloperProfile();
          if (!mounted || requestId != _requestId) return;
          _canAdvancedRanks = profile.userRaw?['can_us_rank'] == true;
        } catch (_) {
          // Ignore permission probe error during search.
        }
      }

      final page = await api.searchResourceCenter(
        trimmed,
        platform: _platform,
        includeHot: _canAdvancedRanks != false,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() => _result = page);
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _error = error is McDevException ? error.message : error.toString();
      });
    } finally {
      if (identical(_activeApi, api)) {
        api?.close();
        _activeApi = null;
      }
      if (mounted && requestId == _requestId) {
        setState(() => _loading = false);
      }
    }
  }

  void _submitSearch() {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      if (_isSearching) {
        _clearSearch();
      }
      return;
    }
    _runSearch(query);
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _activeQuery = '';
      _error = null;
    });
    _loadBrowse();
  }

  void _selectPlatform(ResourceCenterPlatform platform) {
    if (_platform == platform) return;
    setState(() {
      _platform = platform;
      _start = 0;
      _result = null;
      _error = null;
      _needsLogin = false;
    });
    _scrollToTop();
    _loadCurrent();
  }

  void _selectChannel(String channel) {
    if (_currentChannel == channel) return;
    setState(() {
      if (_platform.isDesktop) {
        _pcChannel = channel;
      } else {
        _peChannel = channel;
      }
      _start = 0;
      _result = null;
      _error = null;
    });
    _scrollToTop();
    _loadBrowse();
  }

  void _selectPeKind(String kind) {
    if (_peKind == kind) return;
    setState(() {
      _peKind = kind;
      _start = 0;
      _result = null;
      _error = null;
    });
    _scrollToTop();
    _loadBrowse();
  }

  void _selectPcItemType(int itemType) {
    if (_pcItemType == itemType) return;
    setState(() {
      _pcItemType = itemType;
      _start = 0;
      _result = null;
      _error = null;
    });
    _scrollToTop();
    _loadBrowse();
  }

  void _selectWeek(String dateId) {
    if (_selectedWeekDateId == dateId) return;
    setState(() {
      _selectedWeekDateId = dateId;
      _result = null;
      _error = null;
    });
    _scrollToTop();
    _loadBrowse();
  }

  void _stepPage(int delta) {
    final next = max(0, _start + delta);
    if (next == _start) return;
    setState(() {
      _start = next;
      _result = null;
      _error = null;
    });
    _scrollToTop();
    _loadBrowse();
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _openLogin() async {
    final loggedIn = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginPage()));
    if (!mounted) return;
    if (loggedIn == true) {
      _canAdvancedRanks = null;
      _loadCurrent();
    }
  }

  void _openDetail(ResourceCenterItem item) {
    final entry = item.rank == null
        ? LeaderboardEntry(
            {
              'item_id': item.id,
              'item_name': item.name,
              'developer_name': item.author,
              if (item.iconUrl != null) 'icon_url': item.iconUrl,
            },
            type: item.isDesktop ? 'pc_download' : 'pe_download',
            fallbackRank: 0,
          )
        : item.toLeaderboardEntry();
    showOreDialog<void>(
      context: context,
      builder: (_) => LeaderboardResourceDialog(
        entry: entry,
        apiFactory: widget.apiFactory,
      ),
    );
  }

  String _formatWeekRange(String dateId) {
    final batch = _currentWeekBatch;
    if (batch != null && batch.dateId == dateId) {
      return _compactDateRange(
        WeeklyNewBatch.formatDateId(batch.startDate),
        WeeklyNewBatch.formatDateId(batch.endDate),
      );
    }
    final endFormatted = WeeklyNewBatch.formatDateId(dateId);
    if (RegExp(r'^\d{8}$').hasMatch(dateId)) {
      final year = int.parse(dateId.substring(0, 4));
      final month = int.parse(dateId.substring(4, 6));
      final day = int.parse(dateId.substring(6, 8));
      final start = DateTime.utc(year, month, day).subtract(
        const Duration(days: 6),
      );
      final startId =
          '${start.year.toString().padLeft(4, '0')}'
          '${start.month.toString().padLeft(2, '0')}'
          '${start.day.toString().padLeft(2, '0')}';
      return _compactDateRange(
        WeeklyNewBatch.formatDateId(startId),
        endFormatted,
      );
    }
    return endFormatted;
  }

  String _compactDateRange(String start, String end) {
    if (start.length >= 10 &&
        end.length >= 10 &&
        start.substring(0, 4) == end.substring(0, 4)) {
      return '$start ~ ${end.substring(5)}';
    }
    return '$start ~ $end';
  }

  String _plainSummary(String raw) => raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Widget _buildTopToolbar(double maxWidth) {
    final isWide = maxWidth >= 760;
    final platformSwitch = OreChoiceButtons(
      key: const ValueKey('resource-center-platform'),
      items: [
        for (final platform in ResourceCenterPlatform.values)
          Text(platform.label),
      ],
      selectedIndex: _platform.index,
      size: OreButtonSize.sm,
      onChanged: (index) =>
          _selectPlatform(ResourceCenterPlatform.values[index]),
    );

    final hasQueryInput = _searchController.text.isNotEmpty || _isSearching;
    final searchField = OreTextField(
      key: const ValueKey('resource-center-search-field'),
      controller: _searchController,
      hintText: '搜索名称、作者，或粘贴组件 ID / 链接',
      textInputAction: TextInputAction.search,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _submitSearch(),
      suffix: hasQueryInput
          ? OreIconButton(
              key: const ValueKey('resource-center-clear-search-icon'),
              tooltip: '清空',
              icon: const Icon(Icons.close, size: 16),
              onPressed: _clearSearch,
            )
          : null,
    );

    final searchButton = OreButton(
      key: const ValueKey('resource-center-search-button'),
      size: OreButtonSize.sm,
      onPressed: _loading ? null : _submitSearch,
      child: const Text('搜索'),
    );

    final refreshButton = OreIconButton(
      key: const ValueKey('resource-center-refresh'),
      tooltip: '刷新',
      icon: const Icon(Icons.refresh),
      onPressed: _loading ? null : _loadCurrent,
    );

    return OreStrip(
      tone: OreStripTone.dark,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isWide)
              Row(
                children: [
                  platformSwitch,
                  const SizedBox(width: 12),
                  Expanded(child: searchField),
                  const SizedBox(width: 8),
                  searchButton,
                  const SizedBox(width: 4),
                  refreshButton,
                ],
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: platformSwitch,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  refreshButton,
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: 8),
                  searchButton,
                ],
              ),
            ],
            if (_isSearching) ...[
              const SizedBox(height: 10),
              _buildSearchStatusBar(),
            ] else ...[
              const SizedBox(height: 10),
              _buildBrowseFilters(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSearchStatusBar() {
    final result = _result;
    final isDirectId = extractResourceId(_activeQuery) != null;
    final summaryText = _loading
        ? '正在搜索…'
        : isDirectId
        ? 'ID 直查 · ${result?.items.length ?? 0} 条结果'
        : '找到 ${result?.items.length ?? 0} 条结果';
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(summaryText, style: Theme.of(context).textTheme.bodySmall),
        OreButton(
          key: const ValueKey('resource-center-clear-search'),
          size: OreButtonSize.sm,
          variant: OreButtonVariant.secondary,
          onPressed: _clearSearch,
          child: const Text('清除搜索'),
        ),
      ],
    );
  }

  Widget _buildBrowseFilters() {
    if (_platform.isDesktop) {
      return Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in _pcChannelLabels.entries)
                OreButton(
                  key: ValueKey('resource-center-channel-${entry.key}'),
                  size: OreButtonSize.sm,
                  variant: _pcChannel == entry.key
                      ? OreButtonVariant.primary
                      : OreButtonVariant.secondary,
                  onPressed: () => _selectChannel(entry.key),
                  child: Text(entry.value),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in pcPublicItemTypes.entries)
                OreButton(
                  key: ValueKey('resource-center-pc-type-${entry.key}'),
                  size: OreButtonSize.sm,
                  variant: _pcItemType == entry.key
                      ? OreButtonVariant.primary
                      : OreButtonVariant.secondary,
                  onPressed: () => _selectPcItemType(entry.key),
                  child: Text(entry.value),
                ),
            ],
          ),
        ],
      );
    }

    final visiblePeChannels = [
      for (final channel in _peChannelOrder)
        if (_canAdvancedRanks != false || channel != 'pe_hot') channel,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final channel in visiblePeChannels)
                  OreButton(
                    key: ValueKey('resource-center-channel-$channel'),
                    size: OreButtonSize.sm,
                    variant: _peChannel == channel
                        ? OreButtonVariant.primary
                        : OreButtonVariant.secondary,
                    onPressed: () => _selectChannel(channel),
                    child: Text(resourceCenterChannels[channel] ?? channel),
                  ),
              ],
            ),
            if (_peChannel == 'pe_week_new') _buildWeekSelector(),
          ],
        ),
        if (_peChannel != 'pe_week_new') ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in leaderboardKinds.entries)
                OreButton(
                  key: ValueKey('resource-center-pe-kind-${entry.key}'),
                  size: OreButtonSize.sm,
                  variant: _peKind == entry.key
                      ? OreButtonVariant.primary
                      : OreButtonVariant.secondary,
                  onPressed: () => _selectPeKind(entry.key),
                  child: Text(entry.value),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildWeekSelector() {
    final activeDateId = _selectedWeekDateId ?? _recentWeekDateIds.first;
    final weekOptions = <String>[
      ..._recentWeekDateIds,
      if (!_recentWeekDateIds.contains(activeDateId)) activeDateId,
    ];
    final latestDateId = _recentWeekDateIds.first;
    final canGoNext = activeDateId.compareTo(latestDateId) < 0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OreIconButton(
          key: const ValueKey('resource-center-prev-week'),
          tooltip: '上一周',
          icon: const Icon(Icons.chevron_left),
          onPressed: _loading
              ? null
              : () => _selectWeek(
                  WeeklyNewBatch.previousWeeklyNewDateId(activeDateId),
                ),
        ),
        Flexible(
          child: OreDropdownButton<String>(
            key: const ValueKey('resource-center-week-dropdown'),
            size: OreButtonSize.sm,
            value: activeDateId,
            items: [
              for (final dateId in weekOptions)
                OreDropdownItem<String>(
                  value: dateId,
                  child: Text(_formatWeekRange(dateId)),
                ),
            ],
            onChanged: _loading
                ? null
                : (value) {
                    _selectWeek(value);
                  },
          ),
        ),
        OreIconButton(
          key: const ValueKey('resource-center-next-week'),
          tooltip: '下一周',
          icon: const Icon(Icons.chevron_right),
          onPressed: _loading || !canGoNext
              ? null
              : () => _selectWeek(
                  WeeklyNewBatch.nextWeeklyNewDateId(activeDateId),
                ),
        ),
      ],
    );
  }

  Widget _buildLoginPrompt() {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: OreCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 36),
                const SizedBox(height: 12),
                Text(
                  _isSearching ? '登录开发者账号后可搜索手游榜单' : '登录开发者账号以浏览手游资源',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    ElevatedButton(
                      key: const ValueKey('resource-center-login-button'),
                      onPressed: _openLogin,
                      child: const Text('去登录'),
                    ),
                    OutlinedButton(
                      onPressed: () =>
                          _selectPlatform(ResourceCenterPlatform.pc),
                      child: const Text('浏览端游 (PC)'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: theme.colorScheme.error, size: 36),
            const SizedBox(height: 10),
            Text(_error ?? '加载失败', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OreButton(onPressed: _loadCurrent, child: const Text('重试')),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final isDirectId = _isSearching && extractResourceId(_activeQuery) != null;
    final message = isDirectId
        ? '未找到该组件，可切换平台后重试'
        : _isSearching
        ? '未找到匹配资源，可尝试直接输入组件 ID'
        : '暂无资源数据';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            if (isDirectId) ...[
              const SizedBox(height: 12),
              OreButton(
                size: OreButtonSize.sm,
                variant: OreButtonVariant.secondary,
                onPressed: () => _selectPlatform(
                  _platform.isDesktop
                      ? ResourceCenterPlatform.pe
                      : ResourceCenterPlatform.pc,
                ),
                child: Text(
                  _platform.isDesktop ? '切换手游 (PE) 重试' : '切换端游 (PC) 重试',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTag(String label, {Color? foreground, Color? background}) {
    final ore = OreTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background ?? ore.colors.surface.withValues(alpha: 0.6),
        border: Border.all(
          color: (foreground ?? ore.colors.border).withValues(alpha: 0.4),
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: foreground ?? ore.colors.textMuted,
          fontSize: 11,
        ),
      ),
    );
  }

  Widget _buildResourceCard(ResourceCenterItem item) {
    final theme = Theme.of(context);
    final colors = OreTheme.of(context).colors;
    final metrics = <String>[
      if (item.metricText.isNotEmpty) item.metricText,
      if (item.rating != null && !item.metricText.contains('评分'))
        '★ ${item.rating!.toStringAsFixed(1)}',
      if (item.priceLabel != null) item.priceLabel!,
      if (item.publishedAt != null)
        _dateFormat.format(item.publishedAt!.toLocal()),
    ];
    final summary = _plainSummary(item.summary);
    final showSourceBadge =
        _isSearching && item.sourceLabel.isNotEmpty;

    return OreCard(
      padding: EdgeInsets.zero,
      child: Semantics(
        button: true,
        hint: '查看资源详情',
        child: OreListTile(
          key: ValueKey('resource-center-card-${item.id}'),
          contentPadding: const EdgeInsets.all(12),
          onTap: () => _openDetail(item),
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 56,
                child: item.iconUrl?.isNotEmpty == true
                    ? Image.network(
                        item.iconUrl!,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        loadingBuilder: (context, child, progress) =>
                            progress == null
                            ? child
                            : const Center(child: OreLoadingIndicator(size: 18)),
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(
                            Icons.extension_outlined,
                            color: colors.textMuted,
                          ),
                        ),
                      )
                    : Center(
                        child: Icon(
                          Icons.extension_outlined,
                          color: colors.textMuted,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (item.rank != null || item.isNew || showSourceBadge) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (item.rank != null)
                            _buildTag(
                              '#${item.rank}',
                              foreground: item.rank! <= 3
                                  ? colors.success
                                  : colors.textMuted,
                            ),
                          if (item.isNew)
                            _buildTag('新品', foreground: colors.success),
                          if (showSourceBadge) _buildTag(item.sourceLabel),
                        ],
                      ),
                      const SizedBox(height: 4),
                    ],
                    Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    if (item.author.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    if (metrics.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        metrics.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ],
                    if (summary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPaginationBar(ResourceCenterPageResult result) {
    final pageNumber = (_start ~/ _pageSize) + 1;
    final rangeEnd = _start + result.items.length;
    final rangeText = result.total > 0
        ? '第 $pageNumber 页 · ${_start + 1}–$rangeEnd / ${result.total}'
        : '第 $pageNumber 页';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(rangeText, style: Theme.of(context).textTheme.bodySmall),
          OreButton(
            key: const ValueKey('resource-center-prev-page'),
            size: OreButtonSize.sm,
            onPressed: _start > 0 ? () => _stepPage(-_pageSize) : null,
            child: const Text('上一页'),
          ),
          OreButton(
            key: const ValueKey('resource-center-next-page'),
            size: OreButtonSize.sm,
            onPressed: result.hasMore ? () => _stepPage(_pageSize) : null,
            child: const Text('下一页'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = constraints.maxWidth >= 1200 * scale
              ? 3
              : constraints.maxWidth >= 760 * scale
              ? 2
              : 1;
          final result = _result;
          final items = result?.items ?? const <ResourceCenterItem>[];
          final rowCount = (items.length + columns - 1) ~/ columns;
          final showPagination =
              !_isSearching &&
              _currentChannel != 'pe_week_new' &&
              result != null &&
              items.isNotEmpty;

          return Scrollbar(
            controller: _scrollController,
            child: CustomScrollView(
              controller: _scrollController,
              slivers: [
                SliverToBoxAdapter(
                  child: _buildTopToolbar(constraints.maxWidth),
                ),
                if (_loading)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: OreLoadingIndicator()),
                    ),
                  )
                else if (_needsLogin)
                  SliverToBoxAdapter(child: _buildLoginPrompt())
                else if (_error != null)
                  SliverToBoxAdapter(child: _buildErrorState())
                else if (items.isEmpty)
                  SliverToBoxAdapter(child: _buildEmptyState())
                else ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate((context, rowIndex) {
                        final firstIndex = rowIndex * columns;
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: rowIndex == rowCount - 1 ? 0 : 10,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var col = 0; col < columns; col++) ...[
                                if (col > 0) const SizedBox(width: 10),
                                Expanded(
                                  child: firstIndex + col < items.length
                                      ? _buildResourceCard(
                                          items[firstIndex + col],
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        );
                      }, childCount: rowCount),
                    ),
                  ),
                  if (showPagination)
                    SliverToBoxAdapter(child: _buildPaginationBar(result)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
