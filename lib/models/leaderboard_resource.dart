part of '../core.dart';

/// Only the public fields used by the resource dialog are retained.
class LeaderboardResourceDetail {
  LeaderboardResourceDetail({
    required this.isDesktop,
    required this.name,
    required this.author,
    required this.version,
    required this.description,
    required this.componentCode,
    this.developerId = '',
    this.downloads,
    this.weekDownloads,
    this.likes,
    this.rating,
    this.ratingCount,
    this.commentCount,
    this.diamonds,
    this.points,
    this.iconUrl,
    List<String> images = const [],
    this.createdAt,
    this.updatedAt,
    List<String> mcVersions = const [],
    List<String> tags = const [],
    List<ResourceCenterItem> relatedItems = const [],
  }) : images = List.unmodifiable(images),
       mcVersions = List.unmodifiable(mcVersions),
       tags = List.unmodifiable(tags),
       relatedItems = List.unmodifiable(relatedItems);

  LeaderboardResourceDetail.fromJson(
    Map<String, dynamic> json, {
    required this.isDesktop,
  }) : name = _text(json[isDesktop ? 'name' : 'res_name']),
       author = _text(json['developer_name']),
       version = _text(json[isDesktop ? 'item_version' : 'mod_version']),
       description = _text(json[isDesktop ? 'brief_summary' : 'info']),
       componentCode = _text(json['vanity_number']).isNotEmpty
           ? _text(json['vanity_number'])
           : _text(json['normal_number']),
       developerId = _text(json['developer_id']),
       downloads = _count(json['download_num']),
       weekDownloads = _count(json['week_download_num']),
       likes = _count(json['like_num']),
       rating = _number(json['stars'])?.toDouble(),
       ratingCount = _count(json['remark_num']),
       commentCount = _count(json['comment_count']),
       diamonds = _count(json['diamond'] ?? json['diamonds']),
       points = _count(json['points']),
       iconUrl = _imageUrl(json['title_image_url']),
       images = List.unmodifiable({
         if (json['pic_url_list'] is List)
           for (final value in json['pic_url_list'] as List)
             if (_imageUrl(value) case final String url)
               if (url != _imageUrl(json['title_image_url'])) url,
       }),
       createdAt = _epochUtc(json[isDesktop ? 'publish_time' : 'create_time']),
       updatedAt = _epochUtc(json['refresh_time']),
       mcVersions = const [],
       tags = _parseTags(json['tags']),
       relatedItems = const [];

  final bool isDesktop;
  final String name, author, version, description, componentCode, developerId;
  final int? downloads,
      weekDownloads,
      likes,
      ratingCount,
      commentCount,
      diamonds,
      points;
  final double? rating;
  final String? iconUrl;
  final List<String> images;
  final DateTime? createdAt, updatedAt;
  final List<String> mcVersions;
  final List<String> tags;
  final List<ResourceCenterItem> relatedItems;

  String? get priceLabel {
    if ((diamonds ?? 0) > 0) return '$diamonds 钻石';
    if ((points ?? 0) > 0) return '$points 绿宝石';
    // Missing prices must not turn into an invented "free" label.
    return diamonds == 0 && points == 0 ? '免费' : null;
  }

  LeaderboardResourceDetail copyWith({
    bool? isDesktop,
    String? name,
    String? author,
    String? version,
    String? description,
    String? componentCode,
    String? developerId,
    int? downloads,
    int? weekDownloads,
    int? likes,
    double? rating,
    int? ratingCount,
    int? commentCount,
    int? diamonds,
    int? points,
    String? iconUrl,
    List<String>? images,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<String>? mcVersions,
    List<String>? tags,
    List<ResourceCenterItem>? relatedItems,
  }) => LeaderboardResourceDetail(
    isDesktop: isDesktop ?? this.isDesktop,
    name: name ?? this.name,
    author: author ?? this.author,
    version: version ?? this.version,
    description: description ?? this.description,
    componentCode: componentCode ?? this.componentCode,
    developerId: developerId ?? this.developerId,
    downloads: downloads ?? this.downloads,
    weekDownloads: weekDownloads ?? this.weekDownloads,
    likes: likes ?? this.likes,
    rating: rating ?? this.rating,
    ratingCount: ratingCount ?? this.ratingCount,
    commentCount: commentCount ?? this.commentCount,
    diamonds: diamonds ?? this.diamonds,
    points: points ?? this.points,
    iconUrl: iconUrl ?? this.iconUrl,
    images: images ?? this.images,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    mcVersions: mcVersions ?? this.mcVersions,
    tags: tags ?? this.tags,
    relatedItems: relatedItems ?? this.relatedItems,
  );

  static String _text(Object? value) =>
      value is String || value is num ? '$value'.trim() : '';

  static num? _number(Object? value) {
    final number = num.tryParse(_text(value));
    return number != null && number.isFinite && number >= 0 ? number : null;
  }

  static int? _count(Object? value) => _number(value)?.toInt();

  static String? _imageUrl(Object? value) {
    final text = _text(value);
    final uri = Uri.tryParse(text);
    return uri != null &&
            ['https', 'http'].contains(uri.scheme) &&
            uri.host.isNotEmpty
        ? text
        : null;
  }

