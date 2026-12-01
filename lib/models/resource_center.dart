part of '../core.dart';

enum ResourceCenterPlatform {
  pe('手游 (PE)'),
  pc('端游 (PC)');

  const ResourceCenterPlatform(this.label);

  final String label;

  bool get isDesktop => this == ResourceCenterPlatform.pc;
}

const resourceCenterChannels = <String, String>{
  'pe_week_new': '每周上新',
  'pe_hot': '热门飙升',
  'pe_download': '免费榜',
  'pe_sell': '畅销榜',
  'pc_download': '端游下载',
  'pc_like': '端游点赞',
};

Map<String, String> resourceCenterChannelsFor(
  ResourceCenterPlatform platform,
) => Map.unmodifiable({
  for (final entry in resourceCenterChannels.entries)
    if (entry.key.startsWith(platform.isDesktop ? 'pc_' : 'pe_'))
      entry.key: entry.value,
});

const int pcPublicItemTypeGame = 1;
const int pcPublicItemTypeComponent = 2;

const pcPublicItemTypes = <int, String>{
  pcPublicItemTypeComponent: '组件',
  pcPublicItemTypeGame: '游戏',
};

final _exactResourceIdPattern = RegExp(r'^[1-9]\d{4,31}$');
final _namedResourceIdPattern = RegExp(
  r'(?:^|[?&#/\s])(?:item_id|iid)\s*[=:]\s*([1-9]\d{4,31})(?!\d)',
  caseSensitive: false,
);
final _longResourceIdPattern = RegExp(r'(?<!\d)([1-9]\d{9,31})(?!\d)');

/// Extracts a valid resource ID from a numeric input, a share URL containing
/// `item_id=` / `iid=`, or a share text containing a >= 10-digit ID.
/// Returns `null` for ordinary Chinese/English search keywords.
String? extractResourceId(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return null;
  if (_exactResourceIdPattern.hasMatch(trimmed)) {
    return trimmed;
  }
  final namedMatch = _namedResourceIdPattern.firstMatch(trimmed);
  if (namedMatch != null) {
    return namedMatch.group(1);
  }
  final longMatch = _longResourceIdPattern.firstMatch(trimmed);
  if (longMatch != null) {
    return longMatch.group(1);
  }
  return null;
}

class ResourceCenterItem {
  const ResourceCenterItem({
    required this.id,
    required this.name,
    required this.author,
    required this.isDesktop,
    this.iconUrl,
    this.summary = '',
    this.rank,
    this.sourceLabel = '',
    this.downloads,
    this.likes,
    this.periodDownloads,
    this.rating,
    this.avgPlayMinutes,
    this.diamonds,
    this.points,
    this.publishedAt,
    this.version = '',
    this.metricText = '',
    this.isNew = false,
  });

  factory ResourceCenterItem.fromLeaderboardEntry(
    LeaderboardEntry entry, {
    String? sourceLabel,
  }) {
    final star = LeaderboardResourceDetail._number(
      entry.raw['star_adjusted'] ?? entry.raw['stars'],
    )?.toDouble();
    final validStar = star != null && star > 0 && star <= 5 ? star : null;
    final metricValue = LeaderboardResourceDetail._count(
      entry.raw['rank_metric_value'],
    );
    return ResourceCenterItem(
      id: entry.id,
      name: entry.name,
      author: entry.author,
      isDesktop: entry.isDesktop,
      iconUrl: LeaderboardResourceDetail._imageUrl(entry.icon),
      rank: entry.rank,
      sourceLabel:
          sourceLabel ??
          resourceCenterChannels[entry.type] ??
          leaderboardTypes[entry.type] ??
          '',
      periodDownloads:
          entry.type == 'pe_download' || entry.type == 'pc_download'
          ? metricValue
          : null,
      rating: validStar,
      metricText: entry.metric,
      isNew: entry.isNew,
    );
  }

