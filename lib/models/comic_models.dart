import 'package:flutter/foundation.dart';

@immutable
class Episode {
  final String photoId;
  final String index;
  final String title;
  const Episode({
    required this.photoId,
    required this.index,
    required this.title,
  });
}

@immutable
class AlbumDetail {
  final String albumId;
  final String scrambleId;
  final String name;
  final List<Episode> episodes;
  final int pageCount;
  final String author;
  final String description;
  final List<String> tags;
  const AlbumDetail({
    required this.albumId,
    required this.scrambleId,
    required this.name,
    required this.episodes,
    this.pageCount = 0,
    this.author = '',
    this.description = '',
    this.tags = const <String>[],
  });
}

@immutable
class PhotoDetail {
  final String photoId;
  final String scrambleId;
  final String name;
  final List<String> pageArr;
  final String imageDomain;
  const PhotoDetail({
    required this.photoId,
    required this.scrambleId,
    required this.name,
    required this.pageArr,
    required this.imageDomain,
  });
}

@immutable
class ComicItem {
  final String albumId;
  final String name;
  final String author;
  final List<String> tags;
  final String coverUrl;
  const ComicItem({
    required this.albumId,
    required this.name,
    this.author = '',
    this.tags = const <String>[],
    this.coverUrl = '',
  });
}

@immutable
class ComicPageResult {
  final int total;
  final List<ComicItem> items;
  const ComicPageResult({required this.total, required this.items});
}

/// 收藏夹分组（服务器端的一个收藏夹）。
@immutable
class FavoriteFolder {
  final String folderId;
  final String name;
  final List<ComicItem> items;

  const FavoriteFolder({
    required this.folderId,
    required this.name,
    required this.items,
  });

  int get count => items.length;
}

/// 收藏夹全部数据：主目录 + 各分组，以及更新时间。
@immutable
class FavoriteData {
  final List<FavoriteFolder> folders;
  final int total;
  final int updatedAt;

  const FavoriteData({
    this.folders = const <FavoriteFolder>[],
    this.total = 0,
    this.updatedAt = 0,
  });

  int get count => folders.fold(0, (sum, folder) => sum + folder.count);
  bool get isEmpty => folders.every((folder) => folder.items.isEmpty);
}

@immutable
class DomainLatency {
  final String domain;
  final int latencyMs;
  const DomainLatency({required this.domain, required this.latencyMs});
}

/// 本子评论（含嵌套回复）。
@immutable
class AlbumComment {
  final String commentId;
  final String nickname;
  final String content;
  final String time;
  final int likes;
  final bool isSpoiler;
  final List<AlbumComment> replies;

  const AlbumComment({
    required this.commentId,
    this.nickname = '',
    this.content = '',
    this.time = '',
    this.likes = 0,
    this.isSpoiler = false,
    this.replies = const <AlbumComment>[],
  });
}

/// 一页评论数据。
@immutable
class AlbumCommentPage {
  final int total;
  final List<AlbumComment> comments;
  final bool hasMore;

  const AlbumCommentPage({
    required this.total,
    required this.comments,
    this.hasMore = false,
  });
}
