import 'package:flutter/foundation.dart';

@immutable
class Episode {
  final String photoId;
  final String index;
  final String title;
  const Episode({required this.photoId, required this.index, required this.title});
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

@immutable
class DomainLatency {
  final String domain;
  final int latencyMs;
  const DomainLatency({required this.domain, required this.latencyMs});
}