  factory ResourceCenterItem.fromWeeklyNewJson(
    Map<String, dynamic> json, {
    required int fallbackRank,
  }) {
    final id = LeaderboardResourceDetail._text(json['iid'] ?? json['item_id']);
    final rawName = LeaderboardResourceDetail._text(
      json['res_name'] ?? json['item_name'],
    );
    final rank =
        int.tryParse(
          '${json['rn_all'] ?? json['rank'] ?? json['score_rank']}',
        ) ??
        fallbackRank;
    final periodDownloads = LeaderboardResourceDetail._count(
      json['cnt_buy_this'],
    );
    final rawStar = LeaderboardResourceDetail._number(
      json['star_adjusted'],
    )?.toDouble();
    final rating = rawStar != null && rawStar > 0 && rawStar <= 5
        ? rawStar
        : null;
    final avgPlayMinutes = LeaderboardResourceDetail._number(
      json['avg_role_time'],
    )?.toDouble();

    final metric = periodDownloads != null
        ? '本期下载 $periodDownloads'
        : rating != null
        ? '评分 ${rating.toStringAsFixed(1)}'
        : '';

    return ResourceCenterItem(
      id: id,
      name: rawName.isNotEmpty ? rawName : '未命名',
      author: LeaderboardResourceDetail._text(json['developer_name']),
      isDesktop: false,
      iconUrl: LeaderboardResourceDetail._imageUrl(json['icon_url']),
      rank: rank,
      sourceLabel: '本周上新',
      periodDownloads: periodDownloads,
      rating: rating,
      avgPlayMinutes: avgPlayMinutes,
      metricText: metric,
      isNew: true,
    );
  }

  factory ResourceCenterItem.fromPcEntityJson(
    Map<String, dynamic> json, {
    int? rank,
    String sourceLabel = '',
    String? iconUrl,
    int? diamonds,
    int? points,
    int? periodDownloads,
    int? fallbackLikes,
    String? metricText,
  }) {
    final id = LeaderboardResourceDetail._text(
      json['entity_id'] ?? json['item_id'],
    );
    final rawName = LeaderboardResourceDetail._text(
      json['name'] ?? json['res_name'],
    );
    final downloads = LeaderboardResourceDetail._count(json['download_num']);
    final likes =
        LeaderboardResourceDetail._count(json['like_num']) ?? fallbackLikes;
    final resolvedMetric = metricText ??
        (periodDownloads != null
            ? '近期下载 $periodDownloads'
            : downloads != null
            ? '总下载 $downloads'
            : likes != null
            ? '点赞 $likes'
            : '');

    return ResourceCenterItem(
      id: id,
      name: rawName.isNotEmpty ? rawName : (id.isNotEmpty ? '组件 #$id' : '未命名'),
      author: LeaderboardResourceDetail._text(json['developer_name']),
      isDesktop: true,
      iconUrl:
          iconUrl ?? LeaderboardResourceDetail._imageUrl(json['title_image_url']),
      summary: LeaderboardResourceDetail._text(json['brief_summary']),
      rank: rank,
      sourceLabel: sourceLabel,
      downloads: downloads,
      likes: likes,
      periodDownloads: periodDownloads,
      diamonds: diamonds,
      points: points,
      publishedAt: LeaderboardResourceDetail._epochUtc(json['publish_time']),
      version: LeaderboardResourceDetail._text(json['item_version']),
      metricText: resolvedMetric,
    );
  }

  factory ResourceCenterItem.fromDetail(
    String id,
    LeaderboardResourceDetail detail, {
    String sourceLabel = 'ID 直查',
  }) {
    final metric = detail.downloads != null
        ? '下载 ${detail.downloads}'
        : detail.likes != null
        ? '点赞 ${detail.likes}'
        : detail.rating != null
        ? '评分 ${detail.rating!.toStringAsFixed(1)}'
        : '';
    return ResourceCenterItem(
      id: id,
      name: detail.name.isNotEmpty ? detail.name : '组件 #$id',
      author: detail.author,
      isDesktop: detail.isDesktop,
      iconUrl: detail.iconUrl,
      summary: detail.description,
      sourceLabel: sourceLabel,
      downloads: detail.downloads,
      likes: detail.likes,
      periodDownloads: detail.weekDownloads,
      rating: detail.rating,
      diamonds: detail.diamonds,
      points: detail.points,
      publishedAt: detail.createdAt,
      version: detail.version,
      metricText: metric,
    );
  }