  static DateTime? _epochUtc(Object? value) {
    final seconds = _number(value);
    if (seconds == null || seconds <= 0 || seconds > 8640000000000) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      (seconds * 1000).toInt(),
      isUtc: true,
    );
  }

  static List<String> _parseTags(Object? value) {
    if (value is! List) return const [];
    final tags = <String>{};
    for (final entry in value) {
      var label = '';
      if (entry is String) {
        label = entry.trim();
      } else if (entry is Map) {
        label = _text(entry['name'] ?? entry['tag_name'] ?? entry['label']);
      }
      if (label.isNotEmpty) tags.add(label);
    }
    return List.unmodifiable(tags);
  }
}

/// Public mobile developer homepage profile from the H5 endpoint.
class PeDeveloperProfile {
  const PeDeveloperProfile({
    required this.id,
    required this.name,
    required this.introHtml,
    this.followers,
    this.avatarUrl,
    this.grade,
    this.className = '',
  });

  PeDeveloperProfile.fromJson(Map<String, dynamic> json)
    : id = LeaderboardResourceDetail._text(json['developer_info_id']),
      name =
          LeaderboardResourceDetail._text(json['developer_name']).isNotEmpty
          ? LeaderboardResourceDetail._text(json['developer_name'])
          : LeaderboardResourceDetail._text(json['nickname']),
      introHtml = LeaderboardResourceDetail._text(json['short_intro']),
      followers = LeaderboardResourceDetail._count(json['fellow_num']),
      avatarUrl = LeaderboardResourceDetail._imageUrl(json['headimg']),
      grade = LeaderboardResourceDetail._count(json['grade']),
      className = LeaderboardResourceDetail._text(json['class_name']);

  final String id;
  final String name;
  final String introHtml;
  final int? followers;
  final String? avatarUrl;
  final int? grade;
  final String className;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (introHtml.isNotEmpty) 'intro_html': introHtml,
    if (followers != null) 'followers': followers,
    if (avatarUrl != null) 'avatar_url': avatarUrl,
    if (grade != null) 'grade': grade,
    if (className.isNotEmpty) 'class_name': className,
  };
}

/// A read-only public comment. Account identifiers and session data are omitted.
class LeaderboardResourceComment {
  LeaderboardResourceComment.fromJson(
    Map<String, dynamic> json, {
    this.isPinned = false,
    this.isHot = false,
  }) : id = LeaderboardResourceDetail._text(json['comment_id']),
       author = LeaderboardResourceDetail._text(json['nickname']),
       text = LeaderboardResourceDetail._text(json['user_comment']),
       rating = _rating(json['stars']),
       publishedAt = _publishedAt(json['publish_time']),
       likes = LeaderboardResourceDetail._count(json['good_num']),
       replyCount = LeaderboardResourceDetail._count(json['commented_num']),
       avatarUrl = LeaderboardResourceDetail._imageUrl(json['head_image']),
       isDeveloper = json['is_developer'] == 1 || json['is_developer'] == true;

  final String id, author, text;
  final double? rating;
  final DateTime? publishedAt;
  final int? likes, replyCount;
  final String? avatarUrl;
  final bool isDeveloper, isPinned, isHot;

  static double? _rating(Object? value) {
    final number = LeaderboardResourceDetail._number(value)?.toDouble();
    // Zero means the author did not rate this resource.
    return number != null && number > 0 && number <= 5 ? number : null;
  }

  static DateTime? _publishedAt(Object? value) {
    final seconds = LeaderboardResourceDetail._number(value);
    if (seconds == null || seconds <= 0 || seconds > 8640000000000) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      (seconds * 1000).toInt(),
      isUtc: true,
    );
  }
}

/// The H5 endpoint returns a growing prefix, not an offset-based page.
/// Replace the previous comments with this list when requesting more.
class LeaderboardResourceComments {
  LeaderboardResourceComments.fromJson(
    Map<String, dynamic> json, {
    required this.requestedLength,
  }) : total = LeaderboardResourceDetail._count(json['master_comment_count']),
       _regularCount = (json['comment_list'] as List? ?? const []).length,
       comments = _comments(json);

  /// Top-level comments, including pinned comments and excluding replies.
  /// This differs from the detail endpoint's comment_count, which includes replies.
  final int? total;
  final int requestedLength;
  final int _regularCount;
  final List<LeaderboardResourceComment> comments;

  bool get hasMore =>
      _regularCount >= requestedLength &&
      (total == null || comments.length < total!);

  static List<LeaderboardResourceComment> _comments(Map<String, dynamic> json) {
    final comments = <String, LeaderboardResourceComment>{};
    for (final key in [
      'top_comment_list',
      'hot_comment_list',
      'comment_list',
    ]) {
      final values = json[key];
      if (values is! List) continue;
      for (final value in values) {
        if (value is! Map<String, dynamic>) continue;
        final comment = LeaderboardResourceComment.fromJson(
          value,
          isPinned: key == 'top_comment_list',
          isHot: key == 'hot_comment_list',
        );
        if (RegExp(r'^[1-9]\d*$').hasMatch(comment.id)) {
          // Pinned/hot rows may also appear in the ordinary list.
          comments.putIfAbsent(comment.id, () => comment);
        }
      }
    }
    return List.unmodifiable(comments.values);
  }
}