  final String id;
  final String name;
  final String author;
  final bool isDesktop;
  final String? iconUrl;
  final String summary;
  final int? rank;
  final String sourceLabel;
  final int? downloads;
  final int? likes;
  final int? periodDownloads;
  final double? rating;
  final double? avgPlayMinutes;
  final int? diamonds;
  final int? points;
  final DateTime? publishedAt;
  final String version;
  final String metricText;
  final bool isNew;

  String? get priceLabel {
    if ((diamonds ?? 0) > 0) return '$diamonds 钻石';
    if ((points ?? 0) > 0) return '$points 绿宝石';
    // Missing prices must not turn into an invented "free" label.
    return diamonds == 0 && points == 0 ? '免费' : null;
  }

  LeaderboardEntry toLeaderboardEntry() {
    final type = isDesktop
        ? (sourceLabel.contains('点赞') ? 'pc_like' : 'pc_download')
        : (sourceLabel.contains('畅销')
              ? 'pe_sell'
              : sourceLabel.contains('热门')
              ? 'pe_hot'
              : 'pe_download');
    return LeaderboardEntry(
      {
        'item_id': id,
        'item_name': name,
        'developer_name': author,
        if (iconUrl != null) 'icon_url': iconUrl,
        if (rank != null) 'rank': rank,
        if (isNew) 'last_rank': -1,
      },
      type: type,
      fallbackRank: rank ?? 1,
    );
  }

  ResourceCenterItem copyWith({
    String? id,
    String? name,
    String? author,
    bool? isDesktop,
    String? iconUrl,
    String? summary,
    int? rank,
    String? sourceLabel,
    int? downloads,
    int? likes,
    int? periodDownloads,
    double? rating,
    double? avgPlayMinutes,
    int? diamonds,
    int? points,
    DateTime? publishedAt,
    String? version,
    String? metricText,
    bool? isNew,
  }) => ResourceCenterItem(
    id: id ?? this.id,
    name: name ?? this.name,
    author: author ?? this.author,
    isDesktop: isDesktop ?? this.isDesktop,
    iconUrl: iconUrl ?? this.iconUrl,
    summary: summary ?? this.summary,
    rank: rank ?? this.rank,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    downloads: downloads ?? this.downloads,
    likes: likes ?? this.likes,
    periodDownloads: periodDownloads ?? this.periodDownloads,
    rating: rating ?? this.rating,
    avgPlayMinutes: avgPlayMinutes ?? this.avgPlayMinutes,
    diamonds: diamonds ?? this.diamonds,
    points: points ?? this.points,
    publishedAt: publishedAt ?? this.publishedAt,
    version: version ?? this.version,
    metricText: metricText ?? this.metricText,
    isNew: isNew ?? this.isNew,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'author': author,
    'platform': isDesktop ? 'pc' : 'pe',
    'is_desktop': isDesktop,
    if (iconUrl != null) 'icon_url': iconUrl,
    if (summary.isNotEmpty) 'summary': summary,
    if (rank != null) 'rank': rank,
    if (sourceLabel.isNotEmpty) 'source_label': sourceLabel,
    if (downloads != null) 'downloads': downloads,
    if (likes != null) 'likes': likes,
    if (periodDownloads != null) 'period_downloads': periodDownloads,
    if (rating != null) 'rating': rating,
    if (avgPlayMinutes != null) 'avg_play_minutes': avgPlayMinutes,
    if (diamonds != null) 'diamonds': diamonds,
    if (points != null) 'points': points,
    if (priceLabel != null) 'price_label': priceLabel,
    if (publishedAt != null)
      'published_at': publishedAt!.toUtc().toIso8601String(),
    if (version.isNotEmpty) 'version': version,
    if (metricText.isNotEmpty) 'metric_text': metricText,
    if (isNew) 'is_new': true,
  };
}

class WeeklyNewBatch {
  WeeklyNewBatch({
    required this.dateId,
    required this.startDate,
    required this.endDate,
    this.weekOfYear,
    List<ResourceCenterItem> items = const [],
  }) : items = List.unmodifiable(items);

  final String dateId;
  final String startDate;
  final String endDate;
  final int? weekOfYear;
  final List<ResourceCenterItem> items;

  Map<String, dynamic> toJson() => {
    'date_id': dateId,
    'start_date': startDate,
    'end_date': endDate,
    if (weekOfYear != null) 'week_of_year': weekOfYear,
    'items': [for (final item in items) item.toJson()],
  };

  /// Computes the latest matured Thursday `YYYYMMDD` in Beijing time (UTC+8).
  /// Before Thursday 18:00 CST, returns the previous Thursday; at or after
  /// Thursday 18:00 CST, returns that Thursday.
  static String latestWeeklyNewDateId([DateTime? now]) {
    final beijing = (now ?? DateTime.now()).toUtc().add(
      const Duration(hours: 8),
    );
    var daysBack = (beijing.weekday - DateTime.thursday + 7) % 7;
    if (daysBack == 0 && beijing.hour < 18) {
      daysBack = 7;
    }
    final target = DateTime.utc(
      beijing.year,
      beijing.month,
      beijing.day,
    ).subtract(Duration(days: daysBack));
    return _formatUtcDateId(target);
  }

  /// Generates the most recent [count] Thursday `dateId`s, newest first.
  static List<String> recentWeeklyNewDateIds({int count = 12, DateTime? now}) {
    if (count <= 0) {
      throw ArgumentError.value(count, 'count', '必须大于 0');
    }
    final latest = _parseDateId(latestWeeklyNewDateId(now));
    return List.unmodifiable([
      for (var i = 0; i < count; i++)
        _formatUtcDateId(latest.subtract(Duration(days: 7 * i))),
    ]);
  }

  static String previousWeeklyNewDateId(String dateId) {
    final date = _parseDateId(dateId);
    return _formatUtcDateId(date.subtract(const Duration(days: 7)));
  }

  static String nextWeeklyNewDateId(String dateId) {
    final date = _parseDateId(dateId);
    return _formatUtcDateId(date.add(const Duration(days: 7)));
  }

  static String formatDateId(String dateId) {
    final trimmed = dateId.trim();
    if (!RegExp(r'^\d{8}$').hasMatch(trimmed)) {
      return trimmed;
    }
    return '${trimmed.substring(0, 4)}-${trimmed.substring(4, 6)}-${trimmed.substring(6, 8)}';
  }

  static DateTime _parseDateId(String dateId) {
    final trimmed = dateId.trim();
    if (!RegExp(r'^\d{8}$').hasMatch(trimmed)) {
      throw ArgumentError.value(dateId, 'dateId', '日期格式须为 YYYYMMDD');
    }
    final year = int.parse(trimmed.substring(0, 4));
    final month = int.parse(trimmed.substring(4, 6));
    final day = int.parse(trimmed.substring(6, 8));
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      throw ArgumentError.value(dateId, 'dateId', '无效的日历日期');
    }
    return date;
  }

  static String _formatUtcDateId(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }
}

class ResourceCenterPageResult {
  ResourceCenterPageResult({
    List<ResourceCenterItem> items = const [],
    required this.total,
    required this.hasMore,
    this.weekBatch,
    this.scopeNote,
  }) : items = List.unmodifiable(items);

  final List<ResourceCenterItem> items;
  final int total;
  final bool hasMore;
  final WeeklyNewBatch? weekBatch;
  final String? scopeNote;

  Map<String, dynamic> toJson() => {
    'items': [for (final item in items) item.toJson()],
    'total': total,
    'has_more': hasMore,
    if (weekBatch != null) 'week_batch': weekBatch!.toJson(),
    if (scopeNote != null && scopeNote!.isNotEmpty) 'scope_note': scopeNote,
  };
}
